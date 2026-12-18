# P07-C: two-session engine tests on PostgreSQL (P07 tests PG-04, PG-05, PG-06, PG-07, PG-10, PG-11, PG-12).
# Ordering uses PgConcurrency (gate in record_success!, test-side lock holders, pg_blocking_pids). No sleep decides a
# result: verdicts are row counts, reason codes and SQLSTATEs read after both sessions finished.
# Baseline business-day lock is FOR UPDATE (ADR-DEV-018 Q6). Inputs are EX-007 STEP 01~09 (stock 90, order SO1 80).
require "minitest"
require_relative "pg_concurrency_support"
require_relative "../test/full_lab"

class Pg04ConcurrencyTest < Minitest::Test
  include PgTestDatabase
  include PgConcurrency
  include BusinessEngine
  DAY = "2026-12-15"
  K1 = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze
  OWNER = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 }

  def setup
    super
    @db.execute("ALTER DATABASE #{@pg_db} SET lock_timeout = '#{TIMEOUT}s'")
    @db.execute("ALTER DATABASE #{@pg_db} SET deadlock_timeout = '200ms'")
    ActiveRecord::Base.connection_pool.disconnect!
    @db = ActiveRecord::Base.connection
  end

  def lab = @lab ||= FullLab.new
  def run_to(n) = (1..n).each { |i| lab.results[i] = lab.execute_step(i) }
  def free(k = K1) = BigDecimal(VAvailability.find_by(k).raw_available.to_s)
  def so1 = lab.results[9]["line_ids"].first

  def order(no, qty, product: 1)
    lab.issue("OUTBOUND_REGISTER", { request_key: "OR-#{no}", warehouse_id: 1, owner_id: 1, ship_to_party_id: 2,
                                     ext_order_no: no, split_no: 1, lines: [{ product_id: product, request_qty: qty }] })["line_ids"].first
  end

  def reserve(key, line, qty, policy)
    Executor.call("STOCK_RESERVE", { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: line,
                                     reserve_qty: qty }, authorize: policy)
  end

  def reserved_total = StockAvailCtrl.where(K1).sum(:unalloc_reserved_qty)

  def engine_views = PgSupport::INVARIANT_VIEWS - ["v_auth_errors"]

  # PG-04 (CON-001) ①: S1 holds its locks at the gate; S2 waits; S1 commits; S2 re-reads availability after the lock.
  def test_pg04_over_reservation_after_commit
    run_to(9)
    so2 = order("SO2", 70)
    gate = GatePolicy.new(allow: OWNER)
    s1 = session(:s1) { reserve("A", so1, 80, gate) }
    gate.wait_at_gate
    s2 = session(:s2) { reserve("B", so2, 70, GatePolicy.new(allow: OWNER, gate: false)) }
    sql = wait_blocked(s2.pid, by: s1.pid)
    assert_match(/be_period/, sql, "baseline FOR UPDATE on the business day: S2 waits there first (C-2)")
    gate.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal :ok, reason(r1)
    assert_equal "AVAILABLE", reason(r2), "S2 must see S1's reservation after waiting, not ORDER_LIMIT or success"
    assert_equal [BigDecimal("80"), BigDecimal("10")], [reserved_total, free]
    assert_nil CommandReceipt.find_by(request_key: "B"), "rejected command left its receipt"
    assert_clean_views(engine_views)
  end

  # PG-04 ②: S1 rolls back at the gate (injected), S2 then succeeds.
  def test_pg04_rollback_lets_second_succeed
    run_to(9)
    so2 = order("SO2", 70)
    gate = GatePolicy.new(allow: OWNER)
    s1 = session(:s1) { reserve("A", so1, 80, gate) }
    gate.wait_at_gate
    s2 = session(:s2) { reserve("B", so2, 70, GatePolicy.new(allow: OWNER, gate: false)) }
    wait_blocked(s2.pid, by: s1.pid)
    gate.fail!
    r1, r2 = wait_finished(s1, s2)
    assert_equal ["INJECTED_ROLLBACK", :ok], [reason(r1), reason(r2)]
    assert_equal [BigDecimal("70"), BigDecimal("20")], [reserved_total, free]
    assert_nil CommandReceipt.find_by(request_key: "A")
    assert_clean_views(engine_views)
  end

  # PG-04 variant: test-side session X holds the K row; both engine sessions queue; X lets go; PostgreSQL picks the order.
  # Exactly one reservation succeeds.
  def test_pg04_both_queue_exactly_one_wins
    run_to(9)
    so2 = order("SO2", 70)
    x = holder
    x.exec("BEGIN")
    x.exec("SELECT * FROM stock_avail_ctrl WHERE warehouse_id=1 AND owner_id=1 AND product_id=1 FOR UPDATE")
    s1 = session(:s1) { reserve("A", so1, 80, GatePolicy.new(allow: OWNER, gate: false)) }
    s2 = session(:s2) { reserve("B", so2, 70, GatePolicy.new(allow: OWNER, gate: false)) }
    xp = holder_pid(x)
    first = [s1, s2].map(&:pid)
    # one engine session waits on X (K row), the other on that session (business-day row)
    Timeout.timeout(TIMEOUT) { sleep 0.005 until first.any? { |p| blocking(p).include?(xp) } && first.all? { |p| blocking(p).any? } }
    x.exec("ROLLBACK")
    x.close
    results = wait_finished(s1, s2)
    assert_equal [:ok, "AVAILABLE"].sort_by(&:to_s), results.map { |r| reason(r) }.sort_by(&:to_s)
    won = results.index { |r| reason(r) == :ok }
    assert_equal won.zero? ? BigDecimal("80") : BigDecimal("70"), reserved_total
    assert_equal 1, CommandReceipt.where(request_key: %w[A B]).count
    assert_clean_views(engine_views)
  end

  # PG-06 (a): same request_key, same content, two sessions. S2 waits on the unique index, then replays S1's result.
  def test_pg06_same_key_same_content_effect_once
    run_to(9)
    gate = GatePolicy.new(allow: OWNER)
    other = GatePolicy.new(allow: OWNER, gate: false)
    s1 = session(:s1) { reserve("SAME", so1, 80, gate) }
    gate.wait_at_gate
    s2 = session(:s2) { reserve("SAME", so1, 80, other) }
    sql = wait_blocked(s2.pid, by: s1.pid)
    assert_match(/INSERT INTO "command_receipt"/, sql, "S2 waits on the uk_command_request index entry")
    events = WorkEvent.count
    gate.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal [:ok, :ok], [reason(r1), reason(r2)]
    assert_equal r1.last, r2.last, "the second answer is the stored result of the first"
    assert_equal 1, CommandReceipt.where(request_key: "SAME").count
    assert_equal events + 1, WorkEvent.count, "one reservation event for two submissions"
    assert_equal BigDecimal("80"), reserved_total
    assert_equal [1, 1, 0], [gate.calls[:record_success], other.calls[:record_replay], other.calls[:record_success]]
    assert_clean_views(engine_views)
  end

  # PG-06 (b): same key, different content: one succeeds, the other REQUEST_CONFLICT, effect once.
  def test_pg06_same_key_other_content_conflict
    run_to(9)
    gate = GatePolicy.new(allow: OWNER)
    s1 = session(:s1) { reserve("SAME", so1, 80, gate) }
    gate.wait_at_gate
    s2 = session(:s2) { reserve("SAME", so1, 40, GatePolicy.new(allow: OWNER, gate: false)) }
    wait_blocked(s2.pid, by: s1.pid)
    gate.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal [:ok, "REQUEST_CONFLICT"], [reason(r1), reason(r2)]
    assert_equal BigDecimal("80"), reserved_total
    assert_clean_views(engine_views)
  end

  # PG-06 (d): S1 rolls back at the gate; S2, waiting on the same key, then processes the request itself (once).
  def test_pg06_first_rolls_back_second_processes
    run_to(9)
    gate = GatePolicy.new(allow: OWNER)
    other = GatePolicy.new(allow: OWNER, gate: false)
    s1 = session(:s1) { reserve("SAME", so1, 80, gate) }
    gate.wait_at_gate
    s2 = session(:s2) { reserve("SAME", so1, 80, other) }
    wait_blocked(s2.pid, by: s1.pid)
    gate.fail!
    r1, r2 = wait_finished(s1, s2)
    assert_equal ["INJECTED_ROLLBACK", :ok], [reason(r1), reason(r2)]
    assert_equal [1, 0], [other.calls[:record_success], other.calls[:record_replay]]
    assert_equal 1, CommandReceipt.where(request_key: "SAME").count
    assert_equal BigDecimal("80"), reserved_total
    assert_clean_views(engine_views)
  end

  # PG-06 lock_timeout variant (design 10절 미확인): a wait on the unique index entry obeys lock_timeout (55P03).
  def test_pg06_unique_wait_obeys_lock_timeout
    run_to(9)
    gate = GatePolicy.new(allow: OWNER)
    s1 = session(:s1) { reserve("SAME", so1, 80, gate) }
    gate.wait_at_gate
    s2 = session(:s2) do
      ActiveRecord::Base.connection.execute("SET lock_timeout='100ms'")
      reserve("SAME", so1, 80, GatePolicy.new(allow: OWNER, gate: false))
    ensure
      ActiveRecord::Base.connection.execute("RESET lock_timeout")
    end
    r2 = s2.result
    gate.release!
    r1 = s1.result
    assert_equal :ok, reason(r1)
    assert_kind_of ActiveRecord::LockWaitTimeout, error_of(r2)
    assert_equal "55P03", sqlstate(error_of(r2))
    assert_equal 1, CommandReceipt.where(request_key: "SAME").count
  end
end
