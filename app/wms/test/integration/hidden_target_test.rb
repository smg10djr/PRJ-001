require "test_helper"

# OPEN-02: a command that reads the warehouse and owner from the row of a number must not tell a number of a pair where the
# caller holds no role from a number that does not exist. eve holds every role on owner 2 and none on owner 1.
class HiddenTargetTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  ROLES = %w[INBOUND RECEIVER PUTAWAY OUTBOUND PICKER SHIPPER HOLDER ORDER_CANCELLER COUNT_EXECUTOR EXCEPTION_MANAGER].freeze
  NONE = 999_999
  DAY = WmsTestDatabase::BUSINESS_DAY

  setup do
    setup_auth!
    lab.run(16) # owner 1: every number below exists
    make_user("eve", *ROLES, owner_id: 2)
    make_user("vera", "VIEWER")
  end

  def answer(name, code, input)
    key = "H#{SecureRandom.hex(4)}"
    input = input.merge(request_key: key)
    input = input.merge(source_id: key, effective_date: DAY) unless input.key?(:warehouse_id)
    error = assert_raises(BusinessEngine::Error, ActiveRecord::RecordNotFound) { run_as(name, code, input) }
    Wms::ErrorMapper.call(error).to_a
  end

  # code => [the number that names the target, a number of owner 1, the other fields]
  def targets
    claim = lab.results[13]["commitment_id"]
    { "RECEIPT_CONFIRM" => [:arrival_line_id, lab.results[2]["line_ids"].first, { inspection_id: lab.results[3]["line_ids"].first, confirmed_qty: 1 }],
      "PUTAWAY_EXECUTE" => [:task_line_id, lab.results[6]["line_ids"].first, { move_qty: 1 }],
      "STOCK_RESERVE" => [:outbound_line_id, order_id, { reserve_qty: 1 }],
      "STOCK_ALLOCATE" => [:outbound_line_id, order_id, { slice_id: 2, allocate_qty: 1 }],
      "PICK_EXECUTE" => [:task_line_id, task_id, { pick_qty: 1 }],
      "SHIP_CONFIRM" => [:outbound_line_id, order_id, { commitment_id: claim, ship_qty: 1 }],
      "STOCK_HOLD" => [:slice_id, 2, { hold_qty: 1, hold_reason: "RECALL_REVIEW" }],
      "RELEASE_HOLD" => [:hold_id, lab.results[16]["hold_id"], {}],
      "PICK_SHORTAGE" => [:outbound_line_id, order_id, { task_line_id: task_id, short_qty: 1 }],
      "PICK_RETURN" => [:outbound_line_id, order_id, { commitment_id: claim, slice_id: 2, return_qty: 1 }],
      "OUTBOUND_CANCEL" => [:outbound_line_id, order_id, { cancel_qty: 1 }],
      "PICK_TASK_CANCEL" => [:outbound_line_id, order_id, { task_line_id: task_id, cancel_qty: 1 }],
      "STOCK_DEALLOCATE" => [:outbound_line_id, order_id, { commitment_id: claim, release_qty: 1 }],
      "STOCK_UNRESERVE" => [:outbound_line_id, order_id, { release_qty: 1 }],
      "CHECK_DISPOSE" => [:outbound_line_id, order_id, { check_id: 1, evidence_id: 1, disposition: "PASS", dispose_qty: 1 }],
      "SHORTAGE_ASSIGN" => [:outbound_line_id, order_id, { case_id: 1, assignee_id: 1 }],
      "SHORTAGE_COUNT" => [:hold_id, lab.results[16]["hold_id"], { evidence_id: 1, counted_qty: 1 }] }
  end

  test "every command with a target answers a hidden number like a missing one, and only the audit row tells" do
    assert_equal Wms::HiddenTarget::TARGETS.keys.sort, targets.keys.sort
    before = business_counts
    targets.each do |code, (key, id, rest)|
      assert_equal [404, "NOT_FOUND", nil], answer("eve", code, rest.merge(key => NONE)), code
      denied = audit_rows("DENIED").size
      assert_equal [404, "NOT_FOUND", nil], answer("eve", code, rest.merge(key => id)), code
      row = audit_rows("DENIED").last
      assert_equal [denied + 1, code == "CHECK_DISPOSE" ? "CHECK_DISPOSE:PASS" : code, "NO_GRANT", @users["eve"], 1, 1],
                   [audit_rows("DENIED").size, *row.values_at(:action_code, :reason_code, :actor_id, :warehouse_id, :owner_id)]
      assert_equal [403, "DENIED", nil], answer("vera", code, rest.merge(key => id)), "#{code}: a role on the pair keeps the refusal"
    end
    assert_equal before, business_counts
    assert_auth_clean
  end

  test "a second number of another owner answers like a missing one; the same mistake inside the own owner keeps its reason" do
    ActiveRecord::Base.connection.execute("INSERT INTO stock_avail_ctrl VALUES (1,2,1,0)")
    issue = ->(code, input) { run_as("eve", code, input.merge(request_key: "E#{SecureRandom.hex(4)}")) }
    doc = ->(code, line, **head) { issue.(code, { warehouse_id: 1, owner_id: 2, lines: [line] }.merge(head))["line_ids"].first }
    receipts = %w[1 2].map do |n|
      plan = doc.("INBOUND_REGISTER", { product_id: 1, plan_base_qty: 5 }, doc_no: "EP#{n}")
      arrival = doc.("ARRIVAL_REGISTER", { inbound_line_id: plan, actual_product_id: 1, lot_id: n == "1" ? nil : 1, arrived_base_qty: 5 }, doc_no: "EA#{n}", dock_location_id: 1)
      check = doc.("INSPECTION_REGISTER", { arrival_line_id: arrival, portion_no: 1, pass_qty: 5, fail_qty: 0 })
      issue.("RECEIPT_CONFIRM", { source_id: "ER#{n}", effective_date: DAY, arrival_line_id: arrival, inspection_id: check, confirmed_qty: 5 })["receipt_line_id"]
    end
    slice, other_slice = receipts.map { |id| Wms::Sql.value("SELECT slice_id FROM receipt_line WHERE receipt_line_id=?", id) }
    refute_equal slice, other_slice
    move = doc.("PUTAWAY_TASK_CREATE", { receipt_line_id: receipts.last, from_slice_id: other_slice, to_location_id: 2, request_qty: 5 }, task_no: "EM", assigned_user_id: 1)
    issue.("PUTAWAY_EXECUTE", { source_id: "EM", effective_date: DAY, task_line_id: move, move_qty: 5 }) # only stored stock can be reserved
    order = doc.("OUTBOUND_REGISTER", { product_id: 1, request_qty: 3 }, ship_to_party_id: 2, ext_order_no: "EO", split_no: 1)
    issue.("STOCK_RESERVE", { source_id: "ERS", effective_date: DAY, outbound_line_id: order, reserve_qty: 1 })
    own_claim = Wms::Sql.value("SELECT commitment_id FROM stock_commitment WHERE outbound_line_id=?", order)
    foreign_claim = lab.results[13]["commitment_id"]
    task = ->(dest, **line) { { warehouse_id: 1, owner_id: 2, task_no: "T#{SecureRandom.hex(3)}", assigned_user_id: 1, lines: [{ from_slice_id: slice, to_location_id: dest, request_qty: 1 }.merge(line)] } }
    ship = ->(id) { { outbound_line_id: order, commitment_id: id, ship_qty: 1 } }
    missing = [404, "NOT_FOUND", nil]
    before = business_counts
    { "PUTAWAY_TASK_CREATE" => [->(id) { task.(2, receipt_line_id: id) }, lab.results[4]["receipt_line_id"], receipts.last, "BASIS"],
      "PICK_TASK_CREATE" => [->(id) { task.(3, commitment_id: id) }, foreign_claim, own_claim, "SOURCE"],
      "SHIP_CONFIRM" => [ship, foreign_claim, own_claim, "SHIP_BASIS"] }.each do |code, (input, foreign, own, reason)|
      assert_equal missing, answer("eve", code, input.(NONE)), code
      assert_equal missing, answer("eve", code, input.(foreign)), code
      assert_equal [422, reason, nil], answer("eve", code, input.(own)), code
    end
    stored = Wms::Sql.value("SELECT slice_id FROM stock_slice WHERE owner_id=2 AND location_id=2")
    assert_equal missing, answer("eve", "PICK_TASK_CREATE", task.(3, commitment_id: foreign_claim, from_slice_id: stored)) # PICK_BASIS inside
    assert_equal [422, "PICK_BASIS", nil], answer("eve", "PICK_TASK_CREATE", task.(3, commitment_id: own_claim, from_slice_id: stored))
    assert_equal missing, answer("eve", "PICK_TASK_CREATE", task.(2, commitment_id: foreign_claim, from_slice_id: stored)) # DESTINATION inside
    assert_equal [422, "DESTINATION", nil], answer("eve", "PICK_TASK_CREATE", task.(2, commitment_id: own_claim, from_slice_id: stored))
    BusinessEngine::StockHold.create!(hold_id: 990_001, slice_id: stored, hold_qty: 1, hold_reason: "PICK_SHORTAGE")
    assert_equal missing, answer("eve", "PICK_TASK_CREATE", task.(3, commitment_id: foreign_claim, from_slice_id: stored)) # COUNT_REQUIRED inside
    assert_equal [422, "COUNT_REQUIRED", nil], answer("eve", "PICK_TASK_CREATE", task.(3, commitment_id: own_claim, from_slice_id: stored))
    # ADR-DEV-030: the second numbers of the new commands. A claim or a case of another owner already answers like a missing one.
    foreign_task = Wms::Sql.value("SELECT task_line_id FROM warehouse_task_line WHERE commitment_id IS NOT NULL ORDER BY task_line_id LIMIT 1")
    foreign_check = Wms::Sql.value("SELECT check_id FROM outbound_check ORDER BY check_id LIMIT 1")
    assert foreign_task && foreign_check
    line = { outbound_line_id: order }
    [NONE, foreign_task].each { |id| assert_equal missing, answer("eve", "PICK_TASK_CANCEL", line.merge(task_line_id: id, cancel_qty: 1)) }
    [NONE, foreign_check].each { |id| assert_equal missing, answer("eve", "CHECK_DISPOSE", line.merge(check_id: id, evidence_id: 1, disposition: "PASS", dispose_qty: 1)) }
    [NONE, foreign_claim].each { |id| assert_equal [422, "CLAIM_LIMIT", nil], answer("eve", "STOCK_DEALLOCATE", line.merge(commitment_id: id, release_qty: 1)) }
    assert_equal before, business_counts
  end

  test "the gateway keeps the original refusal, a malformed input keeps its own reason, a failed lookup is a server fault" do
    hold = { request_key: "K", source_id: "K", effective_date: DAY, slice_id: 2, hold_qty: 1, hold_reason: "RECALL_REVIEW" }
    assert_equal "DENIED", assert_raises(BusinessEngine::Error) { run_as("eve", "STOCK_HOLD", hold) }.message
    [[1], "x", [nil]].each do |lines|
      error = assert_raises(BusinessEngine::Error) { run_as("eve", "RECEIPT_CONFIRM", { request_key: "K", source_id: "K", effective_date: DAY, lines: lines }) }
      assert_equal 400, Wms::ErrorMapper.call(error).status, lines.inspect
    end
    faults = []
    error = Wms::Ops.stub(:system_fault, ->(**kw) { faults << kw[:action] }) do
      Wms::EvidenceScope.stub(:any_role?, ->(*) { raise ActiveRecord::StatementInvalid, "down" }) do
        assert_raises(ActiveRecord::StatementInvalid) { run_as("eve", "STOCK_HOLD", hold) }
      end
    end
    assert_equal [500, "DB_ERROR", nil], Wms::ErrorMapper.call(error).to_a
    assert_equal ["STOCK_HOLD"], faults
    assert_equal %w[NO_GRANT NO_GRANT], audit_rows("DENIED").last(2).pluck(:reason_code)
  end

  test "legacy mode is unchanged" do
    configure_wms(auth_mode: "legacy")
    error = BusinessEngine::Error.new("DENIED")
    assert_same error, Wms::HiddenTarget.conceal(error, "STOCK_HOLD", { slice_id: 2 }, principal_for("eve"))
  end
end
