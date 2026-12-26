require "test_helper"

# P09-05 IN05-05: EX-007 STEP 01~20 through HTTP only (the five inbound paths and the eleven new ones), in user mode.
# The judge is the engine reconciler of app/prj001/test/reconcile.rb, called as it is (compare_step after every step,
# compare_tables at the end). Bodies carry the reference keys (EX007-nn, TP1, TK1) and the reference data.
class WriteApiEx007Test < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport

  ROLES = %w[INBOUND RECEIVER RETURNER PUTAWAY OUTBOUND PICKER SHIPPER HOLDER].freeze
  DAY = WmsTestDatabase::BUSINESS_DAY

  # The receipt API stores the "lines" result; the reference data has the single-line form (as the S5 test does).
  module SpreadReceiptResult
    def convert(field, value, row)
      value = JSON.generate(WriteApiEx007Test.spread(JSON.parse(value))) if field == "result_data" && row["request_key"] == "EX007-04"
      super
    end
  end

  def self.spread(stored)
    raise "not exactly one receipt line" unless stored["lines"].is_a?(Array) && stored["lines"].size == 1

    stored.except("lines").merge(stored["lines"].first)
  end

  setup do
    setup_auth!
    make_user("op", *ROLES)
    @lab = FullLab.new
    @lab.extend(SpreadReceiptResult)
  end

  def call(path, body)
    post "/api/v1/#{path}", params: JSON.generate(body), headers: { "Content-Type" => "application/json" }.merge(auth_header("op"))
    assert_response :ok, "#{path} #{body[:request_key]}: #{response.body}"
    response.parsed_body
  end

  def step(number, path, body)
    result = call(path, body)
    @lab.results[number] = number == 4 ? self.class.spread(result) : result
    @lab.compare_step(number)
    @lab.results[number]
  end

  def doc(key, **rest) = { warehouse_id: 1, owner_id: 1, request_key: key }.merge(rest)
  def flat(key, source, **rest) = { request_key: key, source_id: source, effective_date: DAY }.merge(rest)

  test "IN05-05 STEP 01~20 over HTTP match the reference quantities at every step and the 28 tables at the end" do
    @lab.compare_step(0)
    s = {}
    s[1] = step(1, "inbound-orders", doc("EX007-01", doc_no: "IB1", source_party_id: 3, lines: [{ product_id: 1, plan_base_qty: 100 }]))
    s[2] = step(2, "arrivals", doc("EX007-02", doc_no: "AR1", dock_location_id: 1,
      lines: [{ inbound_line_id: s[1]["line_ids"][0], actual_product_id: 1, lot_id: 1, arrived_base_qty: 100 }]))
    arrival = s[2]["line_ids"][0]
    s[3] = step(3, "inbound-inspections", doc("EX007-03", lines: [{ arrival_line_id: arrival, portion_no: 1, pass_qty: 90, fail_qty: 10 }]))
    s[4] = step(4, "receipts", flat("EX007-04", "E01", lines: [{ arrival_line_id: arrival, inspection_id: s[3]["line_ids"][0], confirmed_qty: 90 }]))
    step(5, "custody-returns", doc("EX007-05", lines: [{ arrival_line_id: arrival, return_qty: 10 }]))
    s[6] = step(6, "putaway-tasks", doc("TP1", task_no: "TP1", assigned_user_id: 1,
      lines: [{ receipt_line_id: s[4]["receipt_line_id"], from_slice_id: 1, to_location_id: 2, request_qty: 90 }]))
    move = s[6]["line_ids"][0]
    step(7, "putaways", flat("EX007-07", "E02", task_line_id: move, move_qty: 60))
    step(8, "putaways", flat("EX007-08", "E03", task_line_id: move, move_qty: 30))
    s[9] = step(9, "outbound-orders", doc("EX007-09", ship_to_party_id: 2, ext_order_no: "SO1", split_no: 1, lines: [{ product_id: 1, request_qty: 80 }]))
    line = s[9]["line_ids"][0]
    reserve = step(10, "reservations", flat("EX007-10", "E08", outbound_line_id: line, reserve_qty: 80))
    assert_equal ["80.0", "0.0"], reserve.values_at("reserved_qty", "short_qty") # IN05-02: the string format
    s[11] = step(11, "allocations", flat("EX007-11", "E09", outbound_line_id: line, slice_id: 2, allocate_qty: 80))
    s[12] = step(12, "pick-tasks", doc("TK1", task_no: "TK1", assigned_user_id: 1,
      lines: [{ commitment_id: s[11]["commitment_id"], from_slice_id: 2, to_location_id: 3, request_qty: 80 }]))
    pick = s[12]["line_ids"][0]
    s[13] = step(13, "picks", flat("EX007-13", "E04", task_line_id: pick, pick_qty: 50))
    picked = s[13]["commitment_id"]
    step(14, "outbound-checks", doc("EX007-14", lines: [{ commitment_id: picked, pass_qty: 50, fail_qty: 0 }]))
    step(15, "shipments", flat("EX007-15", "E05", outbound_line_id: line, commitment_id: picked, ship_qty: 30))
    s[16] = step(16, "stock-holds", flat("EX007-16", "E10", slice_id: 2, hold_qty: 5, hold_reason: "RECALL_REVIEW"))
    step(17, "picks", flat("EX007-17", "E06", task_line_id: pick, pick_qty: 30))
    step(18, "outbound-checks", doc("EX007-18", lines: [{ commitment_id: picked, pass_qty: 30, fail_qty: 0 }]))
    step(19, "shipments", flat("EX007-19", "E07", outbound_line_id: line, commitment_id: picked, ship_qty: 50))
    step(20, "hold-releases", flat("EX007-20", "E11", hold_id: s[16]["hold_id"]))

    sizes = @lab.compare_tables
    assert_equal [28, 78, 11, 14], [sizes.size, sizes.values.sum, sizes.fetch("WORK_EVENT"), sizes.fetch("STOCK_LEDGER")]
    assert_equal (0..20).to_a, @lab.trace.map(&:first)
    assert_invariants_clean
    assert_auth_clean
    committed = audit_rows("COMMAND_COMMITTED")
    assert_equal [[@users["op"], "API"]] * 20, committed.map { |row| row.values_at(:actor_id, :channel) }
  end
end
