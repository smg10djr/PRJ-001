# SV-06 B (SV-T14) on PostgreSQL: common close lab model (lab_sv06_close, lab_sv06_close_head, lab_sv06_diff): close races with the P07 business-day
# lock, atomicity and restart, retroactive correction, discrepancy gating, direct-reconciliation detection. Needs DATABASE_URL (superuser).
# Run from app/prj001:
#   DATABASE_URL=postgres://postgres@localhost:5433/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv06/t14_pg_test.rb --seed 1234
# No sleep decides a verdict (gates and pg_blocking_pids). The engine, DDL and existing tests are unchanged; no quantity is ever corrected.
require "minitest/autorun"
require_relative "../../../prj001/test_pg/pg_concurrency_support"
require_relative "../../../prj001/test/full_lab"
require_relative "close06"

class Sv06T14Test < Minitest::Test
  include PgTestDatabase
  include PgConcurrency
  include BusinessEngine
  D1 = "2026-12-15"
  D2 = "2026-12-16"
  OWNER = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 }
  COMMON = { warehouse_id: 1, owner_id: 1 }.freeze
  Close = Sv06::Close

  def setup
    super
    @db.execute("ALTER DATABASE #{@pg_db} SET lock_timeout = '#{TIMEOUT}s'")
    @db.execute("ALTER DATABASE #{@pg_db} SET deadlock_timeout = '200ms'")
    ActiveRecord::Base.connection_pool.disconnect!
    @db = ActiveRecord::Base.connection
    Sv06.install(@db)
    @old_lock = ENV["PRJ001_PERIOD_LOCK"]
    ENV["PRJ001_PERIOD_LOCK"] = "share"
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
  def digest = Sv06.digest(@db)
  def period(day) = @db.select_value("SELECT status FROM be_period WHERE business_day = DATE '#{day}'")
  def close_rows(day) = @db.select_value("SELECT COUNT(*) FROM lab_sv06_close WHERE close_day = DATE '#{day}'").to_i
  def refused(&blk) = assert_raises(Close::Refused, &blk).reason

  def doc(code, key, lines, **extra)
    Executor.call(code, COMMON.merge(request_key: key, lines: lines).merge(extra), authorize: plain)
  end

  # Product 2 documents on day D1 (before a second business day exists), later received on day D2 or D1.
  def inbound_ready(products = [2], qty: 40)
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

  def receipt(key, pairs, qty, day, policy, business_day: nil)
    rows = pairs.map { |a, i| { arrival_line_id: a, inspection_id: i, confirmed_qty: qty } }
    Executor.call("RECEIPT_CONFIRM", { request_key: key, source_id: key, effective_date: day, lines: rows }, authorize: policy, business_day: business_day)
  end

  def reserve(key, qty, policy)
    Executor.call("STOCK_RESERVE", { request_key: key, source_id: key, effective_date: D1, outbound_line_id: so1, reserve_qty: qty }, authorize: policy)
  end

  def open_next_day = @db.execute("INSERT INTO be_period(business_day,status) VALUES (DATE '#{D2}','OPEN')")

  # ---------- SV-T14-01: normal close, header and detail together, nothing in the six stock tables moves ----------
  def test_t14_01_first_close_stores_every_known_key_and_changes_no_stock_table
    run_to(20)
    before = digest
    assert_equal "OPEN", period(D1)
    status, stored = Close.close!(@db, D1)
    assert_equal :closed, status
    assert_equal before, digest, "the close reads stock tables and writes only lab_ and be_period"
    assert_equal "CLOSED", period(D1)
    assert Close.head_ok?(@db, D1), "header row count and fingerprint match the detail rows"
    keys = @db.select_value("SELECT COUNT(*) FROM (#{Sv06.delta_sql("DATE '#{Sv06::NEVER}'")}) x").to_i
    distinct = @db.select_value("SELECT COUNT(*) FROM (SELECT DISTINCT kind,k1,k2,k3 FROM (#{Sv06.delta_sql("DATE '#{Sv06::NEVER}'")}) x) y").to_i
    assert_equal distinct, stored, "first close stores every known key once (#{keys} history rows, #{distinct} keys)"
    zero = @db.select_value("SELECT COUNT(*) FROM lab_sv06_close WHERE qty = 0").to_i
    assert_operator zero, :>, 0, "keys that ended at 0 (e.g. shipped slice, released hold) are stored as rows, not dropped"
    assert_equal [], recon(D1), "base day D1: nothing after it, nothing to compare"
    assert_equal [], recon(D1, scope: :full), "independent full verification from the stored opening agrees with the current tables"
    assert_equal [:already, 0], Close.close!(@db, D1), "closing a verified closed day again is a no-op"
  end

  # ---------- SV-T14-02: close vs running command (P07-C style, no sleeps) ----------
  def test_t14_02_close_waits_for_running_command_then_includes_it
    run_to(9)
    a = gate
    sa = session(:a) { reserve("RA", 80, a) }
    a.wait_at_gate
    before_rows = close_rows(D1)
    closer = session(:close) { Close.close!(ActiveRecord::Base.connection, D1) }
    waiting = wait_blocked(closer.pid, by: sa.pid)
    assert_match(/be_period/, waiting, "the close waits on the business-day row held by the running command")
    assert_equal before_rows, close_rows(D1)
    assert_equal "OPEN", period(D1)
    a.release!
    assert_equal :ok, reason(wait_finished(sa).first)
    res = wait_finished(closer).first
    assert_equal :ok, reason(res)
    assert_equal :closed, res.last.first
    u = @db.select_value("SELECT qty FROM lab_sv06_close WHERE close_day = DATE '#{D1}' AND kind = 'U' AND k3 = 1").to_d
    assert_equal BigDecimal("80"), u, "the command that started before the close is inside the closed day"
    assert_equal "CLOSED", period(D1)
  end

  # ---------- SV-T14-03: new D-day command while the close holds the row ----------
  def test_t14_03_command_arriving_during_close_waits_and_is_refused_closed
    run_to(9)
    reached = Queue.new
    go = Queue.new
    closer = session(:close) do
      Close.close!(ActiveRecord::Base.connection, D1, hooks: { after_verify: -> { reached << true; go.pop } })
    end
    Timeout.timeout(TIMEOUT) { reached.pop }
    late = session(:late) { reserve("RLATE", 10, plain) }
    wait_blocked(late.pid, by: closer.pid)
    go << true
    assert_equal :ok, reason(wait_finished(closer).first)
    assert_equal "CLOSED", reason(wait_finished(late).first), "the waiting command re-reads the status after the close: CLOSED"
    assert_nil CommandReceipt.find_by(request_key: "RLATE")
    assert_equal [], recon(D1)
  end

  # ---------- SV-T14-04: activity already on the next day: the close stops ----------
  def test_t14_04_close_stops_when_next_day_activity_exists
    run_to(9)
    pair = inbound_ready
    open_next_day
    assert_equal :ok, reason([:ok, receipt("N1", pair, 30, D2, plain, business_day: D2)])
    before = digest
    reason = refused { Close.close!(@db, D1) }
    assert_equal "NEWER_ACTIVITY", reason
    assert_equal before, digest
    assert_equal 0, close_rows(D1)
    assert_nil Close.head(@db, D1)
    assert_equal "OPEN", period(D1), "status stays OPEN; the current balances are not copied as day D1"
  end

  # ---------- SV-T14-05: next-day command commits between the close's verification and its commit ----------
  # The verification is one statement (one snapshot). A D2 command that commits after it cannot enter the D1 rows; the next day's
  # opening is D1's verified rows and the D2 effects are only deltas, never mixed into the opening.
  def test_t14_05_next_day_command_during_close_does_not_mix_the_opening
    run_to(9)
    pair = inbound_ready
    open_next_day
    reached = Queue.new
    go = Queue.new
    closer = session(:close) do
      Close.close!(ActiveRecord::Base.connection, D1, hooks: { after_verify: -> { reached << true; go.pop } })
    end
    Timeout.timeout(TIMEOUT) { reached.pop }
    other = session(:next) { receipt("N2", pair, 30, D2, plain, business_day: D2) }
    assert_equal :ok, reason(wait_finished(other).first), "a D2 command does not wait for the close of D1 (different business-day row)"
    go << true
    res = wait_finished(closer).first
    assert_equal :ok, reason(res)
    new_slice = @db.select_value("SELECT slice_id FROM stock_slice WHERE product_id = 2").to_i
    assert_operator new_slice, :>, 0
    refute_equal 0, @db.select_value("SELECT on_hand_qty FROM stock_slice WHERE slice_id = #{new_slice}").to_i
    in_close = @db.select_value("SELECT COUNT(*) FROM lab_sv06_close WHERE close_day = DATE '#{D1}' AND kind = 'S' AND k1 = #{new_slice}").to_i
    assert_equal 0, in_close, "the D2 receipt is not in the D1 closing rows"
    assert_equal [], recon(D1), "base D1 + D2 deltas = current (opening and next-day effects stay separate)"
    assert_equal [], recon(D1, scope: :full)
    # D2 closes next: only changed or new keys are stored
    d1_rows = close_rows(D1)
    status, stored = Close.close!(@db, D2)
    assert_equal :closed, status
    assert_operator stored, :>, 0
    assert_operator stored, :<, d1_rows + stored, "sparse: D2 stores the changed keys, not a full copy"
    assert_equal Close.fingerprint(@db, D2), Close.head(@db, D2)["fingerprint"]
  end

  # ---------- SV-T14-06: atomicity and restart (CC-04, CC-06) ----------
  def test_t14_06_crash_while_saving_leaves_nothing_and_restart_matches
    run_to(20)
    before = digest
    err = assert_raises(RuntimeError) { Close.close!(@db, D1, crash_after_rows: 3) }
    assert_equal "CRASH_AFTER_ROWS", err.message
    assert_equal 0, close_rows(D1), "detail rows rolled back together with the header"
    assert_nil Close.head(@db, D1)
    assert_equal "OPEN", period(D1)
    assert_equal before, digest
    status, stored = Close.close!(@db, D1)
    assert_equal :closed, status
    assert_equal stored, close_rows(D1)
    assert Close.head_ok?(@db, D1)
    assert_equal [], recon(D1, scope: :full)
  end

  # ---------- SV-T14-07: lost or rewritten detail rows make the next close refuse ----------
  def test_t14_07_lost_or_rewritten_detail_is_detected_by_the_next_close
    run_to(9)
    pair = inbound_ready
    Close.close!(@db, D1) # D1 has no newer activity: D2 does not exist yet
    open_next_day
    assert_equal :ok, reason([:ok, receipt("N3", pair, 30, D2, plain, business_day: D2)])
    row = @db.select_one("SELECT kind,k1,k2,k3 FROM lab_sv06_close WHERE close_day = DATE '#{D1}' AND kind = 'S' ORDER BY k1 LIMIT 1")
    where = "close_day = DATE '#{D1}' AND kind = '#{row['kind']}' AND k1 = #{row['k1']} AND k2 = #{row['k2']} AND k3 = #{row['k3']}"
    [["lost", "DELETE FROM lab_sv06_close WHERE #{where}"], ["rewritten", "UPDATE lab_sv06_close SET qty = qty + 1 WHERE #{where}"]].each do |name, sql|
      @db.transaction(requires_new: true) do
        @db.execute(sql)
        refute Close.head_ok?(@db, D1), "#{name}: the fingerprint no longer matches"
        assert_equal "PREV_UNVERIFIED", refused { Close.close!(@db, D2) }, "#{name}: D2 is not closed on an unverified opening"
        assert_equal 0, close_rows(D2)
        raise ActiveRecord::Rollback
      end
    end
    assert Close.head_ok?(@db, D1)
    assert_equal :closed, Close.close!(@db, D2).first
  end

  # ---------- SV-T14-08: retroactive correction ----------
  def test_t14_08_retroactive_event_invalidates_the_baseline_or_the_close_is_refused
    run_to(20)
    Close.close!(@db, D1)
    assert_nil Close.retroactive_from(@db), "normal events are posted before the verification of their day"
    assert_equal D1, Close.safe_base(@db)
    # data-correction path (POL-09 model): an event dated before the verified day is posted afterwards
    @db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
                "SELECT -7001, MIN(command_id), 'retro', 'lab', 'LAB', DATE '2026-12-14', clock_timestamp() FROM command_receipt")
    @db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (-7001,1,2,1)")
    @db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 2")
    assert_equal "2026-12-14", Close.retroactive_from(@db)
    assert_nil Close.safe_base(@db), "no verified day precedes the correction: the safe boundary is the beginning"
    stale = recon(D1, scope: :full)
    assert_includes stale.map { |r| r.first(2) }, ["S", 2], "reading from the stale opening gives a false mismatch for the corrected key"
    assert_equal [], recon(nil), "from the safe boundary the corrected history reconciles"
    open_next_day
    assert_equal "RETROACTIVE_PENDING", refused { Close.close!(@db, D2) }, "a later day is not closed on top of an affected baseline"
    Close.invalidate_from!(@db, "2026-12-14")
    assert_equal 0, close_rows(D1)
    assert_nil Close.head(@db, D1)
    assert_equal "OPEN", period(D1)
    assert_nil Close.retroactive_from(@db)
    assert_equal :closed, Close.close!(@db, D1).first, "recomputed from the safe boundary, correction included"
    assert_equal [], recon(D1, scope: :full)
  end

  # ---------- SV-T14-09: unresolved discrepancy blocks the next close; resolve only with approval and a passing re-check ----------
  def test_t14_09_open_discrepancy_blocks_closing_and_never_changes_stock
    run_to(20)
    @db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 2") # direct change
    before = digest
    assert_equal "VERIFY_FAILED", refused { Close.close!(@db, D1) }
    assert_equal 0, close_rows(D1)
    assert_equal "OPEN", period(D1)
    assert_equal before, digest, "the failed close changed no stock table"
    assert_equal 1, Sv06.open_diffs(@db), "evidence survives the rollback of the close"
    assert_equal "OPEN_DISCREPANCY", refused { Close.close!(@db, D1) }, "closing stays blocked while a discrepancy is OPEN"
    assert_raises(ArgumentError) { Sv06.resolve_diffs!(@db, correction_event_id: nil) }
    assert_equal 0, Sv06.resolve_diffs!(@db, correction_event_id: 1), "re-check still fails: not resolved even with an event id"
    @db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty - 1 WHERE slice_id = 2") # stands for the approved correction taking effect
    assert_equal 1, Sv06.resolve_diffs!(@db, correction_event_id: 1)
    assert_equal :closed, Close.close!(@db, D1).first
  end

  # ---------- SV-T14-10: two open business days at once, hold and release across them ----------
  def test_t14_10_two_open_days_reconcile_and_close_in_order
    run_to(9)
    pair = inbound_ready([2])
    open_next_day
    assert_equal :ok, reason([:ok, receipt("M1", pair, 10, D1, plain, business_day: D1)]), "D1 is still open and takes a command"
    assert_equal :ok, reason([:ok, receipt("M2", pair, 10, D2, plain, business_day: D2)]), "D2 is open at the same time"
    assert_equal [], recon, "from the first event, both open days reconcile with the current tables"
    assert_equal [], recon(nil, scope: :full)
    assert_equal "NEWER_ACTIVITY", refused { Close.close!(@db, D1) }, "D1 cannot be closed over D2's existing activity"
    assert_equal "EARLIER_DAY_OPEN", refused { Close.close!(@db, D2) }, "D2 is not closed while D1 is open"
    @db.execute("UPDATE be_period SET status = 'CLOSED' WHERE business_day = DATE '#{D1}'") # stand-in: D1 closed by another path, no verified head
    assert_equal :closed, Close.close!(@db, D2).first, "with D1 closed the open-day order is satisfied (D2 computes from the beginning)"
    assert_equal [], recon(D2, scope: :full)
  end
end
