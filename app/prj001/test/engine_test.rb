require_relative "lab_schema"
require "minitest/autorun"
require_relative "../lib/business_engine"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")

class EngineTest < Minitest::Test
  include BusinessEngine
  CASES = YAML.safe_load_file(File.join(__dir__, "ex007.yml"))
  include LabSchema
  def setup
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    @db = ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_seed].each { |f| sql(f) }
  end
  def run_step(n, changes={})
    c = CASES.fetch(n)
    Executor.call(c["code"], c["input"].merge(changes.stringify_keys), authorize: ->(_,k){ k[:owner_id] == 1 })
  end
  def snapshot
    [CustodyMovement.where(to_location_id: 1).sum(:qty)-CustodyMovement.where(from_location_id: 1).sum(:qty),
     StockSlice.find(1).on_hand_qty,StockSlice.find(2).on_hand_qty,
     @db.select_value("select raw_available from v_availability"),WorkEvent.count,VStockLedger.count,
     WarehouseTaskLine.sum(:completed_qty)]
  end
  def bridge
    run_step(4)
    sql("04_bridge")
  end
  def reject_step(reason, n=4, **changes)
    before = dump_rows
    assert_equal reason, assert_raises(Error){ run_step(n,changes) }.message
    assert_equal before, dump_rows
  end
  def dump_rows
    @db.tables.sort.to_h { |t| [t,@db.select_rows("select * from #{@db.quote_table_name(t)} order by rowid")] }
  end
  def test_ex007
    [4,7,8].each do |n|
      sql("04_bridge") if n == 7
      result = run_step(n)
      assert_equal CASES[n]["expected"], snapshot
      assert_empty @db.select_rows("select * from v_invariant_errors")
      assert_equal result, JSON.parse(CommandReceipt.find_by!(request_key: CASES[n]["input"]["request_key"]).result_data)
      assert_equal [1,1, n==4 ? 2 : 3], [Receipt.count,ReceiptLine.count,CustodyMovement.count]
      assert_equal({7=>"IN_PROGRESS",8=>"DONE"}[n],WarehouseTask.first.status) unless n==4
      puts "STEP %02d %s" % [n,snapshot.map(&:to_i).inspect]
    end
    assert_equal [90,-60,60,-30,30], StockLedger.order(:event_id,:leg_no).pluck(:on_hand_delta)
    assert_equal 3, CommandReceipt.count
  end
  def test_retry
    r=run_step(4)
    before=dump_rows
    assert_equal r,run_step(4,confirmed_qty:"90.000")
    assert_equal before,dump_rows
    reject_step("REQUEST_CONFLICT",confirmed_qty:80)
    reject_step("DUPLICATE_EVENT",request_key:"Other")
    reject_step("EVENT_CONFLICT",request_key:"Other",confirmed_qty:80)
  end
  def test_precision
    reject_step("QTY",confirmed_qty:0)
    reject_step("PRECISION",confirmed_qty:"0.0001")
    reject_step("FIELDS",sql:"bad")
  end
  def test_split
    run_step(4,confirmed_qty:"30.125")
    reject_step("PASS_LIMIT",request_key:"b",source_id:"t",confirmed_qty:60)
    run_step(4,request_key:"b",source_id:"t",confirmed_qty:"59.875")
    assert_equal 90,StockSlice.find(1).on_hand_qty
  end
  def test_pass
    reject_step("PASS_LIMIT",confirmed_qty:100)
    Inspection.update_all(status:"VOID")
    reject_step("INACTIVE")
  end
  def test_custody
    CustodyMovement.update_all(qty:80)
    reject_step("CUSTODY")
  end
  def test_closed
    BePeriod.update_all(status:"CLOSED")
    reject_step("CLOSED")
  end
  def test_permission
    assert_raises(Error){ Executor.call(CASES[4]["code"],CASES[4]["input"],authorize: ->(*){false}) }
    assert_equal 0,CommandReceipt.count
  end
  def test_task
    bridge
    run_step(7)
    reject_step("TASK_LIMIT",8,move_qty:31)
    run_step(8)
    reject_step("TASK_STATUS",8,request_key:"b",source_id:"new")
  end
  def test_hold
    bridge
    StockHold.create!(hold_id:1,slice_id:1,hold_qty:31,hold_reason:"test")
    reject_step("FREE_QTY",7)
  end
  def test_new_slice
    StockSlice.where(slice_id:2).delete_all
    bridge
    run_step(7)
    assert_equal 60,StockSlice.find_by!(location_id:2).on_hand_qty
  end
  def test_fault
    [4,7].each do |n|
      bridge if n==7
      before=dump_rows
      @db.execute("CREATE TRIGGER stop_write BEFORE UPDATE ON stock_slice WHEN OLD.slice_id=#{n==4 ? 1 : 2} BEGIN SELECT RAISE(ABORT,'stop'); END")
      assert_raises(ActiveRecord::StatementInvalid){run_step(n)}
      assert_equal before,dump_rows
      @db.execute("DROP TRIGGER stop_write")
    end
  end
  def test_drift
    StockSlice.where(slice_id:1).update_all(on_hand_qty:1)
    reject_step("BALANCE")
  end
  def test_changed_plan
    path=File.join(__dir__,"../config/scenarios/receipt_confirm.yml")
    altered=File.binread(path).sub("POST_STOCK","INVALID")
    File.stub(:binread,altered){ reject_step("UNAPPROVED") }
  end
  def test_wrong_location
    bridge
    WarehouseTaskLine.update_all(to_location_id:3)
    reject_step("DESTINATION",7)
  end
  def test_wrong_basis
    before = dump_rows
    assert_raises(ActiveRecord::RecordNotFound){run_step(4,inspection_id:2)}
    assert_equal before,dump_rows
  end
  def prepare_order
    bridge
    run_step(7)
    run_step(8)
    sql("06_order")
  end

  def rights
    [StockSlice.find(2).on_hand_qty,StockCommitment.where(slice_id:nil).sum(:open_qty),
      StockSlice.find(2).allocated_qty,StockAvailCtrl.first.unalloc_reserved_qty,
      VAvailability.first.raw_available,WorkEvent.count,VStockLedger.count,VStockCommitmentTxn.count]
  end

  def test_ex007_rights
    prepare_order
    [10,11].each do |n|
      result=run_step(n)
      assert_equal CASES[n]["expected_rights"],rights
      puts "STEP #{n} #{rights.map(&:to_i).inspect}"
      assert_empty @db.select_rows("select * from v_invariant_errors")
      assert_equal result, run_step(n)
      assert_equal result["commitment_id"], VStockCommitmentTxn.where(event_id:result["event_id"]).order(:leg_no).last.commitment_id
    end
  end
  def test_refs
    r=run_step(4)
    line=ReceiptLine.find(r["receipt_line_id"])
    assert_equal r["event_id"], line.event_id
    assert_equal r["receipt_id"], line.receipt_id
    assert_equal line.receipt_line_id,CustodyMovement.find_by!(move_type:"ACCEPT").receipt_line_id
    assert_equal line.event_id,StockLedger.first.event_id
  end
  def test_partial
    prepare_order
    run_step(10,reserve_qty:50)
    run_step(10,reserve_qty:30,request_key:"extra",source_id:"add")
    run_step(11,allocate_qty:60)
    assert_equal [90,20,60,20,10,6,5,4],rights
    run_step(11,allocate_qty:20,request_key:"next",source_id:"second")
    assert_equal [90,0,80,0,10,7,5,6],rights
    assert_equal 2,StockCommitment.count
  end
  def test_limits
    prepare_order
    reject_step("POOL",11)
    reject_step("ORDER_LIMIT",10,reserve_qty:81)
    OutboundLine.update_all(request_qty:100)
    reject_step("AVAILABLE",10,reserve_qty:91)
    run_step(10)
    reject_step("NOT_STORAGE",11,slice_id:1)
    reject_step("POOL",11,allocate_qty:81)
  end
  def test_rollback_pair
    prepare_order
    run_step(10)
    @db.execute("CREATE TRIGGER stop_txn BEFORE INSERT ON stock_ledger WHEN NEW.leg_no=2 AND NEW.commitment_delta<>0 BEGIN SELECT RAISE(ABORT,'stop'); END")
    before=dump_rows
    assert_raises(ActiveRecord::StatementInvalid){ run_step(11) }
    assert_equal before,dump_rows
  end
  def invalid_plan(reason)
    p=Plan.load("RECEIPT_CONFIRM")
    yield p
    assert_equal reason,assert_raises(Error){Plan.compile("RECEIPT_CONFIRM",p)}.message
  end
  def test_compile
    invalid_plan("REFERENCE"){|p|p["steps"][1]["bind"]["command_id"]="line.receipt_line_id"}
    invalid_plan("TYPE"){|p|p["steps"][3]["bind"]["receipt_id"]="event.event_id"}
    invalid_plan("STEP_ID"){|p|p["steps"][1]["id"]="input"}
    invalid_plan("ORDER"){|p|p["steps"].pop}
    invalid_plan("PORTS"){|p|p["steps"][3]["bind"]["sql"]="input.x"}
    invalid_plan("TYPE"){|p|p["result"]["receipt_id"]="line.receipt_line_id"}
    invalid_plan("ORDER"){|p|p["steps"][1]["action"]="RAW_SQL"}
    invalid_plan("STEP_ID"){|p|p["steps"][2]["id"]="event"}
    assert_equal 0,CommandReceipt.count
  end
  def test_batch_resume
    bridge
    policy=->(*){true}
    items=[CASES[7]["input"],CASES[8]["input"].merge("move_qty"=>31)]
    assert_equal "TASK_LIMIT",assert_raises(Error){Executor.batch("PUTAWAY_EXECUTE",items,authorize:policy)}.message
    assert_equal CASES[7]["expected"],snapshot
    items[1]=CASES[8]["input"]
    assert_equal 2,Executor.batch("PUTAWAY_EXECUTE",items,authorize:policy).size
    assert_equal CASES[8]["expected"],snapshot
    assert_raises(Error){Executor.batch("PUTAWAY_EXECUTE",items*51,authorize:policy)}
  end
  def test_free_rule
    assert Rules.check!("FREE_QTY",on_hand:100,allocated:40,held:10,qty:50)
    assert_raises(Error){Rules.check!("FREE_QTY",on_hand:100,allocated:40,held:10,qty:51)}
  end
end
