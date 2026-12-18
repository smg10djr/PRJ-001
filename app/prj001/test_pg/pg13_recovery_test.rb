# P07-D: PG-13 recovery after a lost connection on PostgreSQL, then PG-01 again on the recovered database.
#   (a) the session is terminated (pg_terminate_backend) while the engine holds its locks before COMMIT:
#       the server rolls everything back (receipt included); the same request_key on the reconnected session succeeds once.
#   (b) the response is lost after COMMIT: the same request_key returns the stored result; no second effect.
#   (c) a session waiting for a lock is terminated: the lock holder is unaffected and the waiter changed nothing.
#   PG-01 after (a): EX-007 STEP 10 is cut off mid-transaction once, resent, and the 20 steps still match the document
#   (28 tables, 78 rows, per-step summary).
# Active Record 8.0.2 raises ActiveRecord::ConnectionFailed for a terminated backend and reconnects on the next use.
# Server crash, WAL recovery and restore from backup are outside P07 (ADR-DEV-002 stage 3).
require "minitest"
require_relative "pg_concurrency_support"
require_relative "../test/full_lab"

class Pg13RecoveryTest < Minitest::Test
  include PgTestDatabase
  include PgConcurrency
  include BusinessEngine
  DAY = "2026-12-15"
  K1 = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze
  OWNER = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 }
  TABLES = %w[command_receipt work_event stock_ledger stock_commitment].freeze

  def setup
    super
    @db.execute("ALTER DATABASE #{@pg_db} SET lock_timeout = '#{TIMEOUT}s'")
    ActiveRecord::Base.connection_pool.disconnect!
    @db = ActiveRecord::Base.connection
  end

  def lab = @lab ||= FullLab.new
  def run_to(n) = (1..n).each { |i| lab.results[i] = lab.execute_step(i) }
  def so1 = lab.results[9]["line_ids"].first
  def no_gate = GatePolicy.new(allow: OWNER, gate: false)
  def engine_views = PgSupport::INVARIANT_VIEWS - ["v_auth_errors"]
  def reserved = StockAvailCtrl.where(K1).sum(:unalloc_reserved_qty)

  def input(key, qty = 80) = { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: so1, reserve_qty: qty }
  def reserve(key, policy, qty = 80) = Executor.call("STOCK_RESERVE", input(key, qty), authorize: policy)
  def attempt
    [:ok, yield]
  rescue StandardError => e
    [:err, e]
  end

  def terminate(pid) = @db.select_value("SELECT pg_terminate_backend(#{Integer(pid)})")

  # (a) terminated while holding locks before COMMIT, then the same key once more on the same (reconnected) session.
  def test_pg13a_terminated_before_commit_then_same_key_succeeds_once
    run_to(9)
    before = table_counts(*TABLES)
    gate = GatePolicy.new(allow: OWNER)
    s1 = session(:s1) do
      first = attempt { reserve("K", gate) }
      after_cut = table_counts_in_session
      second = attempt { reserve("K", no_gate) }
      [first, after_cut, second]
    end
    gate.wait_at_gate
    assert terminate(s1.pid)
    gate.release!
    _, (first, after_cut, second) = s1.result
    assert_kind_of ActiveRecord::ConnectionFailed, first.last, "a terminated backend surfaces as ConnectionFailed"
    assert_equal before, after_cut, "the server rolled the whole command back, receipt included"
    assert_equal :ok, second.first, second.last.inspect
    assert_equal 1, CommandReceipt.where(request_key: "K").count
    assert_equal before.zip([1, 1, 1, 1]).map(&:sum), table_counts(*TABLES), "one receipt, one event, one ledger leg, one commitment: no second effect"
    assert_equal BigDecimal("80"), reserved
    assert_clean_views(engine_views)
  end

  def table_counts_in_session = TABLES.map { |t| ActiveRecord::Base.connection.select_value("SELECT count(*) FROM #{t}").to_i }

  # (b) COMMIT reached the server but the answer never came back: the resend replays the stored result.
  #     The IOError is raised after COMMIT ran, so Active Record's rollback prints "there is no transaction in progress".
  def test_pg13b_response_lost_after_commit_replays
    run_to(9)
    s1 = session(:s1) do
      me = Thread.current
      lost = false
      hook = lambda do |*, payload|
        next unless Thread.current == me && payload[:sql] == "COMMIT" && !lost
        lost = true
        raise IOError, "simulated: response lost after COMMIT"
      end
      first = ActiveSupport::Notifications.subscribed(hook, "sql.active_record") { attempt { reserve("K", no_gate) } }
      counts = table_counts_in_session
      second = attempt { reserve("K", no_gate) }
      [first, counts, second]
    end
    _, (first, counts, second) = s1.result
    assert_equal [:err, IOError], [first.first, first.last.class]
    stored = JSON.parse(CommandReceipt.find_by!(request_key: "K").result_data)
    assert_equal :ok, second.first
    assert_equal stored, second.last, "the resend gets the stored result"
    assert_equal counts, table_counts(*TABLES), "the resend wrote nothing"
    assert_equal BigDecimal("80"), reserved
  end

  # (c) a waiting session is terminated: the holder commits normally; the waiter left nothing.
  def test_pg13c_waiting_session_terminated
    run_to(9)
    gate = GatePolicy.new(allow: OWNER)
    s1 = session(:s1) { reserve("A", gate, 50) }
    gate.wait_at_gate
    s2 = session(:s2) { reserve("B", no_gate, 20) }
    wait_blocked(s2.pid, by: s1.pid)
    assert terminate(s2.pid)
    r2 = s2.result
    assert_kind_of ActiveRecord::ConnectionFailed, error_of(r2)
    gate.release!
    assert_equal :ok, reason(s1.result)
    assert_nil CommandReceipt.find_by(request_key: "B")
    assert_equal BigDecimal("50"), reserved
    assert_equal :ok, reason(session(:s3) { reserve("B", no_gate, 20) }.result), "B can be sent again later"
    assert_equal BigDecimal("70"), reserved
    assert_clean_views(engine_views)
  end

  # PG-01 after recovery: STEP 10 (EX007-10 reservation) is cut off once right after its receipt insert; the lab resends
  # it and finishes. Every step and the final 28 tables / 78 rows still match the EX-007 V2.3 document.
  def test_pg01_again_after_connection_loss_at_step_10
    lab.run(9)
    cut = false
    killer = PG.connect(PgSupport.url_for(@pg_db))
    hook = lambda do |*, payload|
      next if cut || !payload[:sql].start_with?('INSERT INTO "command_receipt"')
      next unless Array(payload[:type_casted_binds]).include?("EX007-10")
      cut = true
      killer.exec("SELECT pg_terminate_backend(#{ActiveRecord::Base.connection.select_value('SELECT pg_backend_pid()').to_i})")
    end
    err = ActiveSupport::Notifications.subscribed(hook, "sql.active_record") do
      assert_raises(ActiveRecord::ConnectionFailed) { lab.execute_step(10) }
    end
    killer.close
    assert cut, "the cut point was reached"
    assert_nil CommandReceipt.find_by(request_key: "EX007-10"), "nothing of the cut step remains"
    refute_nil err
    lab.run(20) # resends STEP 10 and continues; compare_step after every step, compare_tables at the end
    assert_equal [28, 78], [lab.tables.size, lab.tables.values.sum]
    assert_equal [11, 14], [WorkEvent.count, StockLedger.count]
    assert_clean_views(engine_views)
  end
end
