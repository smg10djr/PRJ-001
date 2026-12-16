require_relative "documents_test"
require_relative "pick_lab"
class EngineTest
  include PickLab
  def start_pick
    docs
    through_allocation
    new_pick
  end
  def test_ex007_picking
    docs
    results=exercise
    assert_equal [9,10,8], [WorkEvent.count,VStockLedger.count,VStockCommitmentTxn.count]
    results.zip([50,30]).each do |r,q|
      expected=[[@c1,-q],[r["commitment_id"],q]]
      assert_equal expected,StockLedger.where(event_id:r["event_id"]).order(:leg_no).pluck(:commitment_id,:on_hand_delta)
      assert_equal expected,VStockCommitmentTxn.where(event_id:r["event_id"]).order(:leg_no).pluck(:commitment_id,:qty_delta)
      assert_equal @tl,WorkEvent.find(r["event_id"]).task_line_id
    end
    assert_equal "DONE",WarehouseTaskLine.find(@tl).status
    assert_equal results.last,pick(17)
  end
  def test_duplicate_pick
    start_pick
    first=pick
    rows=dump_rows
    assert_equal first,pick
    assert_equal rows,dump_rows
    no_change("REQUEST_CONFLICT"){pick(13,pick_qty:49)}
    no_change("DUPLICATE_EVENT"){pick(13,request_key:"OTHER")}
    no_change("EVENT_CONFLICT"){pick(13,request_key:"OTHER",pick_qty:49)}
    no_change("TASK_LIMIT"){pick(17,pick_qty:31)}
  end
  def test_instruction_limit
    start_pick
    no_change("ASSIGNED_LIMIT"){task("PICK",@c1,[1],"TK2",2,3)}
    no_change("RECEIPT_LIMIT"){task("PUTAWAY",@receipt_ref,[1],"TP2",1,2)}
    assert_equal 5,WorkEvent.count
    assert_equal 5,VStockLedger.count
    no_change("DESTINATION"){task("PICK",@c1,[1],"TK3",2,1)}
  end
  def test_two_lines
    docs
    through_allocation
    no_change("ASSIGNED_LIMIT"){new_pick([50,31])}
    new_pick([50,30])
    pick
    assert_equal "DONE",WarehouseTaskLine.find(@tl).status
    assert_equal "IN_PROGRESS",WarehouseTask.find(@instruction["task_id"]).status
    pick(17,task_line_id:@instruction["line_ids"].last)
    assert_equal "DONE",WarehouseTask.find(@instruction["task_id"]).status
  end
  def test_faults
    start_pick
    ["BEFORE INSERT ON stock_ledger WHEN NEW.leg_no=2 AND NEW.commitment_delta<>0",
     "BEFORE UPDATE ON stock_slice WHEN OLD.slice_id=3",
     "BEFORE UPDATE ON command_receipt WHEN NEW.result_data IS NOT NULL"].each do |where|
      before=dump_rows
      @db.execute("CREATE TRIGGER inject #{where} BEGIN SELECT RAISE(ABORT,'fault4'); END")
      ex=assert_raises(ActiveRecord::StatementInvalid){pick}
      assert_match(/fault4/,ex.message)
      assert_equal before,dump_rows
      @db.execute("DROP TRIGGER inject")
    end
    pick
    assert_equal 50,WarehouseTaskLine.find(@tl).completed_qty
  end
  def test_missing_stage
    start_pick
    StockSlice.where(slice_id:3).delete_all
    result=pick
    s=StockSlice.find_by!(location_id:3)
    assert_equal s.id,StockCommitment.find(result["commitment_id"]).slice_id
    assert_equal [50,50,1],s.values_at(:on_hand_qty,:allocated_qty,:lot_id)
  end
  def test_task_guard
    start_pick
    StockCommitment.find(@c1).update!(open_qty:49)
    no_change("CLAIM_LIMIT"){pick}
    StockCommitment.find(@c1).update!(open_qty:80)
    WarehouseTaskLine.find(@tl).update!(to_location_id:2)
    no_change("DESTINATION"){pick}
    WarehouseTaskLine.find(@tl).update!(to_location_id:3,cancelled_qty:31)
    no_change("TASK_LIMIT"){pick}
  end
  def test_pick_compile
    p=Plan.load("PICK_EXECUTE")
    p["steps"].delete_at(2)
    assert_equal "ORDER",assert_raises(Error){Plan.compile("PICK_EXECUTE",p)}.message
    p=YAML.safe_load_file(File.join(__dir__,"../config/documents/pick_task_create.yml"))
    p["each"][0]["fields"]["commitment_id"]="item.receipt_line_id"
    assert_raises(Error){Documents.compile("PICK_TASK_CREATE",p)}
  end
  def test_pick_corrupt_history
    start_pick
    StockLedger.where(commitment_id:@c1).update_all(commitment_delta:79)
    no_change("CLAIM_HISTORY"){pick}
  end
  def test_in_progress_and_final
    start_pick
    pick
    assert_equal "IN_PROGRESS",WarehouseTaskLine.find(@tl).status
    assert_equal "IN_PROGRESS",WarehouseTask.find(@instruction["task_id"]).status
    no_change("ASSIGNED_LIMIT"){task("PICK",@c1,[1],"TK2",2,3)}
    pick(17)
    no_change("TASK_STATUS"){pick(17,source_id:"E07",request_key:"OTHER",pick_qty:1)}
  end
end
