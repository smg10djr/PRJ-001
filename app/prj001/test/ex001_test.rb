require_relative "picking_test"

class EngineTest
  def test_completed_drift
    start_pick
    pick
    WarehouseTaskLine.find(@tl).update!(completed_qty:49)
    no_change("PICK_COMPLETED_MISMATCH"){pick(17)}
  end
  def test_three_parts
    start_pick
    results=[20,25,35].each_with_index.map do |q,i|
      pick(13,pick_qty:q,request_key:"PART#{i}",source_id:"P#{i}")
    end
    assert_equal 1,results.map{|r|r["commitment_id"]}.uniq.length
    assert_equal 80,WarehouseTaskLine.find(@tl).completed_qty
    assert_equal 80,StockSlice.find(3).on_hand_qty
    assert_equal 10,VAvailability.first.raw_available
  end
  def test_rollback_second_pick_after_shipment
    start_pick
    first=pick
    ship_fixture(first["commitment_id"])
    hold_fixture
    before=dump_rows
    @db.execute("CREATE TRIGGER stop2 BEFORE UPDATE ON warehouse_task_line BEGIN SELECT RAISE(ABORT,'stop2'); END")
    assert_raises(ActiveRecord::StatementInvalid){pick(17)}
    assert_equal before,dump_rows
    @db.execute("DROP TRIGGER stop2")
    assert_equal first["commitment_id"],pick(17)["commitment_id"]
    assert_equal [10,50,0,50,80,30,5,5],check_step(17)
  end
end
