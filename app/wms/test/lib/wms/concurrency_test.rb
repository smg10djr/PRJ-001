require "test_helper"

# AUTH-04 F19. Real SQLite file, two independent connections (one per thread), explicit sync points.
# Not the single-connection mock of AT12: here SQLite itself serializes the writers (BEGIN IMMEDIATE) and a waiting
# writer sees what the first one committed. SQLite only: this says nothing about PostgreSQL row locks (P07/P08).
#
# The waiting side is OBSERVED, not assumed: each waiting connection gets a SQLite busy handler that reports the
# moment SQLite finds the database locked for it. The first connection is released only after that report arrives,
# so neither a sleep nor Thread#alive? decides anything. The handler also enforces the busy limit like a busy timeout.
class Wms::ConcurrencyTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  setup do
    setup_auth!
    make_user("alice", "RECEIVER")
    make_user("bob", "RECEIVER")
    @log = StringIO.new
    @saved_logger = Rails.logger
    Rails.logger = Logger.new(@log)
  end

  teardown { Rails.logger = @saved_logger }

  def busy_retries = @log.string.scan("[wms] BUSY retry").size

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Runs the block on its own thread and connection. With `waiting:`, the connection reports into that queue every time
  # SQLite starts to wait for a lock, and gives up after `limit` seconds (then SQLite raises BUSY).
  def in_thread(role, waiting: nil, limit: 5.0)
    Thread.new do
      Thread.current[:f19_role] = role
      Thread.current.report_on_exception = false
      ActiveRecord::Base.connection_pool.with_connection do
        raw = ActiveRecord::Base.connection.raw_connection
        configured = ActiveRecord::Base.connection_pool.db_config.configuration_hash[:timeout]
        if waiting
          began = nil
          raw.busy_handler do |count|
            if count.zero?
              began = clock
              waiting << role
            end
            clock - began <= limit && (sleep(0.005) || true)
          end
        end
        begin
          [:ok, yield]
        rescue StandardError => e
          [:error, e]
        ensure
          if waiting # the pooled connection goes back as it was (a connection the pool already closed needs nothing)
            begin
              raw.busy_handler_timeout = configured
            rescue SQLite3::Exception
              nil
            end
          end
        end
      end
    end
  end

  def finish(thread)
    flunk "thread did not finish" unless thread.join(30)
    thread.value
  end

  def expect_wait(waiting, role)
    seen = waiting.pop(timeout: 20)
    flunk("#{role}: SQLite never reported a lock wait") unless seen == role
  end

  # A policy factory whose policy pauses inside the engine transaction (after `hook`) for the :first thread.
  def pausing_authorizer(hook, inside, release)
    real = Wms::EngineGateway.method(:authorize_for)
    lambda do |principal, action|
      real.call(principal, action).tap do |policy|
        next unless Thread.current[:f19_role] == :first

        original = policy.method(hook)
        policy.define_singleton_method(hook) do |*args|
          original.call(*args).tap do
            inside << :in
            release.pop(timeout: 20)
          end
        end
      end
    end
  end

  def receipt(key, tag = key, name: "alice", body: nil)
    @bases ||= {}
    body ||= receipt_body(key, [(@bases[tag] ||= prepare_receipt_basis(tag, arrived_qty: 40)).merge(confirmed_qty: 5)])
    [body, -> { Wms::EngineGateway.receipt_confirm(body, principal: principal_for(name)) }]
  end

  test "F19 two connections send the same key: SQLite makes the second wait, then it gets the stored result" do
    _body, run = receipt("RACE1")
    inside = Queue.new
    release = Queue.new
    waiting = Queue.new
    commands = business_counts.first
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(:begin_attempt!, inside, release)) do
      first = in_thread(:first, &run)
      inside.pop(timeout: 20) || flunk("the first writer never reached the sync point")
      second = in_thread(:second, waiting: waiting, &run)
      expect_wait(waiting, :second) # observed: the second connection is blocked on the first one's write lock
      release << :go
      a = finish(first)
      b = finish(second)
      assert_equal [:ok, :ok], [a[0], b[0]], [a[1], b[1]].inspect
      assert_equal a[1], b[1] # the same stored result
    end
    assert_equal commands + 1, business_counts.first
    assert_equal 1, audit_rows("COMMAND_COMMITTED").size
    assert_equal 1, audit_rows("REPLAY_ALLOWED").size
    assert_equal [], audit_rows("DENIED")
    assert_equal 0, busy_retries # recorded: the wait stayed inside the busy limit
    assert_auth_clean
    assert_invariants_clean
  end

  test "F19 two different users send the same key: one success, the other is refused, sees no stored result and changes nothing" do
    body, = receipt("RACE5")
    run_alice = -> { Wms::EngineGateway.receipt_confirm(body, principal: principal_for("alice")) }
    run_bob = -> { Wms::EngineGateway.receipt_confirm(body, principal: principal_for("bob")) }
    inside = Queue.new
    release = Queue.new
    waiting = Queue.new
    before = business_counts
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(:begin_attempt!, inside, release)) do
      first = in_thread(:first, &run_alice)
      inside.pop(timeout: 20) || flunk("the first writer never reached the sync point")
      second = in_thread(:second, waiting: waiting, &run_bob)
      expect_wait(waiting, :second)
      release << :go
      a = finish(first)
      b = finish(second)
      assert_equal :ok, a[0], a[1].inspect
      assert_equal :error, b[0]
      assert_kind_of BusinessEngine::Error, b[1]
      assert_equal "DENIED", b[1].message
      assert_equal 403, Wms::ErrorMapper.call(b[1]).status
      assert_kind_of Hash, a[1] # only the first executor got a result; the other one got an error and no result
    end
    command = BusinessEngine::CommandReceipt.find_by!(request_key: "RACE5")
    legs = Wms::Sql.value("SELECT count(*) FROM stock_ledger l JOIN work_event e ON e.event_id=l.event_id WHERE e.command_id=?", command.command_id)
    # exactly one command, receipt, receipt line and event were added, and the ledger grew only by that command's legs
    assert_equal [1, 1, 1, 1, legs], business_counts.zip(before).map { |after, was| after - was }
    assert_equal [@users["alice"]], audit_rows("COMMAND_COMMITTED").map { |r| r[:actor_id] }
    assert_equal [], audit_rows("REPLAY_ALLOWED")
    denied = audit_rows("DENIED")
    assert_equal [[@users["bob"], "NOT_OWNER"]], denied.map { |r| [r[:actor_id], r[:reason_code]] }
    assert_auth_clean
    assert_invariants_clean
  end

  test "F19 a writer that waits past the busy limit ends BUSY after its retries, writes nothing, and succeeds on a later same-key resend" do
    _body, run = receipt("RACE2")
    reconnect_with_timeout(30) # the configured limit for the other connections; the waiting one enforces 30 ms itself
    inside = Queue.new
    release = Queue.new
    waiting = Queue.new
    commands = business_counts.first
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(:begin_attempt!, inside, release)) do
      first = in_thread(:first, &run)
      inside.pop(timeout: 20) || flunk("the first writer never reached the sync point")
      second = in_thread(:second, waiting: waiting, limit: 0.03, &run)
      b = finish(second)
      expect_wait(waiting, :second) # SQLite reported the lock wait before the BUSY ended it
      assert_equal :error, b[0]
      assert Wms::Busy.busy?(b[1]), b[1].class.to_s
      release << :go
      a = finish(first)
      assert_equal :ok, a[0]
    end
    assert_equal 2, busy_retries # 3 attempts: retry after the 1st and 2nd
    assert_equal commands + 1, business_counts.first
    assert_equal [], audit_rows("DENIED") # BUSY is a fault, never a refusal
    again = run.call # the same key sent again once the lock is free
    refute_nil again
    assert_equal commands + 1, business_counts.first
    assert_equal 1, audit_rows("REPLAY_ALLOWED").size
    assert_auth_clean
  end

  test "F19 revoke after the check: the running request commits first, the revoke waits, and later requests are refused" do
    _body, run = receipt("RACE3")
    inside = Queue.new
    release = Queue.new
    waiting = Queue.new
    gid = grant_id_of("alice", "RECEIVER")
    admin = @admin
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(:record_success!, inside, release)) do
      first = in_thread(:first, &run)
      inside.pop(timeout: 20) || flunk("the request never reached the sync point")
      revoker = in_thread(:revoker, waiting: waiting) { Wms::UserAdmin.revoke!(admin, grant_id: gid) }
      expect_wait(waiting, :revoker) # observed: the revoke is blocked behind the running request
      release << :go
      a = finish(first)
      r = finish(revoker)
      assert_equal [:ok, :ok], [a[0], r[0]], [a[1], r[1]].inspect
    end
    committed = audit_rows("COMMAND_COMMITTED").first
    revoked = audit_rows("REVOKED").find { |row| row[:grant_id] == gid }
    assert_equal gid, committed[:grant_id]
    assert_operator committed[:audit_id], :<, revoked[:audit_id]
    _b2, run_again = receipt("RACE3B")
    error = assert_raises(BusinessEngine::Error, &run_again)
    assert_equal "DENIED", error.message
    assert_equal ["NO_GRANT"], audit_rows("DENIED").map { |row| row[:reason_code] }
    assert_auth_clean
  end

  test "F19 revoke before the transaction: the request passes the cheap check, waits, then is refused as GRANT_REVOKED with no business row" do
    _body, run = receipt("RACE4")
    gid = grant_id_of("alice", "RECEIVER")
    admin = @admin
    inside = Queue.new
    release = Queue.new
    waiting = Queue.new
    real = Wms::Audit.method(:write!)
    pausing_write = lambda do |**kw|
      real.call(**kw).tap do
        if Thread.current[:f19_role] == :revoker && kw[:kind] == "REVOKED"
          inside << :in
          release.pop(timeout: 20)
        end
      end
    end
    commands = business_counts.first
    Wms::Audit.stub(:write!, pausing_write) do
      revoker = in_thread(:revoker) { Wms::UserAdmin.revoke!(admin, grant_id: gid) }
      inside.pop(timeout: 20) || flunk("the revoke never reached the sync point")
      executor = in_thread(:executor, waiting: waiting, &run)
      expect_wait(waiting, :executor) # observed: the request is blocked behind the revoke's lock
      release << :go
      assert_equal :ok, finish(revoker)[0]
      e = finish(executor)
      assert_equal :error, e[0]
      assert_equal "DENIED", e[1].message
    end
    assert_equal commands, business_counts.first
    assert_equal ["GRANT_REVOKED"], audit_rows("DENIED").map { |row| row[:reason_code] }
    assert_operator audit_rows("REVOKED").last[:audit_id], :<, audit_rows("DENIED").last[:audit_id]
    assert_equal [], audit_rows("COMMAND_COMMITTED")
    assert_auth_clean
    assert_invariants_clean
  end
end
