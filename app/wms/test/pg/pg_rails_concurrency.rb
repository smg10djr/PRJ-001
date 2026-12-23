# P07-C: two sessions through the Rails services on PostgreSQL (P07 tests PG-06 (a)(c) with audit rows, PG-08 AT18,
# PG-09 IN03-31 at the service layer, PG-14 SQLSTATE mapping, PG-17 account creation), plus P07-D: PG-13 connection loss
# through the gateway (Q8 retry) and review L-2 (disable! against a consumption). Loaded by pg_rails_run.rb (harness id pg_rails).
#
# Ordering: a policy that pauses inside the engine transaction (the F19 pausing_authorizer, here on PostgreSQL), or a
# raw session holding a row lock. Waits are observed with pg_blocking_pids; no sleep decides a result.
require "test_helper"
require_relative "pg_rails_support"
require_relative "../support/inbound_support"

class PgRailsConcurrencyTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include WmsPgDatabase
  include AuthSupport
  TIMEOUT = 20

  setup do
    setup_auth!
    make_user("alice", "RECEIVER")
    make_user("bob", "RECEIVER")
  end

  def blocking(pid) = ActiveRecord::Base.connection.select_value("SELECT pg_blocking_pids(#{Integer(pid)})").to_s.delete("{}").split(",").map(&:to_i)

  # The main test thread holds a share of the Rails load interlock (executor around each test); while it waits it lets
  # the session threads autoload, otherwise a session could stand still in Ruby instead of in PostgreSQL.
  def unlocked(&) = ActiveSupport::Dependencies.interlock.permit_concurrent_loads(&)

  def wait_blocked(pid, by:)
    unlocked { Timeout.timeout(TIMEOUT) { sleep 0.005 until (blocking(pid) & Array(by)).any? } }
    ActiveRecord::Base.connection.select_value("SELECT query FROM pg_stat_activity WHERE pid=#{Integer(pid)}").to_s
  end

  # Thread on its own pooled connection; publishes the backend pid; returns [:ok, value] / [:error, exception].
  def in_thread(role)
    pid = Queue.new
    t = Thread.new do
      Thread.current[:p07c_role] = role
      Thread.current.report_on_exception = false
      ActiveRecord::Base.connection_pool.with_connection do |c|
        pid << c.select_value("SELECT pg_backend_pid()").to_i
        [:ok, yield]
      rescue StandardError => e
        [:error, e]
      end
    end
    [t, unlocked { Timeout.timeout(TIMEOUT) { pid.pop } }]
  end

  def finish(thread)
    unlocked { flunk "thread did not finish" unless thread.join(60) }
    thread.value
  end

  # The F19 pausing policy factory: the :first thread's policy stops after +hook+ inside the engine transaction.
  def pausing_authorizer(hook, inside, release)
    real = Wms::EngineGateway.method(:authorize_for)
    lambda do |principal, action|
      real.call(principal, action).tap do |policy|
        next unless Thread.current[:p07c_role] == :first
        original = policy.method(hook)
        policy.define_singleton_method(hook) do |*args|
          original.call(*args).tap do
            inside << :in
            release.pop(timeout: TIMEOUT)
          end
        end
      end
    end
  end

  def receipt_run(key, name)
    @basis ||= prepare_receipt_basis("B#{key}", arrived_qty: 40).merge(confirmed_qty: 5)
    body = receipt_body(key, [@basis])
    -> { Wms::EngineGateway.receipt_confirm(body, principal: principal_for(name)) }
  end

  def paused_race(first_run, second_run, hook: :record_success!)
    inside = Queue.new
    release = Queue.new
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(hook, inside, release)) do
      first, first_pid = in_thread(:first, &first_run)
      unlocked { inside.pop(timeout: TIMEOUT) } || flunk("the first session never reached the pause")
      second, second_pid = in_thread(:second, &second_run)
      sql = wait_blocked(second_pid, by: first_pid)
      release << :go
      [finish(first), finish(second), sql]
    end
  end

  test "PG-06 (a) same user, same key: one commit and one replay with their audit rows" do
    run = receipt_run("RACE1", "alice")
    before = business_counts
    a, b, sql = paused_race(run, run)
    assert_match(/INSERT INTO "command_receipt"/, sql)
    assert_equal [:ok, :ok], [a[0], b[0]], [a[1], b[1]].inspect
    assert_equal a[1], b[1]
    assert_equal 1, business_counts.first - before.first
    assert_equal [1, 1, 0], %w[COMMAND_COMMITTED REPLAY_ALLOWED DENIED].map { |k| audit_rows(k).size }
    assert_auth_clean
    assert_invariants_clean
  end

  test "PG-06 (c) two users, same key: one success, the other 403 NOT_OWNER with one DENIED row and no result" do
    before = business_counts
    a, b, = paused_race(receipt_run("RACE5", "alice"), receipt_run("RACE5", "bob"))
    assert_equal :ok, a[0], a[1].inspect
    assert_equal [:error, "DENIED", 403], [b[0], b[1].message, Wms::ErrorMapper.call(b[1]).status]
    assert_equal 1, business_counts.first - before.first
    assert_equal [@users["alice"]], audit_rows("COMMAND_COMMITTED").map { |r| r[:actor_id] }
    assert_equal [[@users["bob"], "NOT_OWNER"]], audit_rows("DENIED").map { |r| [r[:actor_id], r[:reason_code]] }
    assert_equal [], audit_rows("REPLAY_ALLOWED")
    assert_auth_clean
    assert_invariants_clean
  end

  # --- PG-08 (AUTH-03 AT18): approval grant revoked around a consumption ------------------------------------
  def at18_setup
    make_user("counter", "COUNTER", "COUNT_EXECUTOR")
    make_user("boss", "SUPERVISOR")
    @hold = shortage_fixture!
    @evidence = register_count("counter", @hold, ref: "R1")
    Wms::EvidenceService.approve(principal_for("boss"), @evidence)
    @grant = grant_id_of("boss", "SUPERVISOR")
  end

  def consume = run_as("counter", "SHORTAGE_COUNT", count_input(@hold, @evidence))
  def revoke = Wms::UserAdmin.revoke!(@admin, grant_id: @grant)
  def revoked? = !Wms::Sql.value("SELECT revoked_at FROM scope_grant WHERE grant_id=?", @grant).nil?

  test "PG-08 order 1: revoke committed first, then the consumption is refused and the evidence stays APPROVED" do
    at18_setup
    revoke
    before = business_counts
    err = assert_raises(BusinessEngine::Error) { consume }
    assert_equal "MANAGER_REQUIRED", err.message
    assert_equal "APPROVED", evidence_status(@evidence)
    assert_equal before, business_counts
    assert_equal [], audit_rows("APPROVER_RECHECK")
  end

  test "PG-08 order 2: consumption committed first, then the revoke also succeeds" do
    at18_setup
    consume
    revoke
    assert_equal "CONSUMED", evidence_status(@evidence)
    assert revoked?
    assert_equal 1, audit_rows("APPROVER_RECHECK").size
    assert_auth_clean
  end

  # ADR-DEV-028: the lowest count is what the other claims of the slice hold. It is read after the locks, so a count that
  # waited for the release of a hold is judged by the state after that release.
  test "EXC-02 a count below another hold waits for the release of that hold and is then accepted" do
    make_user("op", "COUNTER", "COUNT_EXECUTOR", "HOLDER")
    make_user("boss", "SUPERVISOR")
    lab.run(12)
    lab.step(13, task_line_id: task_id, pick_qty: 70)
    day = { effective_date: WmsTestDatabase::BUSINESS_DAY }
    other = run_as("op", "STOCK_HOLD", day.merge(request_key: "H4", source_id: "H4", slice_id: 2, hold_qty: 4, hold_reason: "REVIEW"))["hold_id"]
    hold = BusinessEngine::Executor.call("PICK_SHORTAGE", day.merge(request_key: "S", source_id: "S", outbound_line_id: order_id,
                                                                    task_line_id: task_id, short_qty: 10), authorize: allow_all)["hold_id"]
    id = register_count("op", hold, qty: 3)
    Wms::EvidenceService.approve(principal_for("boss"), id)
    count = -> { Wms::EngineGateway.shortage_count(count_input(hold, id, qty: 3), principal: principal_for("op")) }
    assert_equal "COUNT_VARIANCE", assert_raises(BusinessEngine::Error) { count.call }.message
    release = -> { Wms::EngineGateway.release_hold(day.merge(request_key: "R4", source_id: "R4", hold_id: other), principal: principal_for("op")) }
    a, b, = paused_race(release, count)
    assert_equal [:ok, :ok], [a[0], b[0]], [a[1], b[1]].inspect
    assert_equal 3, Wms::Sql.value("SELECT on_hand_qty FROM stock_slice WHERE slice_id=2").to_i
    assert_invariants_clean
  end

  # Order 3, the window: the consumption has read the approver's grant (APPROVER_RECHECK) and pauses before commit;
  # the revoke runs meanwhile. Before Q19 the revoke committed at once and the consumption still used the grant
  # (observed 2026-12-18 on 6955cdc). With Q19 (FOR SHARE on that read) the revoke waits until the consumption commits,
  # so "no consumption with a grant revoked before it committed" holds by commit order (AUTH-03 AT18).
  test "PG-08 order 3 (window): the revoke waits for the consumption that already checked the grant (Q19)" do
    at18_setup
    inside = Queue.new
    release = Queue.new
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(:verify_approval!, inside, release)) do
      first, first_pid = in_thread(:first) { consume }
      unlocked { inside.pop(timeout: TIMEOUT) } || flunk("the consumption never reached the approver recheck")
      second, second_pid = in_thread(:second) { revoke }
      sql = wait_blocked(second_pid, by: first_pid)
      assert_match(/UPDATE scope_grant/, sql)
      refute revoked?, "the revoke must not commit while the consumption holds the grant row"
      release << :go
      a = finish(first)
      b = finish(second)
      assert_equal [:ok, :ok], [a[0], b[0]], [a[1], b[1]].inspect
    end
    assert_equal "CONSUMED", evidence_status(@evidence)
    assert revoked?
    assert_equal 1, audit_rows("APPROVER_RECHECK").size
    assert_auth_clean
  end

  # --- PG-17 (Q18): two account creations at once -----------------------------------------------------------------
  def paused_create(first_subject, second_subject)
    inside = Queue.new
    release = Queue.new
    real = Wms::Audit.method(:write!)
    pause = lambda do |**kw|
      real.call(**kw).tap do
        if Thread.current[:p07c_role] == :first && kw[:kind] == "USER_CREATED"
          inside << :in
          release.pop(timeout: TIMEOUT)
        end
      end
    end
    Wms::Audit.stub(:write!, pause) do
      first, first_pid = in_thread(:first) { Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: first_subject) }
      unlocked { inside.pop(timeout: TIMEOUT) } || flunk("the first creation never reached the pause")
      second, second_pid = in_thread(:second) { Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: second_subject) }
      sql = wait_blocked(second_pid, by: first_pid)
      release << :go
      [finish(first), finish(second), sql]
    end
  end

  test "PG-17 two different accounts at once: the second gets the same max+1 number, waits, then retries (Q18)" do
    a, b, sql = paused_create("carol", "dave")
    assert_match(/INSERT INTO "?wms_user/, sql)
    assert_equal [:ok, :ok], [a[0], b[0]], [a[1], b[1]].inspect
    refute_equal a[1], b[1]
    assert_equal 2, Wms::Sql.value("SELECT count(*) FROM wms_user WHERE subject IN ('carol','dave')")
    assert_equal 2, audit_rows("USER_CREATED").count { |r| [a[1], b[1]].include?(r[:checked_user_id]) }
    assert_auth_clean
  end

  test "PG-17 the same account twice at once: one success, the other USER_EXISTS" do
    a, b, = paused_create("erin", "erin")
    assert_equal :ok, a[0], a[1].inspect
    assert_equal [:error, "USER_EXISTS"], [b[0], b[1].message]
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM wms_user WHERE subject='erin'")
    assert_auth_clean
  end

  # --- PG-09 (IN03-31) at the service layer: a raw session holds the evidence row, both requests queue on it --------
  def race_on_evidence(first, second)
    x = raw_session
    x.exec("BEGIN")
    x.exec("SELECT * FROM count_evidence WHERE evidence_id=#{Integer(@evidence)} FOR UPDATE")
    xp = x.exec("SELECT pg_backend_pid()").getvalue(0, 0).to_i
    t1, p1 = in_thread(:a, &first)
    t2, p2 = in_thread(:b, &second)
    wait_blocked(p1, by: xp)
    wait_blocked(p2, by: [xp, p1]) # the second queues behind the first on the tuple lock (pg_blocking_pids names p1)
    x.exec("ROLLBACK")
    [finish(t1), finish(t2)]
  ensure
    x&.close
  end

  def pending_evidence
    make_user("counter", "COUNTER", "COUNT_EXECUTOR")
    make_user("boss", "SUPERVISOR")
    make_user("boss2", "SUPERVISOR", "CANCELLER")
    @hold = shortage_fixture!
    @evidence = register_count("counter", @hold, ref: "R9")
  end

  test "PG-09 (a) two approvers at once: exactly one 200, the other EVIDENCE_STATE, one APPROVAL_COMMITTED" do
    pending_evidence
    results = race_on_evidence(-> { Wms::EvidenceService.approve(principal_for("boss"), @evidence) },
                               -> { Wms::EvidenceService.approve(principal_for("boss2"), @evidence) })
    oks = results.select { |r| r[0] == :ok }
    errs = results.reject { |r| r[0] == :ok }
    assert_equal [1, 1], [oks.size, errs.size], results.inspect
    assert_equal "EVIDENCE_STATE", errs.first[1].message
    approver = Wms::Sql.value("SELECT approved_by FROM count_evidence WHERE evidence_id=?", @evidence)
    committed = audit_rows("APPROVAL_COMMITTED")
    assert_equal [approver], committed.map { |r| r[:actor_id] }
    assert_equal "APPROVED", evidence_status(@evidence)
    assert_equal [409, "EVIDENCE_STATE", nil], Wms::ErrorMapper.call(errs.first[1]).to_a, "fixed code only (IN03-32)"
    assert_auth_clean
  end

  # PG-09 (b) approve and cancel at once. The approved P09-03 contract (API 153행, IN03-03) lets an APPROVED evidence be
  # cancelled, so the plan's "never both" does not hold: if the approval commits first the cancel still succeeds.
  # What must hold is a serial outcome: the cancel always wins in the end, an approval never overwrites CANCELLED,
  # and the audit rows match the order PostgreSQL chose.
  def approve_cancel_race(cancel_first:)
    pending_evidence
    approve_run = -> { Wms::EvidenceService.approve(principal_for("boss"), @evidence) }
    cancel_run = -> { Wms::EvidenceService.cancel(principal_for("boss2"), @evidence, reason: "WRONG_COUNT") }
    if cancel_first
      cancel, approve = race_on_evidence(cancel_run, approve_run)
    else
      approve, cancel = race_on_evidence(approve_run, cancel_run)
    end
    assert_equal :ok, cancel[0], cancel[1].inspect
    assert_equal "CANCELLED", evidence_status(@evidence)
    assert_equal 1, audit_rows("CANCELLED").size
    if approve[0] == :ok
      assert_equal 1, audit_rows("APPROVAL_COMMITTED").size # approval first, then the contract's cancel of APPROVED
    else
      assert_equal "EVIDENCE_STATE", approve[1].message    # cancel first: the approval finds no PENDING row
      assert_equal [], audit_rows("APPROVAL_COMMITTED")
    end
    puts "\nPG-09(b) queued #{cancel_first ? 'cancel' : 'approve'} first; committed order: #{approve[0] == :ok ? 'approve then cancel' : 'cancel then approve (refused)'}"
    assert_auth_clean
  end

  test "PG-09 (b) approve queued first, cancel second: a serial outcome, never APPROVED after a successful cancel" do
    approve_cancel_race(cancel_first: false)
  end

  test "PG-09 (b) cancel queued first, approve second: a serial outcome, never APPROVED after a successful cancel" do
    approve_cancel_race(cancel_first: true)
  end

  # --- PG-14: SQLSTATE classes not covered by P07-A ------------------------------------------------------------
  test "PG-14 40001 is BUSY; 23503, 23514, 22003, 25P02 are 500 DB_ERROR with a fixed code only" do
    db = ActiveRecord::Base.connection
    other = raw_session
    serial = begin
      db.transaction do
        db.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ")
        db.select_value("SELECT status FROM be_period")
        other.exec("UPDATE be_period SET status=status")
        db.execute("UPDATE be_period SET status=status")
      end
      nil
    rescue ActiveRecord::SerializationFailure => e
      e
    ensure
      other.close
    end
    refute_nil serial, "REPEATABLE READ update after a concurrent commit must fail with 40001"
    assert_equal "40001", serial.cause.result.error_field(PG::PG_DIAG_SQLSTATE)
    assert Wms::Busy.busy?(serial)
    assert_equal [503, "BUSY"], Wms::ErrorMapper.call(serial).to_a.first(2)

    cases = {
      "23503" => "INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty,allocated_qty) VALUES (990001,99,99,99,99,NULL,'AVAILABLE',0,0)",
      "23514" => "UPDATE stock_slice SET on_hand_qty=-1",
      "22003" => "UPDATE stock_avail_ctrl SET unalloc_reserved_qty=1000000000000000"
    }
    lab.run(4)
    cases.each do |state, sql|
      err = assert_raises(ActiveRecord::StatementInvalid) { db.execute(sql) }
      assert_equal state, err.cause.result.error_field(PG::PG_DIAG_SQLSTATE), sql
      refute Wms::Busy.busy?(err), state
      assert_equal [500, "DB_ERROR", nil], Wms::ErrorMapper.call(err).to_a, "#{state}: fixed code, no SQL or DETAIL"
    end
    aborted = assert_raises(ActiveRecord::StatementInvalid) do
      db.transaction do
        begin
          db.execute(cases["23514"])
        rescue ActiveRecord::StatementInvalid
          nil
        end
        db.select_value("SELECT 1")
      end
    end
    assert_equal "25P02", aborted.cause.result.error_field(PG::PG_DIAG_SQLSTATE)
    assert_equal [500, "DB_ERROR"], Wms::ErrorMapper.call(aborted).to_a.first(2)
  end

  # --- L-2 (P07-C review): disabling the approver while a consumption that already checked the grant pauses ------
  # disable! revokes every grant of the user in the same transaction; with Q19 its scope_grant UPDATE waits for the
  # consumption's FOR SHARE, so the user stays ACTIVE (to other sessions) until the consumption has committed.
  test "L-2 disable! of the approver waits for the consumption that already checked the grant, then disables" do
    at18_setup
    boss = @users.fetch("boss")
    inside = Queue.new
    release = Queue.new
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(:verify_approval!, inside, release)) do
      first, first_pid = in_thread(:first) { consume }
      unlocked { inside.pop(timeout: TIMEOUT) } || flunk("the consumption never reached the approver recheck")
      second, second_pid = in_thread(:second) { Wms::UserAdmin.disable!(@admin, user_id: boss) }
      sql = wait_blocked(second_pid, by: first_pid)
      assert_match(/UPDATE scope_grant/, sql)
      assert_equal "ACTIVE", Wms::Sql.value("SELECT status FROM wms_user WHERE user_id=?", boss), "not committed yet"
      refute revoked?
      release << :go
      a = finish(first)
      b = finish(second)
      assert_equal [[:ok, :ok], boss], [[a[0], b[0]], b[1]], [a[1], b[1]].inspect
    end
    assert_equal "CONSUMED", evidence_status(@evidence)
    assert_equal "DISABLED", Wms::Sql.value("SELECT status FROM wms_user WHERE user_id=?", boss)
    assert revoked?
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM scope_grant WHERE user_id=? AND revoked_at IS NULL", boss)
    assert_equal [1, 1], [audit_rows("APPROVER_RECHECK").size, audit_rows("USER_DISABLED").size]
    assert_auth_clean
  end

  # --- ADR-DEV-029: two sessions must not remove the last global administrator ------------------------------------
  # The first session pauses after its audit row +kind+, before COMMIT; the second must wait for it.
  def paused_after(kind, first_run, second_run)
    inside = Queue.new
    release = Queue.new
    real = Wms::Audit.method(:write!)
    pause = lambda do |**kw|
      real.call(**kw).tap do
        if Thread.current[:p07c_role] == :first && kw[:kind] == kind
          inside << :in
          release.pop(timeout: TIMEOUT)
        end
      end
    end
    Wms::Audit.stub(:write!, pause) do
      first, first_pid = in_thread(:first, &first_run)
      unlocked { inside.pop(timeout: TIMEOUT) } || flunk("the first session never reached the pause")
      second, second_pid = in_thread(:second, &second_run)
      wait_blocked(second_pid, by: first_pid)
      release << :go
      [finish(first), finish(second)]
    end
  end

  test "R06 two administrators disable each other at once: one succeeds, the other is DENIED, one stays active" do
    configure_wms(account_admins: [[ISSUER, "admin"], [ISSUER, "g2"]])
    g2 = make_user("g2")
    a, b = paused_after("USER_DISABLED", -> { Wms::UserAdmin.disable!(@admin, user_id: g2) },
                        -> { Wms::UserAdmin.disable!(g2, user_id: @admin) })
    assert_equal [:ok, g2], a, a[1].inspect
    assert_equal [:error, "DENIED"], [b[0], b[1].message]
    assert_equal [@admin], Wms::GlobalAuthority.active_admin_ids
    assert_equal 1, audit_rows("USER_DISABLED").size
    assert_auth_clean
  end

  test "R11 a grant and the disabling of its user at once: disable waits and revokes the new grant too" do
    carol = make_user("carol")
    a, b = paused_after("GRANTED", -> { Wms::UserAdmin.grant!(@admin, user_id: carol, warehouse_id: 1, owner_id: 1, role: "VIEWER") },
                        -> { Wms::UserAdmin.disable!(@admin, user_id: carol) })
    assert_equal [:ok, :ok], [a[0], b[0]], [a[1], b[1]].inspect
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM scope_grant WHERE user_id=? AND revoked_at IS NULL", carol)
    assert_auth_clean
  end

  test "R12 a recovery during a running create_user! retries the number and re-enables a DISABLED account on PostgreSQL" do
    lost = make_user("lost")
    Wms::UserAdmin.disable!(@admin, user_id: lost)
    # the running server still has the old setting (the admin works there); the console has the new one
    Wms::GlobalAuthority.stub(:account_admin?, true) do
      configure_wms(account_admins: [[ISSUER, "fresh"]])
      a, b = paused_after("USER_CREATED", -> { Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: "other") },
                          -> { Wms::UserAdmin.recover_admin!(issuer: ISSUER, subject: "fresh", operator: "ops-01") })
      assert_equal [:ok, :ok], [a[0], b[0]], [a[1], b[1]].inspect
      refute_equal a[1], b[1].first
    end
    configure_wms(account_admins: [[ISSUER, "lost"]])
    assert_equal [lost, "USER_ENABLED"], Wms::UserAdmin.recover_admin!(issuer: ISSUER, subject: "lost", operator: "ops-01")
    assert_equal [lost], Wms::GlobalAuthority.active_admin_ids
    assert_auth_clean
  end

  test "R07 two recoveries at once: the second waits and is refused with ADMIN_EXISTS" do
    configure_wms(account_admins: [[ISSUER, "one"], [ISSUER, "two"]])
    run = ->(subject) { -> { Wms::UserAdmin.recover_admin!(issuer: ISSUER, subject: subject, operator: "ops-01") } }
    a, b = paused_after("USER_CREATED", run.("one"), run.("two"))
    assert_equal [:ok, "USER_CREATED"], [a[0], a[1].last], a[1].inspect
    assert_equal [:error, "ADMIN_EXISTS"], [b[0], b[1].message]
    assert_equal [a[1].first], Wms::GlobalAuthority.active_admin_ids
    assert_auth_clean
  end

  # --- PG-13 (P07-D, ADR-DEV-018 Q8): connection loss through the gateway ----------------------------------------
  # Wms::Busy treats ConnectionFailed / ConnectionNotEstablished as retryable; the gateway resends with the same
  # request_key on the reconnected pooled connection (max 3 attempts), then answers 503 BUSY.
  def terminate(pid) = ActiveRecord::Base.connection.select_value("SELECT pg_terminate_backend(#{Integer(pid)})")

  # Pauses the first attempt only, after +hook+ (inside the engine transaction, locks held).
  def pause_once(hook, inside, release)
    real = Wms::EngineGateway.method(:authorize_for)
    paused = false
    lambda do |principal, action|
      real.call(principal, action).tap do |policy|
        next if paused || Thread.current[:p07c_role] != :first
        paused = true
        original = policy.method(hook)
        policy.define_singleton_method(hook) do |*args|
          original.call(*args).tap do
            inside << :in
            release.pop(timeout: TIMEOUT)
          end
        end
      end
    end
  end

  def fault_events
    events = []
    sub = ActiveSupport::Notifications.subscribe("wms.system_fault") { |*, payload| events << payload }
    yield
    events
  ensure
    ActiveSupport::Notifications.unsubscribe(sub)
  end

  test "PG-13 (a) session terminated before COMMIT: the gateway resends the same key once and commits once" do
    run = receipt_run("CUT1", "alice")
    before = business_counts
    inside = Queue.new
    release = Queue.new
    faults = fault_events do
      Wms::EngineGateway.stub(:authorize_for, pause_once(:record_success!, inside, release)) do
        t, pid = in_thread(:first, &run)
        unlocked { inside.pop(timeout: TIMEOUT) } || flunk("the receipt never reached the pause")
        assert terminate(pid)
        release << :go
        r = finish(t)
        assert_equal :ok, r[0], r[1].inspect
      end
    end
    assert_equal [], faults, "an internal retry that succeeded is not a system fault"
    assert_equal [1, 1, 1, 1, 1], business_counts.zip(before).map { |a, b| a - b }
    assert_equal [1, 0, 0], %w[COMMAND_COMMITTED REPLAY_ALLOWED DENIED].map { |k| audit_rows(k).size }
    assert_auth_clean
    assert_invariants_clean
  end

  test "PG-13 (a) connection lost on every attempt: 3 attempts, 503 BUSY, nothing written, one system fault" do
    run = receipt_run("CUT3", "alice")
    before = business_counts
    killer = raw_session
    cuts = 0
    hook = lambda do |*, payload|
      next unless payload[:sql].start_with?('INSERT INTO "command_receipt"')
      cuts += 1
      killer.exec("SELECT pg_terminate_backend(#{ActiveRecord::Base.connection.select_value('SELECT pg_backend_pid()').to_i})")
    end
    err = nil
    faults = fault_events do
      ActiveSupport::Notifications.subscribed(hook, "sql.active_record") { err = assert_raises(StandardError) { run.call } }
    end
    assert_equal 3, cuts, "Q8: at most 3 attempts"
    assert Wms::Busy.busy?(err), err.inspect
    assert_equal [503, "BUSY", nil], Wms::ErrorMapper.call(err).to_a
    assert_equal before, business_counts
    assert_equal [[true, 3]], faults.map { |f| [f[:busy], f[:attempts]] }
    assert_equal [], audit_rows("COMMAND_COMMITTED")
    assert_invariants_clean
  ensure
    killer&.close
  end

  test "PG-13 (b) answer lost after COMMIT: the gateway resend is a replay, no second effect" do
    run = receipt_run("LOST1", "alice")
    before = business_counts
    me = Thread.current
    lost = false
    hook = lambda do |*, payload|
      next unless Thread.current == me && payload[:sql] == "COMMIT" && !lost
      lost = true
      raise ActiveRecord::ConnectionFailed, "simulated: connection lost after COMMIT"
    end
    result = ActiveSupport::Notifications.subscribed(hook, "sql.active_record") { run.call }
    assert lost
    stored = JSON.parse(BusinessEngine::CommandReceipt.find_by!(request_key: "LOST1").result_data)
    assert_equal stored, result
    assert_equal [1, 1, 1, 1, 1], business_counts.zip(before).map { |a, b| a - b }
    assert_equal [1, 1, 0], %w[COMMAND_COMMITTED REPLAY_ALLOWED DENIED].map { |k| audit_rows(k).size }
    assert_auth_clean
    assert_invariants_clean
  end
end
