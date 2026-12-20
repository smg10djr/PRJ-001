# SV-06 A (SV-T13) on PostgreSQL: direct history reconciliation on data produced by the real engine (EX-007 steps), the late-commit order,
# read-point candidates, and the single-run guarantee. Needs DATABASE_URL (superuser; creates and drops test databases like test_pg/).
# Run from app/prj001:
#   DATABASE_URL=postgres://postgres@localhost:5433/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv06/t13_pg_test.rb --seed 1234
# No sleep decides a verdict: ordering uses the engine's record_success! gate (test_pg/pg_concurrency_support.rb).
# Lab only: lab_sv06_* objects; the engine, DDL and existing tests are unchanged.
require "minitest/autorun"
require_relative "../../../prj001/test_pg/pg_concurrency_support"
require_relative "../../../prj001/test/full_lab"
require_relative "recon06"

class Sv06T13Test < Minitest::Test
  include PgTestDatabase
  include PgConcurrency
  include BusinessEngine
  DAY = "2026-12-15"
  OWNER = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 }
  COMMON = { warehouse_id: 1, owner_id: 1 }.freeze

  def setup
    super
    @db.execute("ALTER DATABASE #{@pg_db} SET lock_timeout = '#{TIMEOUT}s'")
    @db.execute("ALTER DATABASE #{@pg_db} SET deadlock_timeout = '200ms'")
    ActiveRecord::Base.connection_pool.disconnect!
    @db = ActiveRecord::Base.connection
    Sv06.install(@db)
    @old_lock = ENV["PRJ001_PERIOD_LOCK"]
    ENV["PRJ001_PERIOD_LOCK"] = "share" # P07-C switch, same as SV-03/SV-05 two-session tests
  end

  def teardown
    ENV["PRJ001_PERIOD_LOCK"] = @old_lock
    super
  end

  def lab = @lab ||= FullLab.new
  def step(i) = (lab.results[i] = lab.execute_step(i))
  def run_to(n) = (1..n).each { |i| step(i) }
  def so1 = lab.results[9]["line_ids"].first
  def gate = PgConcurrency::GatePolicy.new(allow: OWNER)
  def plain = PgConcurrency::GatePolicy.new(allow: OWNER, gate: false)
  def recon(base = nil, **o) = Sv06.reconcile(@db, base, **o)
  def tampered
    @db.transaction(requires_new: true) { yield; raise ActiveRecord::Rollback }
  end

  def doc(code, key, lines, **extra)
    Executor.call(code, COMMON.merge(request_key: key, lines: lines).merge(extra), authorize: plain)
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

  def reserve(key, qty, policy)
    Executor.call("STOCK_RESERVE", { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: so1, reserve_qty: qty }, authorize: policy)
  end

  # ---------- SV-T13-01: HIS-01 on engine-made data ----------
  # After every EX-007 step (1..20) the direct reconciliation finds nothing, and the REPEATABLE READ per-kind variant gives the same answer.
  # Real engine, real work_event/stock_ledger/stock_hold; no Python excerpt, no assumed opening (history from the first event).
  def test_t13_01_every_ex007_step_reconciles_to_zero
    (1..20).each do |i|
      step(i)
      assert_equal [], recon, "step #{i}: single statement (keys with events)"
      assert_equal [], recon(nil, scope: :full), "step #{i}: independent full scope"
      assert_equal [], Sv06.reconcile_rr(@db, nil), "step #{i}: REPEATABLE READ per kind"
    end
    kinds = @db.select_values(<<~SQL).sort
      SELECT DISTINCT kind FROM (#{Sv06.delta_sql("DATE '#{Sv06::NEVER}'")}) x
    SQL
    assert_equal %w[A C H S U], kinds, "the history of EX-007 exercises all five kinds (slice, commitment, allocation, unallocated control, hold)"
  end

  # ---------- SV-T13-02: HIS-02 every kind detects a direct change; net-zero slices and slice-less reservations are not skipped ----------
  def test_t13_02_each_kind_detects_a_direct_change
    run_to(20)
    before = Sv06.digest(@db)
    assert_equal [], recon
    # a slice whose net history is zero (S3 ended at 0 after the shipment) is still checked
    net_zero = @db.select_rows("SELECT slice_id FROM stock_slice WHERE on_hand_qty = 0").flatten.map(&:to_i)
    refute_empty net_zero, "EX-007 leaves slices at zero"
    net_zero.each do |s|
      tampered do
        @db.execute("UPDATE stock_slice SET on_hand_qty = 1 WHERE slice_id = #{s}")
        assert_includes recon.map { |r| r.first(2) }, ["S", s]
      end
    end
    s2 = @db.select_value("SELECT slice_id FROM stock_slice WHERE on_hand_qty > 0 ORDER BY slice_id LIMIT 1").to_i
    cmt = @db.select_value("SELECT commitment_id FROM stock_commitment ORDER BY commitment_id LIMIT 1").to_i
    cases = {
      "S on_hand_qty" => ["UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = #{s2}", ["S", s2]],
      "A allocated_qty" => ["UPDATE stock_slice SET allocated_qty = allocated_qty + 1 WHERE slice_id = #{s2}", ["A", s2]],
      "C open_qty" => ["UPDATE stock_commitment SET open_qty = open_qty + 1 WHERE commitment_id = #{cmt}", ["C", cmt]],
      "U unalloc_reserved_qty" => ["UPDATE stock_avail_ctrl SET unalloc_reserved_qty = unalloc_reserved_qty + 1 WHERE product_id = 1", ["U", 1]],
      "H re-opened hold" => ["UPDATE stock_hold SET released_at = NULL", ["H", 2]]
    }
    cases.each do |name, (sql, key)|
      tampered do
        @db.execute(sql)
        found = recon
        assert_includes found.map { |r| r.first(2) }, key, "#{name}: detected"
        assert_equal ["MISMATCH"], found.select { |r| r.first(2) == key }.map(&:last).uniq, name
      end
    end
    assert_equal [], recon, "every tamper above was rolled back"
    assert_equal before, Sv06.digest(@db), "reconciliation reads only: the six stock tables are unchanged"
  end

  # ---------- SV-T13-03: missing current row and unexplained current value are told apart from quantity 0 ----------
  def test_t13_03_missing_row_and_no_history_are_not_zero
    run_to(20)
    cmt = @db.select_value("SELECT commitment_id FROM stock_commitment ORDER BY commitment_id LIMIT 1").to_i
    tampered do
      @db.execute("SET LOCAL session_replication_role = replica") # lab database only: lets the test drop a row that is referenced (the real FK forbids it)
      @db.execute("DELETE FROM stock_commitment WHERE commitment_id = #{cmt}")
      found = recon
      assert_includes found.map { |r| [r[0], r[1], r[6]] }, ["C", cmt, "ACTUAL_MISSING"], "history expects the commitment, the current row is gone"
    end
    # Known limit, pinned: the hold delta is mapped to a slice through STOCK_HOLD. If that row vanished (the FK work_event.hold_id forbids it),
    # the expected side loses the key together with the actual side and H reports nothing. Guarded by the FK, not by this check.
    tampered do
      @db.execute("SET LOCAL session_replication_role = replica")
      @db.execute("DELETE FROM stock_hold")
      assert_empty recon.select { |r| r[0] == "H" }, "documented limit: H cannot see a deleted STOCK_HOLD row"
    end
    tampered do
      @db.execute("INSERT INTO product(product_id) VALUES (9) ON CONFLICT DO NOTHING")
      @db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id,unalloc_reserved_qty) VALUES (1,1,9,5)")
      found = recon(nil, scope: :full).select { |r| r[0] == "U" && r[3] == 9 }
      assert_equal ["NO_HISTORY"], found.map(&:last), "a current quantity no event explains"
      assert_nil found.first[4], "expected is unknown (nil), not 0"
    end
    tampered do
      @db.execute("INSERT INTO product(product_id) VALUES (9) ON CONFLICT DO NOTHING")
      @db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id,unalloc_reserved_qty) VALUES (1,1,9,0)")
      assert_equal [], recon(nil, scope: :full), "a new key at 0 without history is not an error"
    end
  end

  # ---------- SV-T13-04: holds have no ledger row; INNER JOIN with the ledger loses them ----------
  def test_t13_04_hold_is_read_from_events_not_from_ledger_join
    run_to(16) # hold registered, not released
    inner = @db.select_rows(Sv06.hold_by_inner_join_sql(nil))
    assert_equal [], inner, "an INNER JOIN of events to ledger legs sees no hold event at all (zero ledger rows)"
    assert_equal [], recon, "the real reconciliation includes the hold and matches"
    tampered do
      @db.execute("UPDATE stock_hold SET hold_qty = hold_qty + 1")
      assert_equal [["H", 2]], recon.map { |r| r.first(2) }, "the hold quantity is checked against the hold event delta"
    end
    step(17) # picking with the hold open still reconciles
    run_to(20)
    assert_equal [], recon, "after RELEASE_HOLD the expected hold is 0 and stays checked (key kept, not dropped)"
    tampered do
      @db.execute("UPDATE stock_hold SET released_at = NULL")
      assert_equal [["H", 2]], recon.map { |r| r.first(2) }
    end
  end

  # ---------- SV-T13-05: late commit: reverse commit order (SV-T05-01 method) ----------
  # A takes the lower event id and commits last. The base-day reconcile sees A's rows as soon as they commit; the id watermark never does.
  def test_t13_05_reverse_commit_is_seen_by_the_base_day_read_not_by_the_event_id_watermark
    run_to(9)
    pair = inbound_ready([2])
    a = gate
    sa = session(:a) { reserve("RA", 80, a) }
    a.wait_at_gate
    sb = session(:b) { receipt("RB", pair, 30, plain) }
    assert_equal :ok, reason(wait_finished(sb).first), "B commits while A is still open (PRJ001_PERIOD_LOCK=share, other product)"
    watermark = @db.select_value("SELECT MAX(event_id) FROM work_event").to_i
    assert_equal [], recon, "A open: its event, ledger and balance are all uncommitted together, nothing half-visible"
    refute_includes @db.select_values("SELECT request_key FROM command_receipt"), "RA"
    a.release!
    assert_equal :ok, reason(wait_finished(sa).first)
    ids = @db.select_rows("SELECT c.request_key, MIN(e.event_id) FROM work_event e JOIN command_receipt c ON c.command_id = e.command_id WHERE c.request_key IN ('RA','RB') GROUP BY 1").to_h
    assert_operator ids["RA"].to_i, :<, ids["RB"].to_i, "A took the lower event id and committed last"
    assert_operator ids["RA"].to_i, :<=, watermark, "A's id is not above the watermark taken after B"
    after = Sv06.reconcile_after_id(@db, watermark)
    refute_includes after, ["S", 1], "id watermark candidate: A's slice change is skipped (HIS-03)"
    assert_equal [], recon, "base-day read: both commands are in the same read, balances match"
    tampered do # and a direct change on A's slice is found, which the watermark cannot even look at
      @db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 1")
      assert_includes recon.map { |r| r.first(2) }, ["S", 1]
      refute_includes Sv06.reconcile_after_id(@db, watermark), ["S", 1]
    end
  end

  # ---------- SV-T13-06: "same read point" candidates ----------
  # False mismatch appears only when the two sides of one comparison come from different snapshots. A commit lands between them.
  def test_t13_06_read_point_candidates
    run_to(9)
    pair = inbound_ready([2])
    split = lambda do |hook|
      # expected side read first, current side read after the hook: two statements under READ COMMITTED
      exp = @db.select_rows("SELECT slice_id, SUM(on_hand_delta) FROM stock_ledger WHERE slice_id IS NOT NULL GROUP BY slice_id").to_h { |s, q| [s.to_i, BigDecimal(q.to_s)] }
      hook.call
      act = @db.select_rows("SELECT slice_id, on_hand_qty FROM stock_slice").to_h { |s, q| [s.to_i, BigDecimal(q.to_s)] }
      (exp.keys | act.keys).select { |k| exp[k].to_d != act[k].to_d }
    end
    other = -> { Executor.call("RECEIPT_CONFIRM", { request_key: "RB", source_id: "RB", effective_date: DAY, lines: pair.map { |a, i| { arrival_line_id: a, inspection_id: i, confirmed_qty: 30 } } }, authorize: plain) }
    false_alarm = split.call(other)
    refute_empty false_alarm, "two READ COMMITTED statements with a commit between them report a mismatch that does not exist"
    assert_equal [], recon, "one statement: same snapshot, no false mismatch although the commit happened"
    # one statement while a session commits in the middle of the same transaction: REPEATABLE READ per kind
    rr = nil
    @db.transaction(isolation: :repeatable_read) do
      first = Sv06.reconcile(@db, nil, kinds: ["S"])
      other2 = session(:c) { doc("INBOUND_REGISTER", "PY", [{ product_id: 1, plan_base_qty: 1 }], doc_no: "PY") }
      wait_finished(other2)
      rr = first + Sv06.reconcile(@db, nil, kinds: %w[C A U H])
    end
    assert_equal [], rr, "REPEATABLE READ keeps one read point across kinds even when another session commits in between"
    puts "SV06-T13-06 read point: split READ COMMITTED false mismatches=#{false_alarm.size}; one statement=0; REPEATABLE READ per kind=0"
  end

  # ---------- SV-T13-07: single run guarantee and overlap safety (lab level) ----------
  LOCK_KEY = 60_001
  def test_t13_07_advisory_lock_gives_one_runner_and_overlap_leaves_one_open_row
    run_to(20)
    @db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 2") # one persistent discrepancy
    held = Queue.new
    release = Queue.new
    first = session(:r1) do
      c = ActiveRecord::Base.connection
      got1 = c.select_value("SELECT pg_try_advisory_lock(#{LOCK_KEY})")
      held << got1
      release.pop
      got1
    end
    assert_equal true, Timeout.timeout(TIMEOUT) { held.pop }, "the first runner holds the lock"
    second = session(:r2) { ActiveRecord::Base.connection.select_value("SELECT pg_try_advisory_lock(#{LOCK_KEY})") }
    assert_equal false, wait_finished(second).first.last, "a second runner is refused (not queued, not duplicated)"
    release << true
    wait_finished(first)
    # first session ended (connection returned, not closed): drop the held lock the way a crashed runner would
    pid = first.pid
    @db.execute("SELECT pg_terminate_backend(#{pid})")
    third = session(:r3) { ActiveRecord::Base.connection.select_value("SELECT pg_try_advisory_lock(#{LOCK_KEY})") }
    assert_equal true, wait_finished(third).first.last, "after the holder's session is gone the lock is free again (no stale lock to clean)"
    # overlap WITHOUT the lock: two runs record the same discrepancy
    rows = recon
    refute_empty rows
    runs = %w[x1 x2 x3].map { |id| session(id) { Sv06.record_diffs(ActiveRecord::Base.connection, rows, nil, id) } }
    wait_finished(*runs)
    assert_equal rows.size, @db.select_value("SELECT COUNT(*) FROM lab_sv06_diff WHERE status = 'OPEN'").to_i,
                 "three overlapping runs leave exactly one OPEN row per target and rule"
    assert_equal 3, @db.select_value("SELECT MAX(seen_count) FROM lab_sv06_diff").to_i, "later runs only refresh last_seen_at"
    # the engine's own six tables are not touched by the register
    assert_equal 1, @db.select_value("SELECT on_hand_qty - (SELECT SUM(on_hand_delta) FROM stock_ledger WHERE slice_id = 2) FROM stock_slice WHERE slice_id = 2").to_i,
                 "the discrepancy is reported, not corrected"
  end
end
