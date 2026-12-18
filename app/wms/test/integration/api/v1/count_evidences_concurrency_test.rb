require "test_helper"
require_relative "../../../support/evidence_api_support"

# P09-03 IN03-30 (real two-connection BUSY) and IN03-31. Real SQLite file, two independent connections (one per
# thread) with explicit sync points, in the style of Wms::ConcurrencyTest. SQLite serializes the writers
# (BEGIN IMMEDIATE). This says nothing about PostgreSQL row locks (P07/P08).
class Api::V1::CountEvidencesConcurrencyTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include EvidenceApi

  setup do
    setup_evidence_world!
    @log = StringIO.new
    @saved_logger = Rails.logger
    Rails.logger = Logger.new(@log)
  end

  teardown do
    Rails.logger = @saved_logger
    teardown_evidence_world!
  end

  def busy_retries = @log.string.scan("[wms] BUSY retry").size
  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Runs the block on its own thread and connection. With `waiting:` the connection reports into that queue the
  # moment SQLite starts to wait for a lock, and gives up after `limit` seconds (then SQLite raises BUSY).
  def in_thread(role, waiting: nil, limit: 5.0)
    Thread.new do
      Thread.current[:p0903_role] = role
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
          if waiting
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
    flunk("#{role}: SQLite never reported a lock wait") unless waiting.pop(timeout: 20) == role
  end

  # The :first thread stops inside its transaction right after the audit row of its write was inserted.
  def pausing_audit(inside, release)
    real = Wms::Audit.method(:write!)
    lambda do |**kw|
      real.call(**kw).tap do
        next unless Thread.current[:p0903_role] == :first

        inside << :in
        release.pop(timeout: 20)
      end
    end
  end

  test "IN03-31 two connections approve the same evidence: one wins, the other gets EVIDENCE_STATE" do
    id = new_evidence("RACE-1")
    inside = Queue.new
    release = Queue.new
    waiting = Queue.new
    Wms::Audit.stub(:write!, pausing_audit(inside, release)) do
      first = in_thread(:first) { Wms::EvidenceService.approve(principal_for("bob"), id) }
      inside.pop(timeout: 20) || flunk("the first writer never reached the sync point")
      second = in_thread(:second, waiting: waiting) { Wms::EvidenceService.approve(principal_for("bob2"), id) }
      expect_wait(waiting, :second) # observed: the second connection is blocked on the first one's write lock
      release << :go
      a = finish(first)
      b = finish(second)
      assert_equal [:ok, id], a
      assert_equal :error, b[0]
      assert_equal "EVIDENCE_STATE", b[1].message
      assert_equal [409, "EVIDENCE_STATE"], Wms::ErrorMapper.call(b[1]).then { |r| [r.status, r.code] }
    end
    assert_equal ["APPROVED", @users["bob"], grant_id_of("bob", "SUPERVISOR")], evidence(id).values_at("status", "approved_by", "approved_grant_id")
    assert_equal [@users["bob"]], audit_rows("APPROVAL_COMMITTED").map { |r| r[:actor_id] }
    assert_equal [], denied_rows
    assert_auth_clean
  end

  test "IN03-31 approve against cancel: the cancel that commits first is never overwritten" do
    id = new_evidence("RACE-2")
    inside = Queue.new
    release = Queue.new
    waiting = Queue.new
    Wms::Audit.stub(:write!, pausing_audit(inside, release)) do
      first = in_thread(:first) { Wms::EvidenceService.cancel(principal_for("carl"), id, reason: "COUNT_ERROR") }
      inside.pop(timeout: 20) || flunk("the first writer never reached the sync point")
      second = in_thread(:second, waiting: waiting) { Wms::EvidenceService.approve(principal_for("bob"), id) }
      expect_wait(waiting, :second)
      release << :go
      assert_equal [:ok, id], finish(first)
      b = finish(second)
      assert_equal "EVIDENCE_STATE", b[1].message
    end
    assert_equal ["CANCELLED", nil, nil], evidence(id).values_at("status", "approved_by", "approved_grant_id")
    assert_equal [], audit_rows("APPROVAL_COMMITTED")
    assert_equal 1, audit_rows("CANCELLED").size
    approve_req(id, as: "bob") # the approver is not the canceller: no replay, still 409
    assert_error 409, "EVIDENCE_STATE"
  end

  test "IN03-30 a real second connection holds the write lock: 503 BUSY after three attempts, then the resend is answered" do
    id = new_evidence("RACE-3")
    reconnect_with_timeout(30) # the main connection waits at most 30 ms
    inside = Queue.new
    release = Queue.new
    Wms::Audit.stub(:write!, pausing_audit(inside, release)) do
      first = in_thread(:first) { Wms::EvidenceService.approve(principal_for("bob"), id) }
      inside.pop(timeout: 20) || flunk("the first writer never reached the sync point")
      approve_req(id, as: "bob") # the same user's request, while the lock is held
      assert_error 503, "BUSY"
      assert_equal 2, busy_retries # 3 attempts: a retry after the 1st and the 2nd
      release << :go
      assert_equal [:ok, id], finish(first)
    end
    assert_equal "APPROVED", evidence_status(id)
    assert_equal 1, audit_rows("APPROVAL_COMMITTED").size
    assert_equal [], denied_rows # BUSY is a fault, never a refusal
    approve_req(id, as: "bob") # the response of the first one was lost: the same user's resend is answered
    assert_response :ok
    assert_equal({ "evidence_id" => id, "status" => "APPROVED" }, response.parsed_body)
    assert_equal 1, audit_rows("APPROVAL_COMMITTED").size
    assert_auth_clean
  end
end
