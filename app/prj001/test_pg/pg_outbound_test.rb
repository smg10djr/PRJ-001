# P07-A: more engine paths on PostgreSQL so that PG-03 ① reaches the lock calls of the multi-line receipt document and
# the outbound change actions, plus one rollback case (a fault after the ledger insert leaves no trace, E2/G2).
# Inputs are those of the SQLite tests receipt_document_test.rb and outbound_policy_test.rb.
require "minitest"
require_relative "pg_support"
require_relative "../test/full_lab"

class PgOutboundTest < Minitest::Test
  include PgTestDatabase
  include BusinessEngine
  DAY = "2026-12-15"
  K = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze
  ALLOW = ->(_, s) { s == K }
  COMMON = { warehouse_id: 1, owner_id: 1 }.freeze

  def lab = @lab ||= FullLab.new
  def run_to(n) = (1..n).each { |i| lab.results[i] = lab.execute_step(i) }
  def order_id = lab.results[9]["line_ids"].first
  def free = BigDecimal(VAvailability.find_by(K).raw_available.to_s)

  def command(code, key, **params)
    Executor.call(code, { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: order_id }.merge(params), authorize: ALLOW)
  end

  def snapshot
    @db.tables.sort.to_h { |t| [t, @db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY 1")] }
  end

  def issue(code, key, items, **extra)
    Executor.call(code, COMMON.merge(request_key: key, lines: items).merge(extra),
                  authorize: ->(_, s) { s[:owner_id] == 1 && s[:warehouse_id] == 1 }).fetch("line_ids")
  end

  def test_receipt_document_two_products
    Product.create!(product_id: 2)
    StockAvailCtrl.create!(**COMMON, product_id: 2)
    plan = issue("INBOUND_REGISTER", "P", [{ product_id: 2, plan_base_qty: 40 }, { product_id: 1, plan_base_qty: 40 }], doc_no: "P")
    arrivals = issue("ARRIVAL_REGISTER", "A", plan.zip([2, 1]).map { |id, p| { inbound_line_id: id, actual_product_id: p, lot_id: nil, arrived_base_qty: 40 } },
                     doc_no: "A", dock_location_id: 1)
    checks = issue("INSPECTION_REGISTER", "I", arrivals.map { |a| { arrival_line_id: a, portion_no: 1, pass_qty: 40, fail_qty: 0 } })
    rows = arrivals.zip(checks).map { |a, i| { arrival_line_id: a, inspection_id: i, confirmed_qty: 30 } }
    r = Executor.call("RECEIPT_CONFIRM", { request_key: "R", source_id: "R", effective_date: DAY, lines: rows },
                      authorize: ->(_, s) { s[:owner_id] == 1 && s[:warehouse_id] == 1 })
    refute_nil r
    assert_equal [1, 2], [Receipt.count, ReceiptLine.count]
    assert_equal BigDecimal("60"), StockSlice.where(location_id: 1).sum(:on_hand_qty)
    assert_clean_views
  end

  def test_release_cancel_and_return
    run_to(11)
    claim = lab.results[11]["commitment_id"]
    command("STOCK_DEALLOCATE", "D", commitment_id: claim, release_qty: 30)
    command("STOCK_UNRESERVE", "U", release_qty: 30)
    assert_equal [0, 50, 40], [StockAvailCtrl.first.unalloc_reserved_qty, StockSlice.find(2).allocated_qty, free]
    command("OUTBOUND_CANCEL", "C", cancel_qty: 80)
    assert_equal [BigDecimal("90"), BigDecimal("80"), 0], [free, OutboundLine.first.cancelled_qty, StockSlice.find(2).allocated_qty]
    assert_clean_views
  end

  def test_pick_return_and_rollback_after_ledger_insert
    run_to(14)
    picked = lab.results[13]["commitment_id"]
    before = snapshot
    hook = ->(*args) { raise Error, "FAULT" if args.last[:sql].include?('INSERT INTO "stock_ledger"') }
    err = assert_raises(Error) do
      ActiveSupport::Notifications.subscribed(hook, "sql.active_record") do
        command("PICK_RETURN", "BACK", commitment_id: picked, slice_id: 2, return_qty: 50)
      end
    end
    assert_equal "FAULT", err.message
    assert_equal before, snapshot, "PostgreSQL rollback left rows behind"
    command("PICK_RETURN", "BACK", commitment_id: picked, slice_id: 2, return_qty: 50)
    assert_clean_views
  end

  # EX8-03 reallocation: PICK_SHORTAGE finds another storage slice. Its lock query joins v_hold_sum (GROUP BY view)
  # with LEFT JOIN, which PostgreSQL refuses for plain FOR UPDATE (55000/0A000); found by this test in P07-A.
  def test_shortage_reallocates_to_other_slice
    run_to(5)
    Location.create!(warehouse_id: 1, location_id: 4, location_type: "STORAGE", allocatable: "Y")
    line = lab.results[4]["receipt_line_id"]
    t1 = lab.task("PUTAWAY", line, [80], "TP1", 1, 2)
    t2 = lab.task("PUTAWAY", line, [10], "TP2", 1, 4)
    lab.step(7, task_line_id: t1["line_ids"].first, move_qty: 80)
    lab.step(8, task_line_id: t2["line_ids"].first, move_qty: 10)
    other = StockSlice.find_by!(location_id: 4)
    (9..12).each { |n| lab.results[n] = lab.execute_step(n) }
    task = lab.results[12]["line_ids"].first
    lab.step(13, task_line_id: task, pick_qty: 70)
    r = command("PICK_SHORTAGE", "S", task_line_id: task, short_qty: 10)
    assert_equal ["REALLOCATED", other.id], r.values_at("state", "slice_id")
    assert_equal BigDecimal("10"), other.reload.allocated_qty
    assert_clean_views
  end

  def test_pick_task_cancel_and_damage_disposal
    run_to(13)
    task = lab.results[12]["line_ids"].first
    r = command("PICK_TASK_CANCEL", "tc", task_line_id: task, cancel_qty: 10)
    assert_equal r, command("PICK_TASK_CANCEL", "tc", task_line_id: task, cancel_qty: 10)
    assert_equal BigDecimal("10"), WarehouseTaskLine.find(task).cancelled_qty
    picked = lab.results[13]["commitment_id"]
    check = lab.issue("OUTBOUND_CHECK", { request_key: "qc", warehouse_id: 1, owner_id: 1,
      lines: [{ commitment_id: picked, pass_qty: 30, fail_qty: 20 }] })["line_ids"].first
    Executor.call("CHECK_DISPOSE", { request_key: "DMG", source_id: "DMG", effective_date: DAY, outbound_line_id: order_id,
      check_id: check, evidence_id: 19, disposition: "DAMAGE", dispose_qty: 20 }, authorize: ALLOW, approval: ->(*) { 7 })
    assert_equal BigDecimal("20"), StockSlice.find_by!(stock_status: "DAMAGED").on_hand_qty
    assert_clean_views
  end
end
