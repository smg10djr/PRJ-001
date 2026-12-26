require "test_helper"
require_relative "hidden_target_test"

# P09-05 IN05-37 (ADR-DEV-031). "Same type" check of the other commands: with a source_id or document number that is
# already used, a number of an owner where the caller holds no role still answers like a number that does not exist.
class UsedNumberExposureTest < HiddenTargetTest
  def self.runnable_methods = super.select { |name| public_instance_methods(false).map(&:to_s).include?(name) }

  test "IN05-37 a used source_id or document number does not tell another owner's second number from a missing one" do
    ActiveRecord::Base.connection.execute("INSERT INTO stock_avail_ctrl VALUES (1,2,1,0)")
    issue = ->(code, input) { run_as("eve", code, input.merge(request_key: "E#{SecureRandom.hex(4)}")) }
    doc = ->(code, line, **head) { issue.(code, { warehouse_id: 1, owner_id: 2, lines: [line] }.merge(head))["line_ids"].first }
    plan = doc.("INBOUND_REGISTER", { product_id: 1, plan_base_qty: 5 }, doc_no: "EP")
    arrival = doc.("ARRIVAL_REGISTER", { inbound_line_id: plan, actual_product_id: 1, lot_id: nil, arrived_base_qty: 5 }, doc_no: "EA", dock_location_id: 1)
    order = doc.("OUTBOUND_REGISTER", { product_id: 1, request_qty: 3 }, ship_to_party_id: 2, ext_order_no: "EO", split_no: 1)
    used = Wms::Sql.value("SELECT substr(source_key,5) FROM work_event WHERE substr(source_key,1,4)='WMS:' ORDER BY event_id LIMIT 1")
    assert used
    answer_used = lambda do |code, input|
      full = input.merge(request_key: "U#{SecureRandom.hex(4)}", source_id: used, effective_date: HiddenTargetTest::DAY)
      error = assert_raises(BusinessEngine::Error, ActiveRecord::RecordNotFound) { run_as("eve", code, full) }
      Wms::ErrorMapper.call(error).to_a
    end
    first = ->(sql) { Wms::Sql.value(sql) || flunk(sql) }
    before = business_counts
    { "SHIP_CONFIRM" => [:commitment_id, lab.results[13]["commitment_id"], { ship_qty: 1 }],
      "PICK_SHORTAGE" => [:task_line_id, first.("SELECT task_line_id FROM warehouse_task_line WHERE commitment_id IS NOT NULL ORDER BY task_line_id LIMIT 1"), { short_qty: 1 }],
      "PICK_TASK_CANCEL" => [:task_line_id, first.("SELECT task_line_id FROM warehouse_task_line WHERE commitment_id IS NOT NULL ORDER BY task_line_id LIMIT 1"), { cancel_qty: 1 }],
      "CHECK_DISPOSE" => [:check_id, first.("SELECT check_id FROM outbound_check ORDER BY check_id LIMIT 1"), { evidence_id: 1, disposition: "PASS", dispose_qty: 1 }],
      "RECEIPT_CONFIRM" => [:inspection_id, lab.results[3]["line_ids"].first, { arrival_line_id: arrival, confirmed_qty: 1 }] }.each do |code, (key, foreign, rest)|
      rest = rest.merge(outbound_line_id: order) unless code == "RECEIPT_CONFIRM"
      assert_equal answer_used.(code, rest.merge(key => HiddenTargetTest::NONE)), answer_used.(code, rest.merge(key => foreign)), code
    end
    foreign_plan = first.("SELECT l.inbound_line_id FROM inbound_line l JOIN inbound_order o ON o.inbound_id=l.inbound_id WHERE o.owner_id=1 ORDER BY 1 LIMIT 1")
    again = lambda do |line_id|
      line = { inbound_line_id: line_id, actual_product_id: 1, lot_id: nil, arrived_base_qty: 1 }
      error = assert_raises(BusinessEngine::Error, ActiveRecord::RecordNotFound, ActiveRecord::RecordNotUnique) do
        issue.("ARRIVAL_REGISTER", { warehouse_id: 1, owner_id: 2, doc_no: "EA", dock_location_id: 1, lines: [line] })
      end
      Wms::ErrorMapper.call(error).to_a
    end
    assert_equal again.(HiddenTargetTest::NONE), again.(foreign_plan)
    assert_equal before, business_counts
  end
end
