require "minitest/autorun"

# RPT-02 (PRJ-002 TEST-08): WarehouseReports#totals on rows made through the engine commands.
# SQLite by default (bin/check.rb removes DATABASE_URL). With DATABASE_URL=postgres://... the same cases run on a fresh
# PostgreSQL database copied from the PG bundle (test_pg/pg_support.rb), where select_rows returns the driver's values.
ON_PG = ENV["DATABASE_URL"].to_s.start_with?("postgres")
if ON_PG
  require_relative "../../test_pg/pg_support"
else
  require_relative "../full_setup"
end

class WarehouseReportsTotalsTest < Minitest::Test
  include BusinessEngine
  include(ON_PG ? PgTestDatabase : FullSetup)

  DAY = "2026-12-15"
  MAIN = { warehouse_id: 1, owner_id: 1 }.freeze
  SCOPES = [MAIN, { warehouse_id: 2, owner_id: 1 }, { warehouse_id: 1, owner_id: 2 }].freeze
  ALLOW = ->(_code, s) { SCOPES.include?(s.slice(:warehouse_id, :owner_id)) && s.fetch(:product_id, 1) == 1 }
  PERM = ->(_action, actor, _scope) { actor == 7 }

  def setup
    if ON_PG
      super
    else
      boot_lab
      %w[15_count_evidence 16_auth].each { |f| sql(f) }
    end
    # Masters for the two other scopes (a second warehouse and a second owner), as labs/sql_verification/sv06 does.
    @db.execute("INSERT INTO warehouse(warehouse_id) VALUES (2)")
    @db.execute("INSERT INTO party(party_id) VALUES (2)") unless @db.select_value("SELECT 1 FROM party WHERE party_id=2")
    [[4, 2, "RECEIVING"], [5, 2, "STORAGE"], [6, 2, "STAGING"]].each do |id, w, type|
      @db.execute("INSERT INTO location(location_id,warehouse_id,location_type) VALUES (#{id},#{w},'#{type}')")
    end
    @db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id) VALUES (2,1,1),(1,2,1)")
    @n = 0
  end

  def teardown
    ON_PG ? super : refresh_models
  end

  def call(code, input) = Executor.call(code, input, authorize: ALLOW)
  def key(tag) = "#{tag}#{@n += 1}"
  def report(scope = MAIN) = WarehouseReports.new(**scope)

  # One inbound-to-shipment chain in `scope`: receipts 4 and 6, shipments 2 and 1, PENDING evidence of both purposes
  # (MISSING x2 on an outbound check, SHORTAGE_COUNT x1 on a pick-shortage hold). Locations: receiving, storage, staging.
  def chain(scope, locs)
    recv, stor, stag = locs
    plan = call("INBOUND_REGISTER", scope.merge(request_key: key("P"), doc_no: key("P"), lines: [{ product_id: 1, plan_base_qty: 10 }]))["line_ids"].first
    arr = call("ARRIVAL_REGISTER", scope.merge(request_key: key("A"), doc_no: key("A"), dock_location_id: recv,
      lines: [{ inbound_line_id: plan, actual_product_id: 1, lot_id: 1, arrived_base_qty: 10 }]))["line_ids"].first
    chk = call("INSPECTION_REGISTER", scope.merge(request_key: key("I"), lines: [{ arrival_line_id: arr, portion_no: 1, pass_qty: 10, fail_qty: 0 }]))["line_ids"].first
    receipt_lines = [4, 6].map do |q|
      k = key("R")
      call("RECEIPT_CONFIRM", { request_key: k, source_id: k, effective_date: DAY, arrival_line_id: arr, inspection_id: chk, confirmed_qty: q })["receipt_line_id"]
    end
    tasks = receipt_lines.zip([4, 6]).map do |rl, q|
      call("PUTAWAY_TASK_CREATE", scope.merge(request_key: key("T"), task_no: key("T"), assigned_user_id: 1,
        lines: [{ receipt_line_id: rl, from_slice_id: ReceiptLine.find(rl).slice_id, to_location_id: stor, request_qty: q }]))["line_ids"].first
    end
    tasks.zip([4, 6]).each { |t, q| k = key("E"); call("PUTAWAY_EXECUTE", { request_key: k, source_id: k, effective_date: DAY, task_line_id: t, move_qty: q }) }
    slice = StockSlice.find_by!(scope.merge(location_id: stor)).id

    order = call("OUTBOUND_REGISTER", scope.merge(request_key: key("O"), ship_to_party_id: 2, ext_order_no: key("SO"), split_no: 1,
      lines: [{ product_id: 1, request_qty: 8 }]))["line_ids"].first
    k = key("V"); call("STOCK_RESERVE", { request_key: k, source_id: k, effective_date: DAY, outbound_line_id: order, reserve_qty: 8 })
    k = key("L"); commitment = call("STOCK_ALLOCATE", { request_key: k, source_id: k, effective_date: DAY, outbound_line_id: order, slice_id: slice, allocate_qty: 8 })["commitment_id"]
    task = call("PICK_TASK_CREATE", scope.merge(request_key: key("K"), task_no: key("K"), assigned_user_id: 1,
      lines: [{ commitment_id: commitment, from_slice_id: slice, to_location_id: stag, request_qty: 8 }]))["line_ids"].first
    k = key("X"); picked = call("PICK_EXECUTE", { request_key: k, source_id: k, effective_date: DAY, task_line_id: task, pick_qty: 6 })["commitment_id"]
    k = key("S"); hold = call("PICK_SHORTAGE", { request_key: k, source_id: k, effective_date: DAY, outbound_line_id: order, task_line_id: task, short_qty: 2 })["hold_id"]
    check = call("OUTBOUND_CHECK", scope.merge(request_key: key("Q"), lines: [{ commitment_id: picked, pass_qty: 3, fail_qty: 3 }]))["line_ids"].first
    [2, 1].each { |q| k = key("H"); call("SHIP_CONFIRM", { request_key: k, source_id: k, effective_date: DAY, outbound_line_id: order, commitment_id: picked, ship_qty: q }) }

    2.times { CountEvidenceStore.register(purpose: "MISSING", issuer: "CNT", source_ref: key("M"), check_id: check, counted_qty: 0, counted_by: 5) }
    CountEvidenceStore.register(purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: key("C"), hold_id: hold, counted_qty: 0, counted_by: 5)
    check
  end

  def assert_totals(expected, scope = MAIN)
    got = report(scope).totals
    assert_equal expected, got
    got.each_value { |v| assert_kind_of Integer, v }
  end

  def test_empty_scope_is_integer_zero
    assert_totals({ received: 0, shipped: 0, pending_evidence: 0 })
  end

  def test_totals_scope_and_status_filter
    assert CountEvidenceStore.available?, "count_evidence table must exist on #{@db.adapter_name}"
    check = chain(MAIN, [1, 2, 3])

    # The per-purpose query really returns rows from the database (no stub), and they add up to the total.
    by_purpose = report.pending_evidence_by_purpose
    # Exact equality also pins the raw value type: the driver must hand back Integer counts, not "2" strings.
    assert_equal({ "MISSING" => 2, "SHORTAGE_COUNT" => 1 }, by_purpose)
    assert_equal [4, 6], report.received_by_receipt.values.map(&:to_i).sort
    assert_equal [3], report.shipped_by_order_line.values.map(&:to_i)
    assert_totals({ received: 10, shipped: 3, pending_evidence: 3 })

    # Same owner in another warehouse, and another owner in the same warehouse, each with the same chain.
    chain(SCOPES[1], [4, 5, 6])
    chain(SCOPES[2], [1, 2, 3])
    assert_totals({ received: 10, shipped: 3, pending_evidence: 3 })
    SCOPES.drop(1).each { |s| assert_totals({ received: 10, shipped: 3, pending_evidence: 3 }, s) }

    # Valid non-PENDING evidence in the main scope (APPROVED, CANCELLED) is not counted.
    approved = CountEvidenceStore.register(purpose: "MISSING", issuer: "CNT", source_ref: key("M"), check_id: check, counted_qty: 1, counted_by: 5)
    CountEvidenceStore.approve(approved, approver_id: 7, permission: PERM)
    cancelled = CountEvidenceStore.register(purpose: "MISSING", issuer: "CNT", source_ref: key("M"), check_id: check, counted_qty: 2, counted_by: 5)
    CountEvidenceStore.cancel(cancelled, actor_id: 7, permission: PERM)
    statuses = @db.select_rows("SELECT status, COUNT(*) FROM count_evidence WHERE warehouse_id=1 AND owner_id=1 GROUP BY status").to_h { |s, c| [s, c.to_i] }
    assert_equal({ "PENDING" => 3, "APPROVED" => 1, "CANCELLED" => 1 }, statuses)
    assert_totals({ received: 10, shipped: 3, pending_evidence: 3 })
    assert_empty @db.select_rows("SELECT * FROM v_invariant_errors"), "engine invariants stay clean"
  end
end
