require "test_helper"
require_relative "../../support/outbound_chain"

# P09-05 IN05-33, 34 (API contract 8.2). What the gateway answers when a two-line task document names another owner's
# number on line 2, compared with a number that does not exist. The gateway behaviour is not changed by P09-05; the
# HTTP paths of these two documents are to accept one line only (ADR-DEV-031 Q4). IN05-35: with a used task number the
# one-line pick task answered 409 for another owner's commitment; it is concealed as 404 since the 2026-12-26 approval.
class Wms::MultiLineExposureTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport
  include OutboundChain

  NOWHERE = 999_999

  setup do
    setup_auth!
    add_masters!
    make_user("op", "PUTAWAY", "PICKER") # roles on X = (1,1) only
    @x = chain!("x")
    @y = chain!("y", owner: 2)
  end

  def answer
    yield
    [200, "OK"]
  rescue BusinessEngine::Error, ActiveRecord::ActiveRecordError => e
    Wms::ErrorMapper.call(e).then { |f| [f.status, f.code] }
  end

  def task(gateway, key, lines)
    answer do
      Wms::EngineGateway.public_send(gateway, { "warehouse_id" => 1, "owner_id" => 1, "request_key" => key, "task_no" => key,
        "assigned_user_id" => 1, "lines" => lines.map(&:stringify_keys) }, principal: principal_for("op"))
    end
  end

  test "IN05-33 pick task, two lines: another owner's commitment and a missing one answer differently" do
    first = { commitment_id: @x[:commitment], from_slice_id: @x[:slice], to_location_id: 3, request_qty: 81 } # ASSIGNED_LIMIT
    other = task(:pick_task_create, "K1", [first, first.merge(commitment_id: @y[:commitment], request_qty: 1)])
    missing = task(:pick_task_create, "K2", [first, first.merge(commitment_id: NOWHERE, request_qty: 1)])
    assert_equal [422, "ASSIGNED_LIMIT"], other
    assert_equal [404, "NOT_FOUND"], missing
  end

  test "IN05-33 pick task, one line: another owner's commitment and a missing one answer the same" do
    line = { commitment_id: @y[:commitment], from_slice_id: @x[:slice], to_location_id: 3, request_qty: 1 }
    assert_equal [404, "NOT_FOUND"], task(:pick_task_create, "K3", [line])
    assert_equal [404, "NOT_FOUND"], task(:pick_task_create, "K4", [line.merge(commitment_id: NOWHERE)])
  end

  test "IN05-34 putaway task, two lines: another owner's receipt line and a missing one answer differently" do
    second = { receipt_line_id: @x[:receipt_line], from_slice_id: @x[:dock_slice], to_location_id: 2, request_qty: 1 }
    bad_first = second.merge(from_slice_id: second_dock_slice) # line 1: X's own numbers, BASIS
    other = task(:putaway_task_create, "T1", [bad_first, second.merge(receipt_line_id: @y[:receipt_line])])
    missing = task(:putaway_task_create, "T2", [bad_first, second.merge(receipt_line_id: NOWHERE)])
    assert_equal [404, "NOT_FOUND"], other
    assert_equal [422, "BASIS"], missing
  end

  test "IN05-34 putaway task, one line: another owner's receipt line and a missing one answer the same" do
    line = { receipt_line_id: @y[:receipt_line], from_slice_id: @x[:dock_slice], to_location_id: 2, request_qty: 1 }
    assert_equal [404, "NOT_FOUND"], task(:putaway_task_create, "T3", [line])
    assert_equal [404, "NOT_FOUND"], task(:putaway_task_create, "T4", [line.merge(receipt_line_id: NOWHERE)])
  end

  test "IN05-35 pick task, one line with a used task number: another owner's commitment and a missing one answer the same" do
    line = { commitment_id: @x[:commitment], from_slice_id: @x[:slice], to_location_id: 3, request_qty: 1 }
    assert_equal [200, "OK"], task(:pick_task_create, "USED", [line])
    again = lambda do |key, commitment|
      answer do
        Wms::EngineGateway.pick_task_create({ "warehouse_id" => 1, "owner_id" => 1, "request_key" => key, "task_no" => "USED",
          "assigned_user_id" => 1, "lines" => [line.merge(commitment_id: commitment).stringify_keys] }, principal: principal_for("op"))
      end
    end
    assert_equal [404, "NOT_FOUND"], again.("D1", @y[:commitment])
    assert_equal [404, "NOT_FOUND"], again.("D2", NOWHERE)
    # the caller keeps the 409 on their own commitment and on a pair where they hold any role, and a resend still replays
    assert_equal [409, "DOCUMENT_CONFLICT"], again.("D5", @x[:commitment])
    assert_equal [200, "OK"], again.("USED", @x[:commitment])
    make_user("seer", "PICKER")
    Wms::UserAdmin.grant!(@admin, user_id: @users["seer"], warehouse_id: 1, owner_id: 2, role: "VIEWER")
    seer = answer do
      Wms::EngineGateway.pick_task_create({ "warehouse_id" => 1, "owner_id" => 1, "request_key" => "D6", "task_no" => "USED",
        "assigned_user_id" => 1, "lines" => [line.merge(commitment_id: @y[:commitment]).stringify_keys] }, principal: principal_for("seer"))
    end
    assert_equal [409, "DOCUMENT_CONFLICT"], seer
  end

  test "IN05-35 putaway task, one line with a used task number: both answer the same" do
    line = { receipt_line_id: @x[:receipt_line], from_slice_id: @x[:dock_slice], to_location_id: 2, request_qty: 1 }
    again = lambda do |key, id| # "Tx" is the putaway task number of the chain of X
      answer do
        Wms::EngineGateway.putaway_task_create({ "warehouse_id" => 1, "owner_id" => 1, "request_key" => key, "task_no" => "Tx",
          "assigned_user_id" => 1, "lines" => [line.merge(receipt_line_id: id).stringify_keys] }, principal: principal_for("op"))
      end
    end
    assert_equal again.("D3", @y[:receipt_line]), again.("D4", NOWHERE)
  end

  test "IN05-36 outbound check and outbound order, two lines: another owner's number and a missing one answer the same" do
    make_user("out", "OUTBOUND", "SHIPPER")
    check = lambda do |key, id|
      answer do
        lines = [{ "commitment_id" => @x[:commitment], "pass_qty" => 1, "fail_qty" => 0 }, { "commitment_id" => id, "pass_qty" => 1, "fail_qty" => 0 }]
        Wms::EngineGateway.outbound_check({ "warehouse_id" => 1, "owner_id" => 1, "request_key" => key, "lines" => lines }, principal: principal_for("out"))
      end
    end
    assert_equal [404, "NOT_FOUND"], check.("C1", @y[:commitment])
    assert_equal [404, "NOT_FOUND"], check.("C2", NOWHERE)

    ActiveRecord::Base.connection.execute("INSERT INTO stock_avail_ctrl VALUES (1,2,2,0)") # product 2 of Y only
    ActiveRecord::Base.connection.execute("DELETE FROM stock_avail_ctrl WHERE owner_id=1 AND product_id=2")
    order = lambda do |key, product|
      answer do
        lines = [{ "product_id" => 1, "request_qty" => 1 }, { "product_id" => product, "request_qty" => 1 }]
        Wms::EngineGateway.outbound_register({ "warehouse_id" => 1, "owner_id" => 1, "request_key" => key, "ship_to_party_id" => 2,
          "ext_order_no" => key, "split_no" => 1, "lines" => lines }, principal: principal_for("out"))
      end
    end
    assert_equal order.("E1", 2), order.("E2", NOWHERE)
  end

  # A receiving slice of X that is not the one of the receipt line, so line 1 fails with BASIS on X's own numbers.
  def second_dock_slice
    @second_dock_slice ||= begin
      plan = engine("INBOUND_REGISTER", { warehouse_id: 1, owner_id: 1, request_key: "P2", doc_no: "P2", lines: [{ product_id: 2, plan_base_qty: 5 }] })
      arrival = engine("ARRIVAL_REGISTER", { warehouse_id: 1, owner_id: 1, request_key: "A2", doc_no: "A2", dock_location_id: 1,
        lines: [{ inbound_line_id: plan["line_ids"][0], actual_product_id: 2, lot_id: 2, arrived_base_qty: 5 }] })
      check = engine("INSPECTION_REGISTER", { warehouse_id: 1, owner_id: 1, request_key: "Q2",
        lines: [{ arrival_line_id: arrival["line_ids"][0], portion_no: 1, pass_qty: 5, fail_qty: 0 }] })
      line = engine("RECEIPT_CONFIRM", { request_key: "R2", source_id: "R2", effective_date: WmsTestDatabase::BUSINESS_DAY,
        arrival_line_id: arrival["line_ids"][0], inspection_id: check["line_ids"][0], confirmed_qty: 5 })["receipt_line_id"]
      BusinessEngine::ReceiptLine.find(line).slice_id
    end
  end
end
