require "test_helper"

# AUTH-04 F3 (D18, D19): which failures become a DENIED row. F09~F14.
# Permission or duty refusals -> exactly one DENIED row per refused attempt. Business failures and system faults ->
# the ops log only (Wms::Ops events), never a DENIED row.
class Wms::RefusalAuditTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  setup do
    setup_auth!
    Wms::Sql.run("INSERT OR IGNORE INTO party (party_id) VALUES (2)")
    make_user("alice", "RECEIVER")
    make_user("bob", "RECEIVER")
    make_user("counter", "COUNTER", "COUNT_EXECUTOR")
    make_user("boss", "SUPERVISOR", "CANCELLER")
    make_user("nobody")
    @events = Hash.new { |h, k| h[k] = [] }
    @subs = %w[wms.business_rejection wms.system_fault wms.alarm].map do |name|
      ActiveSupport::Notifications.subscribe(name) { |n, _s, _f, _i, payload| @events[n] << payload }
    end
  end

  teardown { @subs.each { |s| ActiveSupport::Notifications.unsubscribe(s) } }

  def denied_rows = audit_rows("DENIED")

  def receipt(key, tag, qty: 5, name: "alice")
    @bases ||= {}
    body = receipt_body(key, [(@bases[tag] ||= prepare_receipt_basis(tag, arrived_qty: 40)).merge(confirmed_qty: qty)])
    [body, -> { Wms::EngineGateway.receipt_confirm(body, principal: principal_for(name)) }]
  end

  def refused_with(klass, message, &block)
    error = assert_raises(klass, &block)
    assert_equal message, error.message
    error
  end

  def assert_no_fk_errors = assert_equal [], ActiveRecord::Base.connection.select_rows("PRAGMA foreign_key_check")

  test "F09 a revoked grant, another executor's resend and a missing origin each leave one DENIED row and the original refusal" do
    body, run_alice = receipt("R1", "a")
    run_alice.call
    before = business_counts

    # another executor resends the same key
    refused_with(BusinessEngine::Error, "DENIED") { Wms::EngineGateway.receipt_confirm(body, principal: principal_for("bob")) }
    assert_equal ["NOT_OWNER"], denied_rows.map { |r| r[:reason_code] }

    # a command made before user mode (no origin row): the same body resent by alice
    legacy_body, = receipt("R2", "b")
    BusinessEngine::Executor.call("RECEIPT_CONFIRM", legacy_body, authorize: allow_all, business_day: WmsTestDatabase::BUSINESS_DAY)
    refused_with(BusinessEngine::Error, "DENIED") { Wms::EngineGateway.receipt_confirm(legacy_body, principal: principal_for("alice")) }
    assert_equal %w[NOT_OWNER NOT_ORIGIN], denied_rows.map { |r| r[:reason_code] }

    # grant revoked before the call
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("alice", "RECEIVER"))
    other_body, run_other = receipt("R3", "c")
    refused_with(BusinessEngine::Error, "DENIED", &run_other)
    assert_equal %w[NOT_OWNER NOT_ORIGIN NO_GRANT], denied_rows.map { |r| r[:reason_code] }
    assert_equal 3, denied_rows.map { |r| r[:attempt_id] }.uniq.size
    assert_equal before.first + 1, business_counts.first # only the legacy command was added (by the test itself)
    assert_equal [["DENIED"] * 3, ["DENY"] * 3], [denied_rows.map { |r| r[:kind] }, denied_rows.map { |r| r[:decision] }]
    assert_no_fk_errors
    assert_auth_clean
  end

  test "F09 a grant revoked between the cheap check and the transaction is GRANT_REVOKED; a BUSY attempt before it writes nothing" do
    _body, run = receipt("R4", "d")
    admin = @admin
    real = Wms::EngineGateway.method(:authorize_for)
    attempts = 0
    built = []
    spy = lambda do |principal, action|
      real.call(principal, action).tap do |policy|
        built << policy
        attempts += 1
        attempt = attempts
        original = policy.method(:call)
        policy.define_singleton_method(:call) do |code, scope|
          original.call(code, scope).tap do
            next unless attempt == 2

            gid = Wms::Sql.value("SELECT grant_id FROM scope_grant WHERE user_id=? AND role_code='RECEIVER' AND revoked_at IS NULL", principal.user_id)
            Wms::UserAdmin.revoke!(admin, grant_id: gid)
          end
        end
      end
    end
    real_exec = BusinessEngine::Executor.method(:call)
    calls = 0
    flaky = ->(*a, **kw) { (calls += 1) == 1 ? raise(ActiveRecord::StatementTimeout, "busy") : real_exec.call(*a, **kw) }
    Wms::EngineGateway.stub(:authorize_for, spy) do
      BusinessEngine::Executor.stub(:call, flaky) { refused_with(BusinessEngine::Error, "DENIED", &run) }
    end
    assert_equal ["GRANT_REVOKED"], denied_rows.map { |r| r[:reason_code] }
    assert_equal 2, attempts
    # one trace number ties the attempts; the attempt ids stay separate and the DENIED row carries the last one
    assert_equal 1, built.map(&:trace_id).uniq.size
    refute_nil built.first.trace_id
    assert_equal 2, built.map(&:attempt_id).uniq.size
    assert_equal built.last.attempt_id, denied_rows.last[:attempt_id]
  end

  test "F10 quantity, count range and body conflict are business failures: one ops log event each, no DENIED row" do
    hold = shortage_fixture! # the lab fixture needs an empty database, so it comes first
    _b, run = receipt("Q1", "e", qty: 999) # more than was inspected
    error = assert_raises(BusinessEngine::Error, &run)
    refute_equal "DENIED", error.message
    first_body, run_first = receipt("Q2", "f")
    run_first.call
    changed = first_body.merge(lines: [first_body[:lines].first.merge(confirmed_qty: 6)])
    assert_equal "REQUEST_CONFLICT", assert_raises(BusinessEngine::Error) { Wms::EngineGateway.receipt_confirm(changed, principal: principal_for("alice")) }.message

    id = register_count("counter", hold)
    Wms::EvidenceService.approve(principal_for("boss"), id)
    variance = assert_raises(BusinessEngine::Error) { run_as("counter", "SHORTAGE_COUNT", count_input(hold, id, qty: 69)) }
    @codes = [error.message, "REQUEST_CONFLICT", variance.message]
    assert_equal [], denied_rows
    assert_equal @codes, @events["wms.business_rejection"].map { |e| e[:code] }
    assert_equal [], @events["wms.system_fault"]
  end

  test "F11 BUSY then success writes nothing between; BUSY exhausted and a database error are ops faults, never DENIED" do
    _b, run = receipt("B1", "g")
    real = BusinessEngine::Executor.method(:call)
    calls = 0
    once = ->(*a, **kw) { (calls += 1) == 1 ? raise(ActiveRecord::StatementTimeout, "busy") : real.call(*a, **kw) }
    BusinessEngine::Executor.stub(:call, once) { run.call }
    assert_equal [], denied_rows
    assert_equal 1, audit_rows("COMMAND_COMMITTED").size
    assert_equal [], @events["wms.system_fault"]

    _b2, run2 = receipt("B2", "h")
    BusinessEngine::Executor.stub(:call, ->(*, **) { raise ActiveRecord::StatementTimeout, "busy" }) do
      assert_raises(ActiveRecord::StatementTimeout, &run2)
    end
    assert_equal [true, 3], @events["wms.system_fault"].map { |e| [e[:busy], e[:attempts]] }.last
    BusinessEngine::Executor.stub(:call, ->(*, **) { raise ActiveRecord::StatementInvalid, "SECRET payload text" }) do
      assert_raises(ActiveRecord::StatementInvalid, &run2)
    end
    last = @events["wms.system_fault"].last
    assert_equal ["ActiveRecord::StatementInvalid", false], [last[:error_class], last[:busy]]
    refute_includes last.values.map(&:to_s).join(" "), "SECRET"
    assert_equal [], denied_rows
    assert_equal 2, @events["wms.system_fault"].size
  end

  test "F12 evidence register, approve, cancel and self approval each leave one final refusal and change nothing" do
    hold = shortage_fixture!
    id = register_count("counter", hold, ref: "OK1")
    evidence_before = Wms::Sql.all("SELECT * FROM count_evidence ORDER BY evidence_id")
    nobody = principal_for("nobody")
    refused_with(BusinessEngine::Error, "DENIED") { Wms::EvidenceService.register(nobody, purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: "NEW1", counted_qty: 20, hold_id: hold) }
    refused_with(BusinessEngine::Error, "DENIED") { Wms::EvidenceService.approve(nobody, id) }
    refused_with(BusinessEngine::Error, "DENIED") { Wms::EvidenceService.cancel(nobody, id, reason: "NO_NEED") }
    make_user("both", "COUNTER", "SUPERVISOR")
    own = register_count("both", hold, ref: "OWN")
    evidence_before = Wms::Sql.all("SELECT * FROM count_evidence ORDER BY evidence_id")
    refused_with(Wms::ServiceError, "SELF_APPROVAL") { Wms::EvidenceService.approve(principal_for("both"), own) }
    rows = denied_rows
    assert_equal %w[NO_GRANT NO_GRANT NO_GRANT SELF_APPROVAL], rows.map { |r| r[:reason_code] }
    assert_equal %w[EVIDENCE_REGISTER EVIDENCE_APPROVE EVIDENCE_CANCEL EVIDENCE_APPROVE], rows.map { |r| r[:action_code] }
    assert_equal [nil, id, id, own], rows.map { |r| r[:evidence_id] }
    assert_equal evidence_before, Wms::Sql.all("SELECT * FROM count_evidence ORDER BY evidence_id")
    assert_equal "PENDING", evidence_status(id)
    assert_empty @events["wms.business_rejection"] + @events["wms.system_fault"]
    assert_no_fk_errors
    assert_auth_clean
  end

  test "F13 an existing source of a pair the caller may not touch stays hidden and no audit row points at a rolled-back evidence" do
    hold = shortage_fixture!
    existing = register_count("counter", hold, ref: "SECRET-REF", qty: 20)
    make_user("elsewhere", "COUNTER", warehouse_id: 1, owner_id: 2)
    outsider = principal_for("elsewhere")
    known = assert_raises(BusinessEngine::Error) { Wms::EvidenceService.register(outsider, purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: "SECRET-REF", counted_qty: 20, hold_id: hold) }
    clash = assert_raises(BusinessEngine::Error) { Wms::EvidenceService.register(outsider, purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: "SECRET-REF", counted_qty: 7, hold_id: hold) }
    fresh = assert_raises(BusinessEngine::Error) { Wms::EvidenceService.register(outsider, purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: "NEVER-USED", counted_qty: 20, hold_id: hold) }
    assert_equal [known.message, known.class], [clash.message, clash.class]
    assert_equal [known.message, known.class], [fresh.message, fresh.class]
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM count_evidence")
    rows = denied_rows
    assert_equal 3, rows.size
    rows.each { |r| assert_nil r[:evidence_id]; assert_equal "NO_GRANT", r[:reason_code] }
    assert_equal [], Wms::Sql.all("SELECT * FROM auth_audit a WHERE evidence_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM count_evidence e WHERE e.evidence_id=a.evidence_id)")
    assert_equal [existing], Wms::Sql.all("SELECT evidence_id FROM count_evidence").map { |r| r[:evidence_id] }
    refute_includes rows.map(&:to_s).join, "SECRET-REF"
    assert_no_fk_errors
  end

  test "F13 a mistyped hold id cannot skip the pair check and reveal an existing source" do
    hold = shortage_fixture!
    register_count("counter", hold, ref: "SECRET-REF", qty: 20)
    make_user("elsewhere", "COUNTER", warehouse_id: 1, owner_id: 2)
    outsider = principal_for("elsewhere")
    [hold.to_s, hold.to_f, [hold]].each do |bad|
      error = assert_raises(BusinessEngine::Error) { Wms::EvidenceService.register(outsider, purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: "SECRET-REF", counted_qty: 7, hold_id: bad) }
      assert_equal "ID", error.message
    end
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM count_evidence")
  end

  test "a recorded denial reason with a different engine error is logged as a business failure, not as DENIED" do
    policy = Wms::ExecutionPolicy.new(principal: principal_for("alice"), action: "RECEIPT_CONFIRM")
    policy.send(:note_denial, "NO_GRANT")
    assert policy.denied?
    Wms::EngineGateway.classify!(policy, BusinessEngine::Error.new("PASS_LIMIT"), "t", "RECEIPT_CONFIRM")
    assert_equal [], denied_rows
    assert_equal ["PASS_LIMIT"], @events["wms.business_rejection"].map { |e| e[:code] }
  end

  test "F14 a failed refusal audit keeps the original refusal and raises an alarm; a failed success audit rolls everything back" do
    hold = shortage_fixture!
    real = Wms::Audit.method(:write!)
    failing = ->(kind) { ->(**kw) { kw[:kind] == kind ? raise(ActiveRecord::StatementInvalid, "audit down") : real.call(**kw) } }

    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("alice", "RECEIVER"))
    _b, run = receipt("D1", "i")
    Wms::Audit.stub(:write!, failing.("DENIED")) { refused_with(BusinessEngine::Error, "DENIED", &run) }
    assert_equal [], denied_rows
    Wms::Audit.stub(:write!, failing.("DENIED")) do
      refused_with(BusinessEngine::Error, "DENIED") { Wms::EvidenceService.register(principal_for("nobody"), purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: "X", counted_qty: 20, hold_id: hold) }
    end
    assert_equal 2, @events["wms.alarm"].size
    assert_equal ["DENIED_AUDIT_WRITE_FAILED"], @events["wms.alarm"].map { |e| e[:event] }.uniq
    @events["wms.alarm"].each do |e| # the trace number and the exception class survive; no exception text does
      assert_match(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/, e[:trace])
      assert_equal "ActiveRecord::StatementInvalid", e[:error_class]
      refute_includes e.values.map(&:to_s).join(" "), "audit down"
    end
    assert_equal [], @events["wms.system_fault"]

    # a success audit that cannot be written undoes the whole business transaction
    Wms::UserAdmin.grant!(@admin, user_id: @users["alice"], warehouse_id: 1, owner_id: 1, role: "RECEIVER")
    _b2, run2 = receipt("D2", "j")
    before = business_counts
    Wms::Audit.stub(:write!, failing.("COMMAND_COMMITTED")) { assert_raises(StandardError, &run2) }
    assert_equal before, business_counts
    id = register_count("counter", hold, ref: "A1")
    Wms::Audit.stub(:write!, failing.("APPROVAL_COMMITTED")) { assert_raises(StandardError) { Wms::EvidenceService.approve(principal_for("boss"), id) } }
    assert_equal "PENDING", evidence_status(id)
    assert_empty denied_rows
  end
end
