# P07-C: two-session engine tests on PostgreSQL, part 2 (PG-05 baseline and plan A, PG-07, PG-10, PG-11, PG-12) and one
# observation on the multi-line receipt document (a lock wait inside a line becomes LineError DB_ERROR).
# Ordering and verdict rules as in pg04_concurrency_test.rb.
require "minitest"
require_relative "pg_concurrency_support"
require_relative "../test/full_lab"

class Pg05ConcurrencyTest < Minitest::Test
  include PgTestDatabase
  include PgConcurrency
  include BusinessEngine
  DAY = "2026-12-15"
  K1 = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze
  K2 = { warehouse_id: 1, owner_id: 1, product_id: 2 }.freeze
  COMMON = { warehouse_id: 1, owner_id: 1 }.freeze
  OWNER = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 }
  APPROVER = ->(_code, scope, input) { 7 if scope == K1 && input["approver_id"] == 7 }
  PERM = ->(_action, actor, scope) { actor == 7 && scope[:owner_id] == 1 }

  def setup
    super
    @db.execute("ALTER DATABASE #{@pg_db} SET lock_timeout = '#{TIMEOUT}s'")
    @db.execute("ALTER DATABASE #{@pg_db} SET deadlock_timeout = '200ms'")
    ActiveRecord::Base.connection_pool.disconnect!
    @db = ActiveRecord::Base.connection
  end

  def lab = @lab ||= FullLab.new
  def run_to(n) = (1..n).each { |i| lab.results[i] = lab.execute_step(i) }
  def so1 = lab.results[9]["line_ids"].first
  def open_gate(**opts) = GatePolicy.new(allow: OWNER, **opts)
  def no_gate = GatePolicy.new(allow: OWNER, gate: false)
  def engine_views = PgSupport::INVARIANT_VIEWS - ["v_auth_errors"]

  def doc(code, key, lines, policy = no_gate, **extra)
    Executor.call(code, COMMON.merge(request_key: key, lines: lines).merge(extra), authorize: policy)
  end

  # Product 2 (and optionally more product-1 stock) planned, arrived and inspected through the document path.
  # Returns [[arrival_line_id, inspection_id], ...] in the order of +products+.
  def inbound_ready(products, qty: 40, tag: "X")
    products.each do |p|
      next if Product.exists?(p)
      Product.create!(product_id: p)
      StockAvailCtrl.create!(**COMMON, product_id: p)
    end
    plan = doc("INBOUND_REGISTER", "P#{tag}", products.map { |p| { product_id: p, plan_base_qty: qty } }, doc_no: "P#{tag}")["line_ids"]
    arrivals = doc("ARRIVAL_REGISTER", "A#{tag}", plan.zip(products).map { |id, p| { inbound_line_id: id, actual_product_id: p, lot_id: nil, arrived_base_qty: qty } },
                   doc_no: "A#{tag}", dock_location_id: 1)["line_ids"]
    checks = doc("INSPECTION_REGISTER", "I#{tag}", arrivals.map { |a| { arrival_line_id: a, portion_no: 1, pass_qty: qty, fail_qty: 0 } })["line_ids"]
    arrivals.zip(checks)
  end

  def receipt(key, pairs, qty, policy)
    rows = pairs.map { |a, i| { arrival_line_id: a, inspection_id: i, confirmed_qty: qty } }
    Executor.call("RECEIPT_CONFIRM", { request_key: key, source_id: key, effective_date: DAY, lines: rows }, authorize: policy)
  end

  def reserve(key, line, qty, policy)
    Executor.call("STOCK_RESERVE", { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: line,
                                     reserve_qty: qty }, authorize: policy)
  end

  def dock(product) = StockSlice.where(location_id: 1, product_id: product).sum(:on_hand_qty)

  # PG-05 (CON-002) baseline FOR UPDATE: a command on another product waits on the business-day row (the C-2
  # phenomenon, not a failure). Both succeed. The FOR SHARE variant (plan A) is a separate test.
  def test_pg05_other_product_waits_on_business_day_baseline
    run_to(9)
    pair = inbound_ready([2])
    gate = open_gate
    s1 = session(:s1) { reserve("R1", so1, 80, gate) }
    gate.wait_at_gate
    s2 = session(:s2) { receipt("RC2", pair, 30, no_gate) }
    sql = wait_blocked(s2.pid, by: s1.pid)
    assert_match(/be_period/, sql)
    gate.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal [:ok, :ok], [reason(r1), reason(r2)]
    assert_equal BigDecimal("30"), dock(2)
    assert_clean_views(engine_views)
  end

  def with_share_lock
    ENV["PRJ001_PERIOD_LOCK"] = "share"
    yield
  ensure
    ENV.delete("PRJ001_PERIOD_LOCK")
  end

  # PG-05 plan A (ADR-DEV-018 Q6, test switch PRJ001_PERIOD_LOCK=share): with FOR SHARE on the business-day row the
  # other product's command commits while S1 still holds its locks at the gate. Correctness only, no throughput verdict.
  def test_pg05_other_product_commits_first_with_share_lock
    run_to(9)
    pair = inbound_ready([2])
    with_share_lock do
      gate = open_gate
      s1 = session(:s1) { reserve("R1", so1, 80, gate) }
      gate.wait_at_gate
      s2 = session(:s2) { receipt("RC2", pair, 30, no_gate) }
      assert_equal :ok, reason(s2.result), "S2 finished while S1 is still paused before COMMIT"
      assert s1.thread.alive?
      gate.release!
      assert_equal :ok, reason(s1.result)
    end
    assert_equal BigDecimal("30"), dock(2)
    assert_equal BigDecimal("80"), StockAvailCtrl.where(K1).sum(:unalloc_reserved_qty)
    assert_clean_views(engine_views)
  end

  # Q6 switch guard: an unknown mode is refused, never silently the baseline.
  def test_period_lock_switch_rejects_unknown_mode
    run_to(9)
    ENV["PRJ001_PERIOD_LOCK"] = "nowait"
    assert_equal "PERIOD_LOCK_MODE", reason(session { reserve("R1", so1, 10, no_gate) }.result)
    assert_nil CommandReceipt.find_by(request_key: "R1")
  ensure
    ENV.delete("PRJ001_PERIOD_LOCK")
  end

  # PG-07 (a): document path, same key and content: one be_doc_request, one order, the second answer replays.
  def test_pg07_document_same_key_replays
    gate = open_gate
    other = no_gate
    lines = [{ product_id: 1, plan_base_qty: 10 }]
    s1 = session(:s1) { doc("INBOUND_REGISTER", "D1", lines, gate, doc_no: "PO-7") }
    gate.wait_at_gate
    s2 = session(:s2) { doc("INBOUND_REGISTER", "D1", lines, other, doc_no: "PO-7") }
    assert_match(/be_doc_request/, wait_blocked(s2.pid, by: s1.pid))
    gate.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal [:ok, :ok], [reason(r1), reason(r2)]
    assert_equal r1.last, r2.last
    assert_equal [1, 1], [BeDocRequest.where(request_key: "D1").count, InboundOrder.where(doc_no: "PO-7").count]
    assert_equal [1, 0], [other.calls[:record_replay], other.calls[:record_success]]
    assert_clean_views(engine_views)
  end

  # PG-07 (b): same document number, different keys: S2 waits (business-day row), then fails with 23505 on uk_inbound_doc_no
  # (the Rails mapper answers 409 DOCUMENT_CONFLICT by this constraint name); no second order, no request row.
  def test_pg07_same_doc_no_other_key_conflict
    gate = open_gate
    lines = [{ product_id: 1, plan_base_qty: 10 }]
    s1 = session(:s1) { doc("INBOUND_REGISTER", "D1", lines, gate, doc_no: "PO-7") }
    gate.wait_at_gate
    s2 = session(:s2) { doc("INBOUND_REGISTER", "D2", lines, no_gate, doc_no: "PO-7") }
    assert_match(/be_period/, wait_blocked(s2.pid, by: s1.pid), "baseline: the business-day row serializes before the unique index")
    gate.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal :ok, reason(r1)
    err = error_of(r2)
    assert_kind_of ActiveRecord::RecordNotUnique, err
    assert_equal ["23505", "uk_inbound_doc_no"], [sqlstate(err), err.cause.result.error_field(PG::PG_DIAG_CONSTRAINT_NAME)]
    assert_equal [1, 0], [InboundOrder.where(doc_no: "PO-7").count, BeDocRequest.where(request_key: "D2").count]
  end

  # PG-07 (c): two inspections of the same arrival line, different keys. The arrival line row lock serializes them;
  # the second is refused after the first commits. Exactly one active inspection.
  def test_pg07_duplicate_active_inspection
    run_to(2)
    arrival = lab.results[2]["line_ids"].first
    line = [{ arrival_line_id: arrival, portion_no: 1, pass_qty: 90, fail_qty: 10 }]
    gate = open_gate
    s1 = session(:s1) { doc("INSPECTION_REGISTER", "I1", line, gate) }
    gate.wait_at_gate
    s2 = session(:s2) { doc("INSPECTION_REGISTER", "I2", line, no_gate) }
    @pg07c_wait = wait_blocked(s2.pid, by: s1.pid)
    gate.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal :ok, reason(r1)
    refute_equal :ok, reason(r2)
    assert_equal 1, Inspection.where(arrival_line_id: arrival, status: "ACTIVE").count
    assert_nil BeDocRequest.find_by(request_key: "I2")
    err = error_of(r2)
    puts "\nPG-07(c) second inspection waited on: #{@pg07c_wait[/(FROM|INTO) "?\w+"?/]}; refused with " \
         "#{err.is_a?(ActiveRecord::RecordNotUnique) ? "23505 #{err.cause.result.error_field(PG::PG_DIAG_CONSTRAINT_NAME)}" : reason(r2)}"
  end

  def evidence_setup
    run_to(12)
    task = lab.results[12]["line_ids"].first
    lab.step(13, task_line_id: task, pick_qty: 70)
    hold = Executor.call("PICK_SHORTAGE", { request_key: "S", source_id: "S", effective_date: DAY, outbound_line_id: so1,
      task_line_id: task, short_qty: 10 }, authorize: OWNER)["hold_id"]
    id = CountEvidenceStore.register(purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: "C1", hold_id: hold, counted_qty: 20, counted_by: 5)
    CountEvidenceStore.approve(id, approver_id: 7, permission: PERM)
    [hold, id]
  end

  def count(key, hold, id, policy)
    Executor.call("SHORTAGE_COUNT", { request_key: key, source_id: key, effective_date: DAY, hold_id: hold, evidence_id: id,
      counted_qty: 20 }, authorize: policy, approval: APPROVER, evidence: CountEvidenceStore.source)
  end

  # PG-10: one approved evidence, two commands with different keys. Consumed once; the other command changes nothing.
  def test_pg10_evidence_consumed_once
    hold, id = evidence_setup
    before = table_counts("stock_ledger", "work_event")
    gate = open_gate
    s1 = session(:s1) { count("C1", hold, id, gate) }
    gate.wait_at_gate
    s2 = session(:s2) { count("C2", hold, id, no_gate) }
    wait_blocked(s2.pid, by: s1.pid)
    gate.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal :ok, reason(r1)
    refute_equal :ok, reason(r2)
    row = @db.select_one("SELECT status, consumed_event_id FROM count_evidence WHERE evidence_id=#{id}")
    c1 = CommandReceipt.find_by!(request_key: "C1").command_id
    assert_equal "CONSUMED", row["status"]
    assert_includes WorkEvent.where(command_id: c1).pluck(:event_id), row["consumed_event_id"]
    assert_nil CommandReceipt.find_by(request_key: "C2")
    mine = WorkEvent.where(command_id: c1)
    assert_equal [before[0] + StockLedger.where(event_id: mine.select(:event_id)).count, before[1] + mine.count],
                 table_counts("stock_ledger", "work_event"), "only the winning command wrote events and ledger rows"
    assert_clean_views
    puts "\nPG-10 second consumer refused with #{reason(r2)}"
  end

  # PG-11 (a): two receipt documents naming products 1 and 2 in opposite line order. The engine locks K rows by
  # product id, so there is no deadlock; both commit.
  def test_pg11_engine_orders_locks_no_deadlock
    pairs = inbound_ready([1, 2])
    gate = open_gate
    s1 = session(:s1) { receipt("RA", pairs.reverse, 10, gate) }
    gate.wait_at_gate
    s2 = session(:s2) { receipt("RB", pairs, 10, no_gate) }
    wait_blocked(s2.pid, by: s1.pid)
    gate.release!
    r1, r2 = wait_finished(s1, s2)
    assert_equal [:ok, :ok], [reason(r1), reason(r2)]
    assert_equal [BigDecimal("20"), BigDecimal("20")], [dock(1), dock(2)]
    assert_clean_views(engine_views)
  end

  # PG-11 (b): a deadlock built on purpose. Test session X holds K(P2); the engine takes K(P1) and waits for K(P2);
  # X then asks for K(P1). PostgreSQL aborts exactly one side with 40P01. If the engine side is aborted it leaves no
  # row behind and the same request_key succeeds afterwards. Which side is aborted is not asserted.
  def test_pg11_deadlock_aborts_one_side_completely
    pairs = inbound_ready([1, 2])
    before = table_counts("command_receipt", "work_event", "stock_ledger", "receipt")
    x = holder
    x.exec("BEGIN")
    x.exec("SELECT * FROM stock_avail_ctrl WHERE warehouse_id=1 AND owner_id=1 AND product_id=2 FOR UPDATE")
    xp = holder_pid(x)
    s2 = session(:engine) { receipt("RD", pairs, 10, no_gate) }
    assert_match(/stock_avail_ctrl/, wait_blocked(s2.pid, by: xp))
    xt = Thread.new do
      Thread.current.report_on_exception = false
      x.exec("SELECT * FROM stock_avail_ctrl WHERE warehouse_id=1 AND owner_id=1 AND product_id=1 FOR UPDATE")
      x.exec("COMMIT")
      :ok
    rescue PG::Error => e
      x.exec("ROLLBACK")
      e.result&.error_field(PG::PG_DIAG_SQLSTATE)
    end
    xr = xt.value
    r2 = s2.result
    x.close
    states = [xr == :ok ? :ok : xr, reason(r2) == :ok ? :ok : sqlstate(error_of(r2))]
    assert_equal 1, states.count("40P01"), "exactly one side aborted by the deadlock detector: #{states.inspect}"
    assert_equal 1, states.count(:ok)
    if reason(r2) == :ok
      assert_equal BigDecimal("10"), dock(1)
    else
      assert_kind_of ActiveRecord::Deadlocked, error_of(r2)
      assert_equal before, table_counts("command_receipt", "work_event", "stock_ledger", "receipt"), "aborted engine side left rows"
      assert_equal :ok, reason([:ok, receipt("RD", pairs, 10, no_gate)]), "same request_key succeeds after the deadlock"
      assert_equal 1, CommandReceipt.where(request_key: "RD").count
    end
    assert_clean_views(engine_views)
    puts "\nPG-11(b) deadlock victim: #{xr == '40P01' ? 'test session X' : 'engine session'}"
  end

  CLOSE_SQL = "SELECT status FROM be_period WHERE business_day='#{DAY}' FOR UPDATE".freeze

  # PG-12 (a): a running command holds the business-day row; the close waits; after the command commits the close
  # completes and a new command is refused CLOSED.
  def test_pg12_close_waits_for_running_command
    run_to(9)
    gate = open_gate
    s1 = session(:s1) { reserve("R1", so1, 80, gate) }
    gate.wait_at_gate
    x = holder
    xp = holder_pid(x)
    closer = Thread.new do
      x.exec("BEGIN")
      x.exec(CLOSE_SQL)
      x.exec("UPDATE be_period SET status='CLOSED' WHERE business_day='#{DAY}'")
      x.exec("COMMIT")
      :closed
    end
    assert_match(/be_period/, wait_blocked(xp, by: s1.pid))
    gate.release!
    assert_equal :ok, reason(s1.result)
    assert_equal :closed, closer.value
    x.close
    assert_equal BigDecimal("80"), StockAvailCtrl.where(K1).sum(:unalloc_reserved_qty), "effects of the command started before the close remain"
    late = session(:s3) { reserve("R2", so1, 10, no_gate) }
    assert_equal "CLOSED", reason(late.result)
    assert_nil CommandReceipt.find_by(request_key: "R2")
  end

  # PG-12 (b): the close holds the row (updated, not committed); a command waits on it and, after the close commits,
  # is refused CLOSED. It does not reuse an OPEN read before the wait. Its receipt is rolled back.
  def test_pg12_command_waits_for_close_then_closed
    run_to(9)
    x = holder
    xp = holder_pid(x)
    x.exec("BEGIN")
    x.exec(CLOSE_SQL)
    x.exec("UPDATE be_period SET status='CLOSED' WHERE business_day='#{DAY}'")
    before = table_counts("command_receipt", "work_event", "stock_ledger")
    s1 = session(:s1) { reserve("R1", so1, 80, no_gate) }
    assert_match(/be_period/, wait_blocked(s1.pid, by: xp))
    x.exec("COMMIT")
    x.close
    assert_equal "CLOSED", reason(s1.result)
    assert_equal before, table_counts("command_receipt", "work_event", "stock_ledger")
  end

  # PG-12 with plan A (FOR SHARE): (a) the close still waits for a running command, and commands after it are CLOSED.
  # (c) observed: while the close waits, a new command on another product does NOT queue behind it: a FOR SHARE that
  # does not conflict with the current holders is granted at once, so new commands can keep overtaking a waiting close
  # (starvation risk under steady load, handed to P08). Its effect is committed before the close, so nothing is lost.
  def test_pg12_share_lock_close_waits_and_new_commands_overtake
    run_to(9)
    pair = inbound_ready([2])
    with_share_lock do
      gate = open_gate
      s1 = session(:s1) { reserve("R1", so1, 80, gate) }
      gate.wait_at_gate
      x = holder
      xp = holder_pid(x)
      closer = Thread.new do
        x.exec("BEGIN")
        x.exec(CLOSE_SQL)
        x.exec("UPDATE be_period SET status='CLOSED' WHERE business_day='#{DAY}'")
        x.exec("COMMIT")
        :closed
      end
      wait_blocked(xp, by: s1.pid)
      s3 = session(:s3) { receipt("RC3", pair, 10, no_gate) }
      assert_equal :ok, reason(s3.result), "observed: the new command passed the waiting close"
      assert closer.alive?, "the close is still waiting"
      gate.release!
      assert_equal :ok, reason(s1.result)
      assert_equal :closed, closer.value
      x.close
      late = session(:s4) { receipt("RC4", pair, 10, no_gate) }
      assert_equal "CLOSED", reason(late.result)
    end
    assert_equal BigDecimal("10"), dock(2)
    assert_clean_views(engine_views)
  end

  def test_pg12_share_lock_command_waits_for_close
    run_to(9)
    with_share_lock do
      x = holder
      xp = holder_pid(x)
      x.exec("BEGIN")
      x.exec(CLOSE_SQL)
      x.exec("UPDATE be_period SET status='CLOSED' WHERE business_day='#{DAY}'")
      s1 = session(:s1) { reserve("R1", so1, 80, no_gate) }
      assert_match(/be_period.*FOR SHARE/m, wait_blocked(s1.pid, by: xp))
      x.exec("COMMIT")
      x.close
      assert_equal "CLOSED", reason(s1.result)
    end
    assert_nil CommandReceipt.find_by(request_key: "R1")
  end

  # PG-14 on the multi-line receipt document: a lock wait inside a line (lock_resources runs within at_line) surfaces
  # as LineError "DB_ERROR", but the original 55P03 stays in the cause chain, which Wms::Busy reads (P07-A pg_rails
  # test "55P03 and 40P01 are BUSY"), so the Rails BUSY retry still applies. Nothing of the command remains.
  def test_receipt_document_line_lock_wait_keeps_sqlstate
    pairs = inbound_ready([1], qty: 40)
    receipt("RC0", pairs, 10, no_gate)
    dock_slice = StockSlice.find_by!(location_id: 1, product_id: 1, lot_id: nil)
    x = holder
    x.exec("BEGIN")
    x.exec("SELECT * FROM stock_slice WHERE slice_id=#{dock_slice.slice_id} FOR UPDATE")
    s = session(:s) do
      ActiveRecord::Base.connection.execute("SET lock_timeout='200ms'")
      receipt("RC1", pairs, 10, no_gate)
    ensure
      ActiveRecord::Base.connection.execute("RESET lock_timeout")
    end
    r = s.result
    x.exec("ROLLBACK")
    x.close
    err = error_of(r)
    assert_kind_of ReceiptDocument::LineError, err
    assert_equal ["DB_ERROR", 1], [err.message, err.line_no]
    assert_equal "55P03", sqlstate(err), "SQLSTATE kept as the cause of the line error"
    assert_nil CommandReceipt.find_by(request_key: "RC1")
  end
end
