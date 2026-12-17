require "minitest/autorun"
require_relative "full_setup"

class OutboundPolicyTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  DAY="2026-12-15"
  K={warehouse_id:1,owner_id:1,product_id:1}.freeze
  ALLOW=->(_,s){s==K}
  PARTIAL=->(s,id){s[:owner_id]==1 && id>0}
  def setup
    boot_lab
  end
  def teardown
    refresh_models
  end

  def snapshot
    @db.tables.sort.to_h{|t| [t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end
  def reject(reason)
    before=snapshot
    assert_equal reason,assert_raises(Error){yield}.message
    assert_equal before,snapshot
  end
  def clean
    %w[v_invariant_errors v_ship_errors v_inbound_errors v_restriction_errors].each do |view|
      assert_empty @db.select_rows("SELECT * FROM #{view}"),view
    end
    assert_empty @db.select_rows("PRAGMA foreign_key_check")
  end
  def order_id = @lab.results[9]["line_ids"].first
  def task_id = @lab.results[12]["line_ids"].first
  def claim_id = @lab.results[11]["commitment_id"]
  def free = BigDecimal(VAvailability.first.raw_available.to_s)
  def command(code,key,policy:nil,**params)
    input={request_key:key,source_id:key,effective_date:DAY,outbound_line_id:order_id}.merge(params)
    Executor.call(code,input,authorize:ALLOW,partial_policy:policy)
  end

  def receive_ten(lot)
    common={warehouse_id:1,owner_id:1}
    arrival=@lab.issue("ARRIVAL_REGISTER",common.merge(request_key:"ARX",doc_no:"ARX",dock_location_id:1,
      lines:[{inbound_line_id:nil,actual_product_id:1,lot_id:lot,arrived_base_qty:10}]))["line_ids"].first
    check=@lab.issue("INSPECTION_REGISTER",common.merge(request_key:"IX",
      lines:[{arrival_line_id:arrival,portion_no:1,pass_qty:10,fail_qty:0}]))["line_ids"].first
    receipt=@lab.issue("RECEIPT_CONFIRM",{request_key:"RX",source_id:"RX",effective_date:DAY,
      arrival_line_id:arrival,inspection_id:check,confirmed_qty:10})
    line=ReceiptLine.find(receipt["receipt_line_id"])
    task=@lab.task("PUTAWAY",line.id,[10],"EXTRA",line.slice_id,2)
    @lab.step(8,task_line_id:task["line_ids"].first,move_qty:10,request_key:"MX",source_id:"MX")
  end

  def test_ex8_01_no_lot_fallback
    @lab.run(9)
    Lot.create!(lot_id:2,product_id:1)
    receive_ten(2)
    assert_equal 100,free
    reject("LOT_UNSUPPORTED"){command("STOCK_RESERVE","L",reserve_qty:50,required_lot_id:2)}
    reject("LOT_UNSUPPORTED") do
      @lab.issue("OUTBOUND_REGISTER",{warehouse_id:1,owner_id:1,request_key:"L1",ext_order_no:"LOT",
        ship_to_party_id:2,split_no:1,lines:[{product_id:1,request_qty:50,lot_id:2}]})
    end
  end

  def test_ex8_02_full_partial_and_retry
    @lab.run(9)
    OutboundLine.find(order_id).update!(request_qty:100)
    @lab.issue("STOCK_HOLD",{request_key:"H",source_id:"H",effective_date:DAY,slice_id:2,hold_qty:20,hold_reason:"REVIEW"})
    assert_equal 70,free
    reject("AVAILABLE"){command("STOCK_RESERVE","R",reserve_qty:100)}
    reject("FIELDS"){command("STOCK_RESERVE","R",reserve_qty:100,partial:true)}
    reject("ORDER_LIMIT"){command("STOCK_RESERVE","R",reserve_qty:101,policy:PARTIAL)}
    result=command("STOCK_RESERVE","R",reserve_qty:100,policy:PARTIAL)
    assert_equal ["70.0","30.0"],result.values_at("reserved_qty","short_qty")
    assert_equal [70,0,0],[StockCommitment.sum(:open_qty),free,OutboundLine.first.cancelled_qty]
    before=snapshot
    assert_equal result,command("STOCK_RESERVE","R",reserve_qty:100,policy:PARTIAL)
    assert_equal before,snapshot
    reject("AVAILABLE"){command("STOCK_RESERVE","R2",reserve_qty:30,policy:PARTIAL)}
    clean
  end

  def pick(q)
    @lab.step(13,task_line_id:task_id,pick_qty:q)
  end
  def shortage
    command("PICK_SHORTAGE","S",task_line_id:task_id,short_qty:10)
  end
  def test_ex8_03_wait
    @lab.run(12)
    pick(70)
    result=shortage
    assert_equal "AWAITING_DECISION",result["state"]
    assert_equal [70,10,0,0,10],[StockCommitment.sum(:open_qty),StockHold.sum(:hold_qty),free,
      OutboundLine.first.cancelled_qty,WarehouseTaskLine.find(task_id).cancelled_qty]
    assert_equal result,shortage
    reject("CLAIM_LIMIT"){command("PICK_SHORTAGE","S2",task_line_id:task_id,short_qty:10)}
    reject("ORDER_LIMIT"){command("STOCK_RESERVE","over",reserve_qty:11)}
    clean
  end
  def test_ex8_03_reallocate_and_finish
    @lab.run(5)
    Location.create!(warehouse_id:1,location_id:4,location_type:"STORAGE",allocatable:"Y")
    line=@lab.results[4]["receipt_line_id"]
    t1=@lab.task("PUTAWAY",line,[80],"TP1",1,2)
    t2=@lab.task("PUTAWAY",line,[10],"TP2",1,4)
    @lab.step(7,task_line_id:t1["line_ids"].first,move_qty:80)
    @lab.step(8,task_line_id:t2["line_ids"].first,move_qty:10)
    other=StockSlice.find_by!(location_id:4)
    (9..12).each{|n| @lab.results[n]=@lab.execute_step(n)}
    pick(70)
    r=shortage
    assert_equal ["REALLOCATED",other.id],r.values_at("state","slice_id")
    assert_equal [70,10,10,0],[StockSlice.find(3).on_hand_qty,other.reload.allocated_qty,StockHold.sum(:hold_qty),free]
    t=@lab.task("PICK",r["commitment_id"],[10],"TP3",other.id,3)
    @lab.step(17,task_line_id:t["line_ids"].first,pick_qty:10)
    assert_equal 80,StockSlice.find(3).on_hand_qty
    clean
  end

  def test_ex8_04_remainder_and_finality
    @lab.run(12)
    @lab.results[13]=pick(30)
    @lab.issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"Q",
      lines:[{commitment_id:@lab.results[13]["commitment_id"],pass_qty:30,fail_qty:0}]})
    @lab.execute_step(15)
    hand=StockSlice.sum(:on_hand_qty)
    reject("CANCEL_LIMIT"){command("OUTBOUND_CANCEL","C",cancel_qty:80)}
    r=command("OUTBOUND_CANCEL","C",cancel_qty:50)
    assert_equal [30,50],OutboundLine.find(order_id).values_at(:issued_qty,:cancelled_qty)
    assert_equal [0,50,hand,60],[StockCommitment.sum(:open_qty),WarehouseTaskLine.find(task_id).cancelled_qty,StockSlice.sum(:on_hand_qty),free]
    assert_equal r,command("OUTBOUND_CANCEL","C",cancel_qty:50)
    reject("ORDER_CLOSED"){command("OUTBOUND_CANCEL","X",cancel_qty:30)}
    clean
  end
  def test_ex8_04_return_and_void_checks
    @lab.run(14)
    reject("RETURN_REQUIRED"){command("OUTBOUND_CANCEL","C",cancel_qty:80)}
    params={commitment_id:@lab.results[13]["commitment_id"],slice_id:2,return_qty:50}
    r=command("PICK_RETURN","BACK",**params)
    assert_equal r,command("PICK_RETURN","BACK",**params)
    assert_equal "CANCELLED",OutboundCheck.first.status
    assert_equal [90,0,80,10],[StockSlice.find(2).on_hand_qty,StockSlice.find(3).on_hand_qty,StockCommitment.sum(:open_qty),free]
    assert_equal [-50,50],StockLedger.where(event_id:r["event_id"]).order(:leg_no).pluck(:on_hand_delta)
    task=@lab.task("PICK",claim_id,[50],"AGAIN",2,3)
    @lab.step(17,task_line_id:task["line_ids"].first,pick_qty:50)
    reject("PASS_SHORTAGE"){@lab.execute_step(15)}
    clean
  end
  def test_used_check_not_voided
    @lab.run(15)
    command("PICK_RETURN","BACK",commitment_id:@lab.results[13]["commitment_id"],slice_id:2,return_qty:20)
    assert_equal [30,0,"ACTIVE"],VCheckRemaining.first.values_at(:used_qty,:remaining_qty,:status)
    clean
  end
  def test_release_allocation_and_reservation
    @lab.run(11)
    command("STOCK_DEALLOCATE","D",commitment_id:claim_id,release_qty:30)
    assert_equal [30,50,10],[StockAvailCtrl.first.unalloc_reserved_qty,StockSlice.find(2).allocated_qty,free]
    command("STOCK_UNRESERVE","U",release_qty:30)
    assert_equal [0,50,40],[StockAvailCtrl.first.unalloc_reserved_qty,StockSlice.find(2).allocated_qty,free]
    clean
  end
  def test_ex8_05_hold
    @lab.run(9)
    receive_ten(1)
    command("STOCK_RESERVE","R",reserve_qty:30)
    command("STOCK_ALLOCATE","A",slice_id:2,allocate_qty:30)
    h=@lab.issue("STOCK_HOLD",{request_key:"H",source_id:"H",effective_date:DAY,slice_id:2,hold_qty:20,hold_reason:"REVIEW"})
    assert_equal 50,free
    params={request_key:"U",source_id:"U",effective_date:DAY,hold_id:h["hold_id"]}
    @lab.issue("RELEASE_HOLD",params)
    assert_equal 70,free
    reject("ALREADY_RELEASED"){@lab.issue("RELEASE_HOLD",params.merge(request_key:"U2",source_id:"U2"))}
    clean
  end
  def test_non_available_and_unallocated
    @lab.run(9)
    StockSlice.find(2).update!(stock_status:"QUARANTINE")
    assert_equal 0,free
    reject("AVAILABLE"){command("STOCK_RESERVE","RX",reserve_qty:1)}
    StockSlice.find(2).update!(stock_status:"AVAILABLE")
    command("STOCK_RESERVE","RX",reserve_qty:80)
    reject("AVAILABLE") do
      @lab.issue("STOCK_HOLD",{request_key:"HH",source_id:"HH",effective_date:DAY,slice_id:2,hold_qty:11,hold_reason:"TEST"})
    end
    assert_equal 10,free
    clean
  end

  def test_rollback_and_closed_day
    @lab.run(12)
    pick(70)
    reject("TASK_ASSIGNED"){command("STOCK_DEALLOCATE","D",commitment_id:claim_id,release_qty:10)}
    hook=->(*args){raise Error,"FAULT" if args.last[:sql].include?('INSERT INTO "stock_hold"')}
    reject("FAULT"){ActiveSupport::Notifications.subscribed(hook,"sql.active_record"){shortage}}
    BePeriod.update_all(status:"CLOSED")
    reject("CLOSED"){shortage}
    BePeriod.update_all(status:"OPEN")
    assert_equal "AWAITING_DECISION",shortage["state"]
  end

  def test_fractional_shortage_and_cancel
    @lab.run(12)
    pick("79.875")
    r=command("PICK_SHORTAGE","F",task_line_id:task_id,short_qty:"0.125")
    assert_equal "0.125",r["short_qty"]
    reject("COUNT_REQUIRED"){command("PICK_RETURN","unsafe",commitment_id:StockCommitment.find_by!(commitment_stage:"PICKED").id,slice_id:2,return_qty:"79.875")}
    assert_equal 0,free
    count_stock(r["hold_id"],"10",key:"FCNT")
    command("PICK_RETURN","FR",commitment_id:StockCommitment.find_by!(commitment_stage:"PICKED").id,
      slice_id:2,return_qty:"79.875")
    command("OUTBOUND_CANCEL","FC",cancel_qty:80)
    assert_equal BigDecimal("89.875"),free
    clean
  end
  def test_decimal_check_boundary
    @lab.run(9)
    OutboundLine.find(order_id).update!(request_qty:"0.3")
    command("STOCK_RESERVE","DR",reserve_qty:"0.3")
    c=command("STOCK_ALLOCATE","DA",slice_id:2,allocate_qty:"0.3")
    t=@lab.task("PICK",c["commitment_id"],["0.3"],"DP",2,3)
    picked=@lab.step(13,task_line_id:t["line_ids"].first,pick_qty:"0.1")["commitment_id"]
    @lab.issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"DQ",
      lines:[{commitment_id:picked,pass_qty:"0.1",fail_qty:0}]})
    command("SHIP_CONFIRM","DS",commitment_id:picked,ship_qty:"0.1")
    command("OUTBOUND_CANCEL","DC",cancel_qty:"0.2")
    line=WarehouseTaskLine.find(t["line_ids"].first)
    pair=[BigDecimal("0.1"),BigDecimal("0.2")]
    assert_equal pair,line.values_at(:completed_qty,:cancelled_qty)
    assert_equal pair,OutboundLine.find(order_id).values_at(:issued_qty,:cancelled_qty)
    before=snapshot
    # Direct SQL probes exercise both CHECKs independently of the engine guards.
    err=assert_raises(ActiveRecord::StatementInvalid) do
      @db.execute("UPDATE outbound_line SET cancelled_qty=0.201 WHERE outbound_line_id=#{order_id}")
    end
    assert_match(/CHECK constraint failed/i,err.message)
    err=assert_raises(ActiveRecord::StatementInvalid) do
      @db.execute("UPDATE warehouse_task_line SET cancelled_qty=0.201 WHERE task_line_id=#{line.id}")
    end
    assert_match(/CHECK constraint failed/i,err.message)
    assert_equal before,snapshot
    clean
  end

  def test_cancel_open_and_allocated_together
    @lab.run(10)
    command("STOCK_ALLOCATE","A",slice_id:2,allocate_qty:30)
    reject("DENIED") do
      Executor.call("OUTBOUND_CANCEL",{request_key:"C",source_id:"C",effective_date:DAY,
        outbound_line_id:order_id,cancel_qty:80},authorize:->(*){false})
    end
    command("OUTBOUND_CANCEL","C",cancel_qty:80)
    assert_equal [90,0,0,80],[free,StockAvailCtrl.first.unalloc_reserved_qty,StockSlice.find(2).allocated_qty,OutboundLine.first.cancelled_qty]
    clean
  end

  def test_return_rolls_back_voided_checks
    @lab.run(14)
    hook=->(*args){raise Error,"FAULT" if args.last[:sql].include?('INSERT INTO "stock_ledger"')}
    reject("FAULT") do
      ActiveSupport::Notifications.subscribed(hook,"sql.active_record") do
        command("PICK_RETURN","BACK",commitment_id:@lab.results[13]["commitment_id"],slice_id:2,return_qty:50)
      end
    end
    assert_equal "ACTIVE",OutboundCheck.first.status
  end

  def test_ex8_03a_block_existing_pick_and_general_release
    @lab.run(11)
    a,b=@lab.task("PICK",claim_id,[70,10],"split",2,3)["line_ids"]
    @lab.step(13,task_line_id:a,pick_qty:60)
    h=command("PICK_SHORTAGE","s",task_line_id:a,short_qty:10)
    assert_equal 0,free
    reject("COUNT_REQUIRED"){@lab.step(17,task_line_id:b,pick_qty:10)}
    reject("COUNT_REQUIRED"){command("STOCK_ALLOCATE","blocked",slice_id:2,allocate_qty:1)}
    reject("COUNT_REQUIRED"){@lab.issue("RELEASE_HOLD",{request_key:"unsafe",source_id:"unsafe",effective_date:DAY,hold_id:h["hold_id"]})}
    clean
  end


  MANAGER=->(code,scope,input){7 if scope==K && input["evidence_id"]==19}
  def count_stock(id,qty,key:"COUNT",approval:MANAGER)
    Executor.call("SHORTAGE_COUNT",{request_key:key,source_id:key,effective_date:DAY,
      hold_id:id,evidence_id:19,counted_qty:qty},authorize:ALLOW,approval:approval)
  end

  def test_ex8_03b_loss
    @lab.run(12)
    pick(70)
    id=shortage["hold_id"]
    reject("MANAGER_REQUIRED"){count_stock(id,10,approval:nil)}
    reject("COUNT_VARIANCE"){count_stock(id,9)}
    hook=->(*args){raise Error,"FAULT" if args.last[:sql].include?('INSERT INTO "stock_ledger"')}
    reject("FAULT"){ActiveSupport::Notifications.subscribed(hook,"sql.active_record"){count_stock(id,10)}}
    r=count_stock(id,10)
    assert_equal r,count_stock(id,10)
    assert_equal [10,10,1],[free,StockSlice.find(2).on_hand_qty,WorkEvent.where(event_type:"ADJUST_OUT").count]
    reject("NOT_OPEN_SHORTAGE"){count_stock(id,10,key:"twice")}
    clean
  end

  def test_ex8_03b_found
    @lab.run(12)
    pick(70)
    count_stock(shortage["hold_id"],20)
    assert_equal [20,0],[free,WorkEvent.where(event_type:"ADJUST_OUT").count]
    clean
  end


  def failed_check(q)
    @lab.run(13)
    @picked=@lab.results[13]["commitment_id"]
    @check=@lab.issue("OUTBOUND_CHECK",{request_key:"qc",warehouse_id:1,owner_id:1,
      lines:[{commitment_id:@picked,pass_qty:50-q,fail_qty:q}]})["line_ids"].first
    command("SHIP_CONFIRM","good",commitment_id:@picked,ship_qty:50-q) if q<50
  end

  def dispose(action,q,approval:MANAGER)
    Executor.call("CHECK_DISPOSE",{request_key:action,source_id:action,effective_date:DAY,
      outbound_line_id:order_id,check_id:@check,evidence_id:19,disposition:action,dispose_qty:q},
      authorize:ALLOW,approval:approval)
  end

  def test_ex8_04b_mixed
    failed_check(5)
    reject("PASS_SHORTAGE"){command("SHIP_CONFIRM","bad",commitment_id:@picked,ship_qty:1)}
    reject("MANAGER_REQUIRED"){dispose("PASS",5,approval:nil)}
    reject("FAIL_LIMIT"){dispose("PASS",6)}
    assert_equal dispose("PASS",5),dispose("PASS",5)
    command("SHIP_CONFIRM","again",commitment_id:@picked,ship_qty:5)
    assert_equal [45,5],ShipmentLine.order(:shipment_id).pluck(:ship_qty)
    clean
  end

  def test_ex8_04b_all_failed
    failed_check(50)
    assert_equal [10,50],[free,VCheckRemaining.find(@check).fail_qty]
    dispose("DAMAGE",20)
    dispose("WRONG_PICK",20)
    @evidence={}; count_evidence(31,qty:"10")
    missing(10)
    assert_equal [30,20,80,0,0],[free,StockSlice.find_by!(stock_status:"DAMAGED").on_hand_qty,
      StockSlice.sum(:on_hand_qty),StockCommitment.find(@picked).open_qty,VCheckRemaining.find(@check).fail_qty]
    reject("FAIL_LIMIT"){dispose("PASS",1)}
    clean
  end


  def partial_return(split)
    @lab.run(13)
    picked=@lab.results[13]["commitment_id"]
    @lab.issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"checks",
      lines:split.map{|q| {commitment_id:picked,pass_qty:q,fail_qty:0}}})
    @lab.execute_step(15)
    params={commitment_id:picked,slice_id:2,return_qty:5}
    r=command("PICK_RETURN","back",**params)
    assert_equal r,command("PICK_RETURN","back",**params)
    assert_equal [15,30,15,45],[VCheckRemaining.sum(:remaining_qty),ShipCheckUse.sum(:use_qty),
      StockSlice.find(3).on_hand_qty,StockSlice.find(2).on_hand_qty]
    reject("RETURN_LIMIT"){command("PICK_RETURN","over",**params.merge(return_qty:16))}
    command("SHIP_CONFIRM","rest",commitment_id:picked,ship_qty:15)
    clean
  end
  def test_ex8_04a_one = partial_return([50])
  def test_ex8_04a_two = partial_return([30,20])

  def test_ex8_04c
    @lab.run(13)
    r=command("PICK_TASK_CANCEL","tc",task_line_id:task_id,cancel_qty:10)
    assert_equal r,command("PICK_TASK_CANCEL","tc",task_line_id:task_id,cancel_qty:10)
    assert_equal [10,0,80,90],[WarehouseTaskLine.find(task_id).cancelled_qty,OutboundLine.first.cancelled_qty,
      StockCommitment.sum(:open_qty),StockSlice.sum(:on_hand_qty)]
    reject("CANCEL_LIMIT"){command("PICK_TASK_CANCEL","too",task_line_id:task_id,cancel_qty:21)}
    command("STOCK_DEALLOCATE","da",commitment_id:claim_id,release_qty:10)
    command("STOCK_UNRESERVE","ur",release_qty:10)
    command("OUTBOUND_CANCEL","reduce",cancel_qty:10)
    assert_equal [10,10,70],[WarehouseTaskLine.find(task_id).cancelled_qty,
      OutboundLine.first.cancelled_qty,StockCommitment.sum(:open_qty)]
    @lab.step(17,task_line_id:task_id,pick_qty:20)
    clean
  end

  def test_failed_return
    failed_check(5)
    reject("FAIL_QUARANTINE"){command("PICK_RETURN","back",commitment_id:@picked,slice_id:2,return_qty:1)}
    dispose("PASS",5)
    command("PICK_RETURN","back",commitment_id:@picked,slice_id:2,return_qty:5)
    clean
  end


  def test_ex8_03c_partial_reservation
    @lab.run(9)
    hold=@lab.issue("STOCK_HOLD",{request_key:"h",source_id:"h",effective_date:DAY,slice_id:2,hold_qty:20,hold_reason:"QA"})
    result=command("STOCK_RESERVE","partial",reserve_qty:80,policy:PARTIAL)
    row=VShortageStatus.find(result["case_id"])
    assert_equal [10,"RESERVE_SHORT"],row.values_at(:unresolved_qty,:reason)
    r=command("SHORTAGE_ASSIGN","owner",case_id:row.case_id,assignee_id:7)
    assert_equal r,command("SHORTAGE_ASSIGN","owner",case_id:row.case_id,assignee_id:7)
    @lab.issue("RELEASE_HOLD",{request_key:"rel",source_id:"rel",effective_date:DAY,hold_id:hold["hold_id"]})
    secure=command("STOCK_RESERVE","more",reserve_qty:10)
    assert_equal [7,0,secure["event_id"]],row.reload.values_at(:assignee_id,:unresolved_qty,:coverage_event_id)
    assert_equal result,command("STOCK_RESERVE","partial",reserve_qty:80,policy:PARTIAL)
    assert_equal "10.0",result["short_qty"]
    reject("CASE_CLOSED"){command("SHORTAGE_ASSIGN","again",case_id:row.case_id,assignee_id:8)}
    assert_equal 3,ShortageEntry.count
    clean
  end

  def test_count_and_order_shortage_close_independently
    @lab.run(12)
    pick(70)
    r=shortage
    row=VShortageStatus.find(r["case_id"])
    assert_equal [10,1,2],row.values_at(:unresolved_qty,:investigation_open,:location_id)
    command("OUTBOUND_CANCEL","cut",cancel_qty:10)
    assert_equal [0,1],row.reload.values_at(:unresolved_qty,:investigation_open)
    count_stock(r["hold_id"],10)
    assert_equal 0,row.reload.investigation_open
    refute_nil row.count_event_id
    clean
  end

  def test_second_order_deficit_and_count
    @lab.run(12)
    pick(70)
    other=@lab.issue("OUTBOUND_REGISTER",{request_key:"other",warehouse_id:1,owner_id:1,
      ship_to_party_id:2,ext_order_no:"other",split_no:1,lines:[{product_id:1,request_qty:10}]})["line_ids"].first
    command("STOCK_RESERVE","otherR",outbound_line_id:other,reserve_qty:10)
    r=shortage
    assert_equal [-10,"10.0"],[free,r["reservation_deficit"]]
    reject("COUNT_REQUIRED"){command("STOCK_ALLOCATE","otherA",outbound_line_id:other,slice_id:2,allocate_qty:10)}
    count_stock(r["hold_id"],10)
    command("STOCK_ALLOCATE","otherA",outbound_line_id:other,slice_id:2,allocate_qty:10)
    assert_equal 0,free
    clean
  end


  def test_fractional_disposal_and_return
    @lab.run(13)
    @picked=@lab.results[13]["commitment_id"]
    @check=@lab.issue("OUTBOUND_CHECK",{request_key:"decimal",warehouse_id:1,owner_id:1,
      lines:[{commitment_id:@picked,pass_qty:"49.7",fail_qty:"0.3"}]})["line_ids"].first
    dispose("PASS","0.1")
    dispose("DAMAGE","0.2")
    command("SHIP_CONFIRM","fraction",commitment_id:@picked,ship_qty:"49.7")
    command("PICK_RETURN","rest",commitment_id:@picked,slice_id:2,return_qty:"0.1")
    assert_equal [0,0],VCheckRemaining.find(@check).values_at(:remaining_qty,:fail_qty)
    clean
  end

  def test_dispose_rolls_back_if_journal_fails
    failed_check(50)
    hook=->(*args){raise Error,"FAULT" if args.last[:sql].include?('INSERT INTO "stock_ledger"')}
    reject("FAULT"){ActiveSupport::Notifications.subscribed(hook,"sql.active_record"){dispose("DAMAGE",50)}}
    dispose("DAMAGE",50)
    assert_equal 50,VShortageStatus.first.unresolved_qty
    clean
  end

  def test_deficit_reassignment
    @lab.run(11)
    a,b=@lab.task("PICK",claim_id,[70,10],"split",2,3)["line_ids"]
    @lab.step(13,task_line_id:a,pick_qty:60)
    r=command("PICK_SHORTAGE","s",task_line_id:a,short_qty:10)
    assert_equal [[claim_id,10]],@db.select_rows("SELECT commitment_id,open_qty FROM v_reassignment")
    command("PICK_TASK_CANCEL","drop",task_line_id:b,cancel_qty:10)
    command("STOCK_DEALLOCATE","dealloc",commitment_id:claim_id,release_qty:10)
    assert_equal(-10,free)
    count_stock(r["hold_id"],20)
    assert_equal 10,free
    assert_empty @db.select_rows("SELECT * FROM v_reassignment")
    clean
  end

  # ---- P06-A / ADR-DEV-009 R02 (B plan): no putaway into a slice under pick-shortage count control ----
  # Receipt of 10 into the dock (not the counted slice); returns the receipt line.
  def receipt_ten(tag,lot:1)
    common={warehouse_id:1,owner_id:1}
    arrival=@lab.issue("ARRIVAL_REGISTER",common.merge(request_key:"AR#{tag}",doc_no:"AR#{tag}",dock_location_id:1,
      lines:[{inbound_line_id:nil,actual_product_id:1,lot_id:lot,arrived_base_qty:10}]))["line_ids"].first
    check=@lab.issue("INSPECTION_REGISTER",common.merge(request_key:"IN#{tag}",
      lines:[{arrival_line_id:arrival,portion_no:1,pass_qty:10,fail_qty:0}]))["line_ids"].first
    receipt=@lab.issue("RECEIPT_CONFIRM",{request_key:"RC#{tag}",source_id:"RC#{tag}",effective_date:DAY,
      arrival_line_id:arrival,inspection_id:check,confirmed_qty:10})
    ReceiptLine.find(receipt["receipt_line_id"])
  end
  def putaway_task(line,amounts,tag,locations)
    lines=amounts.each_with_index.map{|a,i|{"receipt_line_id"=>line.id,"from_slice_id"=>line.slice_id,
      "to_location_id"=>locations[i],"request_qty"=>a}}
    @lab.issue("PUTAWAY_TASK_CREATE",{request_key:tag,warehouse_id:1,owner_id:1,assigned_user_id:1,task_no:tag,lines:lines})
  end
  def run_putaway(task_line,qty,tag)
    @lab.step(8,task_line_id:task_line,move_qty:qty,request_key:tag,source_id:tag)
  end
  def under_count
    @lab.run(12)
    pick(70)
    shortage    # S2: book 20, hold 10, available 0
  end

  def test_ex8_11a_reject_instruction_to_counted_slice
    r=under_count
    line=receipt_ten("A")
    assert_equal [20,10,0],[StockSlice.find(2).on_hand_qty,StockHold.find(r["hold_id"]).hold_qty,free]
    losses=WorkEvent.where(event_type:"ADJUST_OUT").count
    reject("COUNT_REQUIRED"){putaway_task(line,[10],"TA",[2])}
    reject("COUNT_REQUIRED"){putaway_task(line,[10],"TA",[2])}   # resend while blocked: still no change
    assert_equal [20,10,0,losses],[StockSlice.find(2).on_hand_qty,StockHold.find(r["hold_id"]).hold_qty,free,
      WorkEvent.where(event_type:"ADJUST_OUT").count]
    assert_equal 0,WarehouseTask.where(task_no:"TA").count
    clean
  end

  def test_ex8_11b_issued_task_rejected_at_execution_then_ok_after_count
    @lab.run(12)
    pick(70)
    line=receipt_ten("B")
    tl=putaway_task(line,[10],"TB",[2])["line_ids"].first   # issued before the block
    r=shortage
    reject("COUNT_REQUIRED"){run_putaway(tl,10,"MB")}
    assert_equal [20,0],[StockSlice.find(2).on_hand_qty,free]
    count_stock(r["hold_id"],20)                            # normal count of 20 closes the block
    first=run_putaway(tl,10,"MB")
    assert_equal [30,0],[StockSlice.find(2).on_hand_qty,WorkEvent.where(event_type:"ADJUST_OUT").count]
    before=snapshot
    assert_equal first,run_putaway(tl,10,"MB")              # resend keeps the old response
    assert_equal before,snapshot
    assert_equal 30,StockSlice.find(2).on_hand_qty
    clean
  end

  def test_ex8_11c_other_slices_allowed_and_multi_line_rolls_back
    under_count
    Location.create!(warehouse_id:1,location_id:4,location_type:"STORAGE",allocatable:"Y")
    Lot.create!(lot_id:2,product_id:1)
    # separate LOT at the same location: a different slice, allowed
    other_lot=receipt_ten("C1",lot:2)
    run_putaway(putaway_task(other_lot,[10],"TC1",[2])["line_ids"].first,10,"MC1")
    assert_equal [10,20],[StockSlice.where(location_id:2,lot_id:2).sum(:on_hand_qty),StockSlice.find(2).on_hand_qty]
    # normal new slice at another location, allowed
    plain=receipt_ten("C2")
    run_putaway(putaway_task(plain,[10],"TC2",[4])["line_ids"].first,10,"MC2")
    assert_equal 10,StockSlice.where(location_id:4).sum(:on_hand_qty)
    # one blocked line rejects the whole multi-line instruction
    mixed=receipt_ten("C3")
    reject("COUNT_REQUIRED"){putaway_task(mixed,[5,5],"TC3",[4,2])}
    clean
  end

  # ---- P06-B / ADR-DEV-009 R04 (C plan): MISSING needs verified count evidence, consumed exactly once ----
  # The evidence source is a test double for the server-side `evidence:` callback. No persistent evidence
  # store exists in the schema yet (separate design); these tests do NOT prove a real count-system linkage.
  APPROVER=->(code,scope,input){7 if scope==K && input["approver_id"]==7}
  def missing_check(shipped: false)
    @lab.run(13)
    @picked=@lab.results[13]["commitment_id"]
    @check=@lab.issue("OUTBOUND_CHECK",{request_key:"qc",warehouse_id:1,owner_id:1,
      lines:[{commitment_id:@picked,pass_qty:45,fail_qty:5}]})["line_ids"].first
    command("SHIP_CONFIRM","good",commitment_id:@picked,ship_qty:45) if shipped
    @evidence={}
  end
  # Count evidence as the server would assemble it from its own count record, bound to the failed check.
  def count_evidence(id=31,**over)
    @evidence[id]={evidence_id:id,kind:"COUNT",status:"APPROVED",warehouse_id:1,owner_id:1,product_id:1,
      lot_id:1,location_id:3,slice_id:3,outbound_line_id:order_id,commitment_id:@picked,check_id:@check,
      qty:"5",approver_id:7,ledger_mark:StockLedger.where(slice_id:3).maximum(:event_id)}.merge(over)
  end
  def missing(q,id=31,key:"M#{id}",approval:APPROVER,source: :server)
    source=->(eid,scope){@evidence[eid]} if source==:server
    Executor.call("CHECK_DISPOSE",{request_key:key,source_id:key,effective_date:DAY,outbound_line_id:order_id,
      check_id:@check,evidence_id:id,disposition:"MISSING",dispose_qty:q},
      authorize:ALLOW,approval:approval,evidence:source)
  end

  def test_ex8_12a_no_valid_evidence_no_deduction
    missing_check
    count_evidence(32,status:"PENDING"); count_evidence(33,status:"CANCELLED"); count_evidence(31)
    reject("EVIDENCE_REQUIRED"){missing(5,31,source:nil)}              # approver number only (old behaviour)
    reject("EVIDENCE_REQUIRED"){missing(5,31,source:->(*){7})}         # a bare number is not evidence
    reject("EVIDENCE_REQUIRED"){missing(5,99)}                         # nonexistent
    reject("EVIDENCE_STATE"){missing(5,32)}                            # unapproved
    reject("EVIDENCE_STATE"){missing(5,33)}                            # cancelled
    reject("MANAGER_REQUIRED"){missing(5,31,approval:nil)}             # no authority
    reject("MANAGER_REQUIRED"){missing(5,31,approval:->(*){8})}        # authority is a different person
    assert_equal [50,50,5],[StockSlice.find(3).on_hand_qty,StockCommitment.find(@picked).open_qty,
      VCheckRemaining.find(@check).fail_qty]
    assert_equal 0,CheckAction.where(action:"MISSING").count
    clean
  end

  def test_ex8_12b_evidence_must_match_target
    missing_check
    {"owner"=>{owner_id:2},"product"=>{product_id:2},"lot"=>{lot_id:9},"location"=>{location_id:2},
     "slice"=>{slice_id:2},"order line"=>{outbound_line_id:0},"commitment"=>{commitment_id:0},
     "check"=>{check_id:0}}.each_with_index do |(name,over),i|
      count_evidence(40+i,**over)
      reject("EVIDENCE_SCOPE"){missing(5,40+i)}
    end
    count_evidence(50,qty:"4"); reject("EVIDENCE_QTY"){missing(5,50)}          # request above evidence
    count_evidence(51,qty:"5.001"); reject("EVIDENCE_QTY"){missing(5,51)}      # request below evidence
    count_evidence(52,qty:"5.001"); reject("FAIL_LIMIT"){missing("5.001",52)}  # over the failed remainder by 0.001
    count_evidence(53); reject("FAIL_LIMIT"){missing("5.001",53)}
    count_evidence(54,ledger_mark:0); reject("EVIDENCE_STALE"){missing(5,54)}
    count_evidence(55)                                                         # valid when taken ...
    command("SHIP_CONFIRM","later",commitment_id:@picked,ship_qty:10)          # ... stock moved afterwards
    reject("EVIDENCE_STALE"){missing(5,55)}
    assert_equal 0,CheckAction.where(action:"MISSING").count
    clean
  end

  def test_ex8_12c_valid_evidence_deducts_once
    missing_check
    count_evidence
    r=missing(5)
    assert_equal [45,45,0,45],[StockSlice.find(3).on_hand_qty,StockCommitment.find(@picked).open_qty,
      VCheckRemaining.find(@check).fail_qty,VCheckRemaining.find(@check).pass_qty]
    assert_equal [5,5],[WorkEvent.find(r["event_id"]).then{|e| StockLedger.where(event_id:e.id).sum(:on_hand_delta).abs},
      @db.select_value("select qty from v_shortage_status where reason='MISSING'").to_i]
    assert_equal [0],[WorkEvent.where(event_type:"ADJUST_OUT").count]       # CHECK_DISPOSE already deducts
    assert_equal [31,7],CheckAction.find_by!(action:"MISSING").values_at(:evidence_id,:manager_id)
    clean
  end

  def test_ex8_12c_after_shipment_keeps_shipment
    missing_check(shipped: true)
    count_evidence
    missing(5)
    assert_equal [0,0,45],[StockSlice.find(3).on_hand_qty,StockCommitment.find(@picked).open_qty,ShipmentLine.sum(:ship_qty)]
    clean
  end

  def test_ex8_12d_reuse_and_resend
    missing_check
    count_evidence
    first=missing(5)
    before=snapshot
    assert_equal first,missing(5)                                   # same key and content: old response
    assert_equal before,snapshot
    reject("REQUEST_CONFLICT"){missing(4,31)}                       # same key, different content
    reject("FAIL_LIMIT"){missing(5,31,key:"OTHER")}                 # new key: nothing left to dispose (reuse test below)
    assert_equal 1,CheckAction.where(action:"MISSING").count
    clean
  end

  def test_ex8_12d_evidence_reuse_with_failed_remainder_left
    @lab.run(13)
    @picked=@lab.results[13]["commitment_id"]
    @check=@lab.issue("OUTBOUND_CHECK",{request_key:"qc",warehouse_id:1,owner_id:1,
      lines:[{commitment_id:@picked,pass_qty:40,fail_qty:10}]})["line_ids"].first
    @evidence={}
    count_evidence(31)
    missing(5,31,key:"first")
    count_evidence(31)                                  # same evidence presented again, remainder 5 is enough
    reject("EVIDENCE_USED"){missing(5,31,key:"second")}
    count_evidence(32)
    missing(5,32,key:"third")                           # separate evidence per disposed quantity
    assert_equal [40,0],[StockSlice.find(3).on_hand_qty,VCheckRemaining.find(@check).fail_qty]
    clean
  end

  def test_ex8_12e_fault_after_evidence_and_after_ledger_rolls_back
    missing_check
    count_evidence
    ['INSERT INTO "check_action"','INSERT INTO "stock_ledger"'].each do |sql_text|
      hook=->(*args){raise Error,"FAULT" if args.last[:sql].include?(sql_text)}
      reject("FAULT"){ActiveSupport::Notifications.subscribed(hook,"sql.active_record"){missing(5)}}
      assert_equal 0,CheckAction.where(evidence_id:31).count
      assert_equal [50,5],[StockSlice.find(3).on_hand_qty,VCheckRemaining.find(@check).fail_qty]
    end
    missing(5)                                          # same evidence is still usable, deducts once
    assert_equal [45,1],[StockSlice.find(3).on_hand_qty,CheckAction.where(evidence_id:31).count]
    clean
  end

  def test_ex8_11d_count_variance_and_recount_release
    r=under_count
    reject("COUNT_VARIANCE"){count_stock(r["hold_id"],0,key:"C0")}
    reject("COUNT_VARIANCE"){count_stock(r["hold_id"],21,key:"C21")}
    line=receipt_ten("D")
    reject("COUNT_REQUIRED"){putaway_task(line,[10],"TD",[2])}
    assert_equal [20,0],[StockSlice.find(2).on_hand_qty,free]
    count_stock(r["hold_id"],20,key:"C20")
    assert_equal [20,20],[StockSlice.find(2).on_hand_qty,free]
    putaway_task(line,[10],"TD",[2])                        # allowed after release
    clean
  end

end
