require_relative "ex001_test"
require_relative "ship_lab"

class ShippingTest < Minitest::Test
  include LabSchema
  include ShipLab

  def setup
    ActiveRecord::Base.establish_connection(adapter:"sqlite3",database:":memory:")
    @db=ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_masters 07_documents 10_shipping].each{|f|sql(f)}
    [ArrivalLine,Inspection].each(&:reset_column_information)
  end
  def teardown
    [ArrivalLine,Inspection].each(&:reset_column_information)
  end
  def snapshot
    @db.tables.sort.to_h{|t|[t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end
  def reject(reason)
    before=snapshot
    assert_equal reason,assert_raises(Error){yield}.message
    assert_equal before,snapshot
  end
  def test_complete
    exercise_ship
    assert_equal [2,2,3], [Shipment.count,ShipmentLine.count,ShipCheckUse.count]
    assert_equal [10,11,9],[WorkEvent.count,VStockLedger.count,VStockCommitmentTxn.count]
    assert_equal [0,0],StockSlice.find(3).values_at(:on_hand_qty,:allocated_qty)
    assert_equal 80,ShipmentLine.sum(:ship_qty)
    assert_equal({@ol => 80}, WarehouseReports.new(warehouse_id: 1, owner_id: 1).shipped_by_order_line)
    assert_empty WarehouseReports.new(warehouse_id: 2, owner_id: 1).shipped_by_order_line
    assert_empty WarehouseReports.new(warehouse_id: 1, owner_id: 2).shipped_by_order_line
    assert_equal 80,WarehouseTaskLine.find(@tl).completed_qty
    assert_equal [30,20,30],@uses.map(&:last)
    assert_equal @second,ship(19)
    assert_equal @first,ship(15)
    reject("ORDER_CLOSED"){ship(19,request_key:"next",source_id:"next")}
  end
  def test_checks
    prepare
    reject("PASS_SHORTAGE"){ship(15)}
    reject("NOT_PICKED"){inspect_out("wrong",1,0,@c1)}
    reject("CHECK_LIMIT"){inspect_out("large",51)}
    reject("CHECK_LIMIT"){inspect_out("zero",0)}
    q=inspect_out("mixed",29,21)
    assert_equal q,inspect_out("mixed",29,21)
    reject("PASS_SHORTAGE"){ship(15)}
    reject("CHECK_LIMIT"){inspect_out("repeat",1)}
    ship(15,ship_qty:29)
    assert_equal 21,StockCommitment.find(@c2).open_qty
    assert_equal 0,VCheckRemaining.find(q).remaining_qty
    reject("CHECK_LIMIT"){inspect_out("repeat",1)}
  end
  def test_duplicate
    prepare
    inspect_out("ok",50)
    ship(15)
    reject("REQUEST_CONFLICT"){ship(15,ship_qty:10)}
    reject("DUPLICATE_EVENT"){ship(15,request_key:"copy")}
    reject("EVENT_CONFLICT"){ship(15,request_key:"copy",ship_qty:1)}
    reject("PICKED_LIMIT"){ship(19)}
    reject("NOT_PICKED"){ship(19,commitment_id:@c1,ship_qty:1)}
  end
  def test_two_checks_rollback
    partial
    ["BEFORE INSERT ON ship_check_use WHEN NEW.check_id=#{@q2}",
     "BEFORE UPDATE ON stock_slice WHEN OLD.slice_id=3",
     "BEFORE UPDATE ON outbound_order",
     "BEFORE UPDATE ON command_receipt WHEN NEW.result_data IS NOT NULL"].each do |hook|
      before=snapshot
      @db.execute("CREATE TRIGGER fail5 #{hook} BEGIN SELECT RAISE(ABORT,'BE005'); END")
      e=assert_raises(ActiveRecord::StatementInvalid){ship(19)}
      assert_match(/BE005/,e.message)
      assert_equal before,snapshot
      @db.execute("DROP TRIGGER fail5")
    end
    ship(19)
    assert_equal 3,ShipCheckUse.count
    assert_equal 80,OutboundLine.find(@ol).issued_qty
  end
  def test_order_header_other_line
    prepare
    OutboundLine.create!(outbound_line_id:99,outbound_id:@ob["outbound_id"],line_no:2,warehouse_id:1,owner_id:1,product_id:1,request_qty:5)
    reject("SHIP_BASIS"){ship(15,outbound_line_id:99)}
    inspect_out("ok",50)
    ship(15)
    pick(17)
    inspect_out("ok2",30)
    ship(19)
    assert_equal "PARTIALLY_SHIPPED",OutboundOrder.find(@ob["outbound_id"]).status
  end
  def test_shipment_still_rejects_prior_ledger_drift
    prepare
    inspect_out("ok",50)
    prior=StockLedger.where(commitment_id:@c2)
    assert_equal 1,prior.count
    prior.update_all(on_hand_delta:49)
    reject("STAGE_DRIFT"){ship(15)}
    prior.update_all(on_hand_delta:50,commitment_delta:49)
    reject("CLAIM_HISTORY"){ship(15)}
    prior.update_all(commitment_delta:50)
    ship(15)
    assert_equal 20,StockCommitment.find(@c2).open_qty
  end

  def test_corrupt_issued
    prepare
    inspect_out("ok",50)
    OutboundLine.find(@ol).update!(issued_qty:1)
    reject("SHIP_TOTAL"){ship(15)}
  end
  def test_duplicate_check_part
    prepare
    reject("CHECK_LIMIT") do
      issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"split",
        lines:[{commitment_id:@c2,pass_qty:25,fail_qty:0},{commitment_id:@c2,pass_qty:26,fail_qty:0}]})
    end
    assert_equal 0,OutboundCheck.count
  end
end
