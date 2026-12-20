require "minitest/autorun"
require_relative "../full_setup"

class Pilot01ReservationTest < Minitest::Test
  include FullSetup
  include BusinessEngine

  def setup
    boot_lab
    sql("15_count_evidence")
    sql("16_auth")
    @lab.run(9)
  end

  def teardown
    refresh_models
  end

  def test_reservation_over_available_is_rejected_without_side_effects
    first_line_id = @lab.results[9]["line_ids"].first

    # 추가 입고 10개 후 적치하여 현재고 100을 만든다.
    arrival = @lab.issue("ARRIVAL_REGISTER", {
      "request_key" => "PILOT01-ARR-KEY",
      "warehouse_id" => 1,
      "owner_id" => 1,
      "doc_no" => "PILOT01-ARR-DOC",
      "dock_location_id" => 1,
      "lines" => [{
        "inbound_line_id" => nil,
        "actual_product_id" => 1,
        "lot_id" => 1,
        "arrived_base_qty" => 10
      }]
    })
    arrival_line_id = arrival["line_ids"].first

    inspection = @lab.issue("INSPECTION_REGISTER", {
      "request_key" => "PILOT01-INSP-KEY",
      "warehouse_id" => 1,
      "owner_id" => 1,
      "lines" => [{
        "arrival_line_id" => arrival_line_id,
        "portion_no" => 1,
        "pass_qty" => 10,
        "fail_qty" => 0
      }]
    })
    inspection_id = inspection["line_ids"].first

    receipt = @lab.step(4,
                        arrival_line_id: arrival_line_id,
                        inspection_id: inspection_id,
                        confirmed_qty: 10,
                        request_key: "PILOT01-RCPT-KEY",
                        source_id: "PILOT01-RCPT-SRC")
    line = ReceiptLine.find(receipt["receipt_line_id"])

    task = @lab.task("PUTAWAY", line.id, [10], "P01-T", line.slice_id, 2)
    task_line_id = task["line_ids"].first
    @lab.step(8,
              task_line_id: task_line_id,
              move_qty: 10,
              request_key: "PILOT01-PUT-KEY",
              source_id: "PILOT01-PUT-SRC")

    # 1. 초기 상태
    assert_equal 100, StockSlice.sum(:on_hand_qty)
    assert_equal 0, StockCommitment.sum(:open_qty)
    assert_equal 100, available_qty

    # 2. 첫 주문 80개 예약
    @lab.step(10,
              outbound_line_id: first_line_id,
              reserve_qty: 80,
              request_key: "PILOT01-RSV-1",
              source_id: "PILOT01-RSV-1-SRC")
    assert_equal 100, StockSlice.sum(:on_hand_qty)
    assert_equal 80, StockCommitment.sum(:open_qty)
    assert_equal 20, available_qty
    assert_equal 80, StockCommitment.where(outbound_line_id: first_line_id).sum(:open_qty)

    # 3. 두 번째 주문 30개 요청은 가용재고 부족으로 거절
    second = @lab.issue("OUTBOUND_REGISTER", {
      "request_key" => "PILOT01-OUT-2",
      "warehouse_id" => 1,
      "owner_id" => 1,
      "ship_to_party_id" => 2,
      "ext_order_no" => "PILOT01-EXT-2",
      "split_no" => 1,
      "lines" => [{ "product_id" => 1, "request_qty" => 30 }]
    })
    second_line_id = second["line_ids"].first

    before = table_snapshot
    error = assert_raises(BusinessEngine::Error) do
      @lab.step(10,
                outbound_line_id: second_line_id,
                reserve_qty: 30,
                request_key: "PILOT01-RSV-2-REJECT",
                source_id: "PILOT01-RSV-2-REJECT-SRC")
    end
    assert_equal "AVAILABLE", error.message
    after = table_snapshot
    assert_equal before.keys, after.keys
    before.each_key do |table|
      assert_equal before[table], after[table], "table #{table} changed after rejection"
    end
    assert_equal 0, StockCommitment.where(outbound_line_id: second_line_id).sum(:open_qty)
    assert_equal 20, available_qty

    # 4. 다른 요청 키로 정확히 20개 예약
    @lab.step(10,
              outbound_line_id: second_line_id,
              reserve_qty: 20,
              request_key: "PILOT01-RSV-2-OK",
              source_id: "PILOT01-RSV-2-OK-SRC")
    assert_equal 100, StockSlice.sum(:on_hand_qty)
    assert_equal 100, StockCommitment.sum(:open_qty)
    assert_equal 20, StockCommitment.where(outbound_line_id: second_line_id).sum(:open_qty)
    assert_equal 0, available_qty
  end

  private

  def available_qty
    VAvailability.find_by!(warehouse_id: 1, owner_id: 1, product_id: 1).raw_available
  end

  def table_snapshot
    @db.tables.sort.each_with_object({}) do |table, snapshot|
      quoted = @db.quote_table_name(table)
      snapshot[table] = @db.select_rows("SELECT * FROM #{quoted} ORDER BY rowid")
    end
  end
end
