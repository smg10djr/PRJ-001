# SV-03 on PostgreSQL: SV-T05 two-session verdicts (reverse-order commit, same-key concurrent change, lease expiry, concurrent
# claim, failure while saving) and the PostgreSQL-only capture candidate (c). Needs DATABASE_URL (superuser; creates and drops
# test databases like test_pg/). Run from app/prj001:
#   DATABASE_URL=postgres://postgres@localhost:5433/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv03_pg_test.rb --seed 1234
# No sleep decides a verdict: ordering uses the engine's record_success! gate (test_pg/pg_concurrency_support.rb).
require "minitest/autorun"
require_relative "../../prj001/test_pg/pg_concurrency_support"
require_relative "../../prj001/test/full_lab"
require_relative "sv03_lab"

class Sv03PgTest < Minitest::Test
  include PgTestDatabase
  include PgConcurrency
  include BusinessEngine
  DAY = "2026-12-15"
  BASE = "2026-12-14"
  NOW = "2026-12-18 09:00:00"
  COMMON = { warehouse_id: 1, owner_id: 1 }.freeze
  OWNER = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 }

  # GatePolicy that also registers the changed keys inside the engine transaction (candidate b), before waiting at the gate.
  class CaptureGate < PgConcurrency::GatePolicy
    def record_success!(resource, row, scopes)
      Sv03.capture(ActiveRecord::Base.connection, row.command_id, NOW) if resource == :command
      super
    end
  end

  def setup
    super
    @db.execute("ALTER DATABASE #{@pg_db} SET lock_timeout = '#{TIMEOUT}s'")
    @db.execute("ALTER DATABASE #{@pg_db} SET deadlock_timeout = '200ms'")
    ActiveRecord::Base.connection_pool.disconnect!
    @db = ActiveRecord::Base.connection
    Sv03.install(@db)
    @old_lock = ENV["PRJ001_PERIOD_LOCK"]
    ENV["PRJ001_PERIOD_LOCK"] = "share" # P07-C test switch: lets commands on other products run side by side (see pg05)
  end

  def teardown
    ENV["PRJ001_PERIOD_LOCK"] = @old_lock
    super
  end

  def lab = @lab ||= FullLab.new
  def run_to(n) = (1..n).each { |i| lab.results[i] = lab.execute_step(i) }
  def so1 = lab.results[9]["line_ids"].first
  def gate(**o) = CaptureGate.new(allow: OWNER, **o)
  def plain = gate(gate: false)

  def doc(code, key, lines, **extra)
    Executor.call(code, COMMON.merge(request_key: key, lines: lines).merge(extra), authorize: GatePolicy.new(allow: OWNER, gate: false))
  end

  def inbound_ready(products, qty: 40)
    products.each do |p|
      next if Product.exists?(p)
      Product.create!(product_id: p)
      StockAvailCtrl.create!(**COMMON, product_id: p)
    end
    plan = doc("INBOUND_REGISTER", "PX", products.map { |p| { product_id: p, plan_base_qty: qty } }, doc_no: "PX")["line_ids"]
    arrivals = doc("ARRIVAL_REGISTER", "AX", plan.zip(products).map { |id, p| { inbound_line_id: id, actual_product_id: p, lot_id: nil, arrived_base_qty: qty } },
                   doc_no: "AX", dock_location_id: 1)["line_ids"]
    checks = doc("INSPECTION_REGISTER", "IX", arrivals.map { |a| { arrival_line_id: a, portion_no: 1, pass_qty: qty, fail_qty: 0 } })["line_ids"]
    arrivals.zip(checks)
  end

  def receipt(key, pairs, qty, policy)
    rows = pairs.map { |a, i| { arrival_line_id: a, inspection_id: i, confirmed_qty: qty } }
    Executor.call("RECEIPT_CONFIRM", { request_key: key, source_id: key, effective_date: DAY, lines: rows }, authorize: policy)
  end

  def reserve(key, line, qty, policy)
    Executor.call("STOCK_RESERVE", { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: line, reserve_qty: qty }, authorize: policy)
  end

  def keys_of(command_key)
    cid = CommandReceipt.find_by!(request_key: command_key).command_id
    @db.select_rows("SELECT key_type, key_id FROM lab_change WHERE command_id = #{cid}").map { |k, i| [k, i.to_i] }.sort
  end

  def expected_keys(command_key)
    cid = CommandReceipt.find_by!(request_key: command_key).command_id
    @db.select_rows(<<~SQL).map { |k, i| [k, i.to_i] }.sort
      SELECT DISTINCT 'SLICE', l.slice_id FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id WHERE e.command_id = #{cid} AND l.on_hand_delta <> 0
      UNION SELECT DISTINCT 'COMMIT', l.commitment_id FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id WHERE e.command_id = #{cid} AND l.commitment_delta <> 0
    SQL
  end

  def worker(id, lease = 60) = Sv03::Worker.new(ActiveRecord::Base.connection, id, BASE, lease_secs: lease)
  def now(plus = 0) = Time.utc(2026, 12, 18, 9, 0, 0).+(plus).strftime("%Y-%m-%d %H:%M:%S")

  # Two scopes: product 1 (reserve, at the gate) and product 2 (receipt, commits first). A has the lower event id.
  def reverse_commit_setup
    run_to(9)
    pair = inbound_ready([2])
    Sv03.build_baseline(@db, BASE)
    @h0 = Sv03.pg_horizon(@db)
    a = gate
    s1 = session(:a) { reserve("RA", so1, 80, a) }
    a.wait_at_gate
    s2 = session(:b) { receipt("RB", pair, 30, plain) }
    [a, s1, s2]
  end

  # SV-T05-01 candidate (a): the event-id watermark skips a command that took its id first but committed last.
  def test_t05_01_reverse_commit_a_watermark_misses_b_and_c_do_not
    holders = Sv03.horizon_holders(@db)
    flunk Sv03.horizon_message(holders) unless holders.empty? # pre-check (review R-02): a foreign open transaction pins the cluster-wide horizon
    a, s1, s2 = reverse_commit_setup
    h0 = @h0
    rb = s2.result
    assert_equal :ok, reason(rb), "B (other product) commits while A is still open: PRJ001_PERIOD_LOCK=share"
    ev_a = @db.select_value("SELECT COUNT(*) FROM work_event WHERE command_id IN (SELECT command_id FROM command_receipt WHERE request_key='RA')").to_i
    assert_equal 0, ev_a, "A's event is not visible yet"
    wm = Sv03.max_event(@db)
    h1 = Sv03.pg_horizon(@db)
    assert_equal [], Sv03.keys_by_xmin(@db, h0, h1), "candidate (c): nothing readable while A (the oldest open transaction) runs, B is deferred too"
    # (b) after B only: worker processes B's keys
    w = worker("w1")
    claimed = w.claim(now)
    assert_equal expected_keys("RB"), claimed.map { |k, i, _| [k, i] }.sort
    assert_equal :done, w.complete(claimed, now(1))[:status]
    a.release!
    ra, = wait_finished(s1)
    assert_equal :ok, reason(ra)
    keys_a = expected_keys("RA")
    refute_empty keys_a
    # (a) misses A completely
    after = Sv03.keys_after_event(@db, wm)
    assert_empty after & keys_a, "candidate (a): A took the lower event id and committed after the watermark moved: missed"
    assert_equal [], keys_a - Sv03.keys_after_event(@db, 0), "a rescan from 0 would still find it (the loss is the watermark, not the data)"
    # (b) register: A's rows appeared after commit and are still pending
    assert_equal keys_a, keys_of("RA")
    got = worker("w2").claim(now(2))
    assert_equal keys_a, got.map { |k, i, _| [k, i] }.sort
    assert_equal :done, worker("w2").complete(got, now(3))[:status]
    assert_equal 0, Sv03.pending_count(@db)
    # (c) horizon moved past both: both found in the next range
    h2 = Sv03.pg_horizon(@db)
    in_range = Sv03.keys_by_xmin(@db, h0, h2)
    assert_equal [], (keys_a + expected_keys("RB")) - in_range, "candidate (c) finds both once no older transaction is open"
  end

  # SV-T05-02 the same key changed again while the worker is between reading its list and saving.
  def test_t05_02_same_key_changed_during_the_check_is_not_lost
    run_to(9)
    Sv03.build_baseline(@db, BASE)
    reserve("S1", so1, 30, gate(gate: false))
    assert_equal 1, @db.select_value("SELECT COUNT(DISTINCT key_id) FROM lab_change WHERE key_type='COMMIT'").to_i.then { |n| n.zero? ? 1 : 1 }
    w = worker("w1")
    claimed = w.claim(now)
    commit_keys = claimed.select { |k, _| k == "COMMIT" }
    refute_empty commit_keys
    during = proc do
      s = session(:b) { reserve("S2", so1, 20, CaptureGate.new(allow: OWNER, gate: false)) }
      assert_equal :ok, reason(s.result)
    end
    res = w.complete(claimed, now(1), after_check: during)
    assert_equal :done, res[:status]
    assert_empty res[:findings], "no false alarm: S2 committed after the worker's snapshot, its rows are not in this round"
    pend = Sv03.pending_keys(@db)
    assert_equal keys_of("S2").select { |k, _| %w[COMMIT SLICE].include?(k) }, pend, "S2's change rows stay pending"
    second = worker("w2").claim(now(2))
    assert_equal :done, worker("w2").complete(second, now(3))[:status]
    assert_equal 0, Sv03.pending_count(@db)
    done = @db.select_rows("SELECT command_id, COUNT(*) FROM lab_change WHERE done_at IS NOT NULL GROUP BY command_id").size
    assert_equal 2, done, "both commands processed exactly once"
    assert_equal 2, @db.select_value("SELECT COUNT(DISTINCT command_id) FROM lab_change").to_i
  end

  # SV-T05-03 worker dies after claim; a second session takes over after the lease; the first one's late save is fenced.
  def test_t05_03_lease_expiry_takeover_and_fencing_across_sessions
    run_to(9)
    Sv03.build_baseline(@db, BASE)
    reserve("L1", so1, 40, gate(gate: false))
    n = Sv03.pending_keys(@db).size
    refute_equal 0, n
    c1 = session(:w1) { worker("w1").claim(now) }.result.last
    assert_equal n, c1.size
    c2a = session(:w2) { worker("w2").claim(now(30)) }.result.last
    assert_empty c2a, "lease still alive: nobody else may take the keys"
    c2 = session(:w2) { worker("w2").claim(now(61)) }.result.last
    assert_equal c1.map { |k, i, _| [k, i] }, c2.map { |k, i, _| [k, i] }
    assert(c2.all? { |_, _, att| att == 2 })
    late = session(:w1) { worker("w1").complete(c1, now(62)) }.result.last
    assert_equal :lost, late[:status]
    assert_equal 0, @db.select_value("SELECT COUNT(*) FROM lab_change WHERE done_at IS NOT NULL").to_i
    ok = session(:w2) { worker("w2").complete(c2, now(63)) }.result.last
    assert_equal :done, ok[:status]
    assert_equal [0, n, 0], [Sv03.pending_count(@db), @db.select_value("SELECT COUNT(*) FROM lab_change WHERE done_by='w2'").to_i, @db.select_value("SELECT COUNT(*) FROM lab_change WHERE done_by='w1'").to_i]
  end

  # SV-T05-04 two workers claim at the same time: no key twice, none lost.
  def test_t05_04_concurrent_claim_has_no_overlap_and_no_gap
    @db.execute("INSERT INTO lab_change(key_type, key_id, command_id, captured_at) SELECT 'SLICE', g, g, 'x' FROM generate_series(1, 300) g")
    start = Queue.new
    take = lambda do |id|
      session(id) do
        start.pop
        mine = []
        loop do
          got = worker(id.to_s).claim(now, limit: 40)
          break if got.empty?
          mine.concat(got.map { |k, i, _| [k, i] })
        end
        mine
      end
    end
    s1 = take.call(:w1)
    s2 = take.call(:w2)
    2.times { start << true }
    a = s1.result.last
    b = s2.result.last
    assert_equal [], a & b, "no key claimed by both workers"
    assert_equal 300, (a + b).uniq.size, "every pending key claimed by exactly one worker"
    assert_equal 300, @db.select_value("SELECT COUNT(*) FROM lab_claim").to_i
  end

  # SV-T05-05 failure while the result is being saved: nothing half-saved, claim survives, retry after expiry succeeds.
  def test_t05_05_failure_while_saving_results
    run_to(9)
    Sv03.build_baseline(@db, BASE)
    reserve("F1", so1, 40, gate(gate: false))
    @db.execute("UPDATE stock_commitment SET open_qty = open_qty + 1 WHERE commitment_id = (SELECT MIN(key_id) FROM lab_change WHERE key_type='COMMIT')")
    digest = Sv03.stock_digest(@db)
    pend = Sv03.pending_count(@db)
    claimed = worker("w1").claim(now)
    err = assert_raises(RuntimeError) { worker("w1").complete(claimed, now(1), before_commit: -> { raise "STORE_FAILURE" }) }
    assert_equal "STORE_FAILURE", err.message
    assert_equal [pend, 0, 0, claimed.size],
                 [Sv03.pending_count(@db), @db.select_value("SELECT COUNT(*) FROM lab_sv_diff").to_i, @db.select_value("SELECT COUNT(*) FROM lab_control").to_i, @db.select_value("SELECT COUNT(*) FROM lab_claim").to_i]
    retry_claim = worker("w2").claim(now(61))
    res = worker("w2").complete(retry_claim, now(62))
    assert_equal :done, res[:status]
    assert_equal [0, 1], [Sv03.pending_count(@db), @db.select_value("SELECT COUNT(*) FROM lab_sv_diff").to_i]
    assert_equal digest, Sv03.stock_digest(@db), "findings never change stock"
  end

  # SV-T04 on PostgreSQL: same request_key from two sessions -> one set of keys; rollback -> none.
  def test_t04_pg_resend_and_rollback
    run_to(9)
    g = gate
    s1 = session(:s1) { reserve("SAME", so1, 80, g) }
    g.wait_at_gate
    s2 = session(:s2) { reserve("SAME", so1, 80, CaptureGate.new(allow: OWNER, gate: false)) }
    wait_blocked(s2.pid, by: s1.pid)
    g.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal [:ok, :ok], [reason(r1), reason(r2)]
    assert_equal expected_keys("SAME"), keys_of("SAME")
    refute_empty keys_of("SAME")
    assert_equal keys_of("SAME").size, @db.select_value("SELECT COUNT(*) FROM lab_change").to_i, "two submissions, one set of change rows"
  end

  def test_t04_pg_rollback_leaves_no_change_rows
    run_to(9)
    before = @db.select_value("SELECT COUNT(*) FROM lab_change").to_i
    g2 = gate
    s3 = session(:s3) { reserve("RB1", so1, 10, g2) }
    g2.wait_at_gate
    g2.fail!
    assert_equal "INJECTED_ROLLBACK", reason(s3.result)
    assert_equal before, @db.select_value("SELECT COUNT(*) FROM lab_change").to_i, "rolled-back command left no change rows"
  end

  # SV-T06 (PostgreSQL addition): candidate (c) on stock_slice sees a direct SQL change outside every command.
  def test_t06_pg_xmin_on_stock_slice_sees_direct_changes_b_does_not
    holders = Sv03.horizon_holders(@db)
    flunk Sv03.horizon_message(holders) unless holders.empty? # pre-check (review R-02): a foreign open transaction pins the cluster-wide horizon
    run_to(9)
    Sv03.build_baseline(@db, BASE)
    h0 = Sv03.pg_horizon(@db)
    reserve("X1", so1, 30, gate(gate: false))
    @db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 1") # tamper outside the engine
    h1 = Sv03.pg_horizon(@db)
    by_xmin = Sv03.slice_keys_by_xmin(@db, h0, h1)
    assert_includes by_xmin, 1, "xmin on stock_slice notices the direct update"
    refute_includes Sv03.pending_keys(@db).map(&:last).zip(Sv03.pending_keys(@db).map(&:first)).select { |_, k| k == "SLICE" }.map(&:first), 1, "register (b) does not"
    assert_empty Sv03.check_keys(@db, BASE, "SLICE" => Sv03.pending_keys(@db).select { |k, _| k == "SLICE" }.map(&:last)), "so the changed-set check of listed keys passes"
    found = Sv03.check_keys(@db, BASE, "SLICE" => by_xmin)
    assert_equal [["SLICE", 1, "MISMATCH"]], found.map { |k, i, c| [k, i, c] }
  end
end
