require "test_helper"

# AUTH-04 F19. Real SQLite file, two independent connections (one per thread), explicit sync points.
# Not the single-connection mock of AT12: here SQLite itself serializes the writers (BEGIN IMMEDIATE) and a waiting
# writer sees what the first one committed. SQLite only: this says nothing about PostgreSQL row locks (P07/P08).
# Ordering is made deterministic with queues; the short sleeps only give the waiting thread time to reach the lock.
class Wms::ConcurrencyTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  WAIT = 0.4

  setup do
    setup_auth!
    make_user("alice", "RECEIVER")
    @log = StringIO.new
    @saved_logger = Rails.logger
    Rails.logger = Logger.new(@log)
  end

  teardown { Rails.logger = @saved_logger }

  def busy_retries = @log.string.scan("[wms] BUSY retry").size

  def in_thread(role)
    Thread.new do
      Thread.current[:f19_role] = role
      Thread.current.report_on_exception = false
      ActiveRecord::Base.connection_pool.with_connection do
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        begin
          [:ok, yield, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
        rescue StandardError => e
          [:error, e, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
        end
      end
    end
  end

  def finish(thread)
    flunk "thread did not finish" unless thread.join(30)
    thread.value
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

  def receipt(key, tag = key)
    @bases ||= {}
    body = receipt_body(key, [(@bases[tag] ||= prepare_receipt_basis(tag, arrived_qty: 40)).merge(confirmed_qty: 5)])
    [body, -> { Wms::EngineGateway.receipt_confirm(body, principal: principal_for("alice")) }]
  end

  test "F19 two connections send the same key: one command, the waiting one gets the stored result" do
    _body, run = receipt("RACE1")
    inside = Queue.new
    release = Queue.new
    commands = business_counts.first
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(:begin_attempt!, inside, release)) do
      first = in_thread(:first, &run)
      inside.pop(timeout: 20) || flunk("the first writer never reached the sync point")
      second = in_thread(:second, &run) # blocks on the write lock the first one holds
      sleep WAIT
      assert second.alive?, "the second request must still be waiting for the lock"
      release << :go
      a = finish(first)
      b = finish(second)
      assert_equal [:ok, :ok], [a[0], b[0]], [a[1], b[1]].inspect
      assert_equal a[1], b[1] # the same stored result
      assert_operator b[2], :>=, WAIT * 0.8
    end
    assert_equal commands + 1, business_counts.first
    assert_equal 1, audit_rows("COMMAND_COMMITTED").size
    assert_equal 1, audit_rows("REPLAY_ALLOWED").size
    assert_equal [], audit_rows("DENIED")
    assert_equal 0, busy_retries # recorded: the wait stayed inside the 5000 ms busy timeout
    assert_auth_clean
    assert_invariants_clean
  end

  test "F19 a writer that waits longer than the busy timeout ends BUSY after its retries, writes nothing, and succeeds on a later same-key resend" do
    _body, run = receipt("RACE2")
    reconnect_with_timeout(30) # short busy timeout so the wait ends as BUSY
    inside = Queue.new
    release = Queue.new
    commands = business_counts.first
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(:begin_attempt!, inside, release)) do
      first = in_thread(:first, &run)
      inside.pop(timeout: 20) || flunk("the first writer never reached the sync point")
      second = in_thread(:second, &run)
      b = finish(second)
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
    gid = grant_id_of("alice", "RECEIVER")
    admin = @admin
    Wms::EngineGateway.stub(:authorize_for, pausing_authorizer(:record_success!, inside, release)) do
      first = in_thread(:first, &run)
      inside.pop(timeout: 20) || flunk("the request never reached the sync point")
      revoker = in_thread(:revoker) { Wms::UserAdmin.revoke!(admin, grant_id: gid) }
      sleep WAIT
      assert revoker.alive?, "the revoke must wait for the write lock"
      release << :go
      a = finish(first)
      r = finish(revoker)
      assert_equal [:ok, :ok], [a[0], r[0]], [a[1], r[1]].inspect
      assert_operator r[2], :>=, WAIT * 0.8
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
      executor = in_thread(:executor, &run)
      sleep WAIT
      assert executor.alive?, "the request must wait for the revoke's lock"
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
