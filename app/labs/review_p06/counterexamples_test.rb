# PRJ-001 P05-A~E / P06 independent review (Claude) at 145f45f, SQLite memory DB.
# fixed_* : previous review findings R01~R05, now asserting the ADR-DEV-007 behaviour.
# cx_*    : new or remaining problems, asserting the behaviour OBSERVED at 145f45f.
# Run: cd app/prj001 && LANG=C.UTF-8 ruby ../labs/review_p06/counterexamples_test.rb --seed 1234
require "minitest/autorun"
require_relative "../../prj001/test/full_setup"

class P06ReviewTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  DAY="2026-12-15"
  K={warehouse_id:1,owner_id:1,product_id:1}.freeze
  ALLOW=->(_,s){s==K}
  MANAGER=->(*){7}

  def setup = boot_lab
  def teardown = refresh_models

  def snapshot
    @db.tables.sort.to_h{|t| [t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end
  def reject(reason)
    before=snapshot
    assert_equal reason,assert_raises(Error){yield}.message
    assert_equal before,snapshot
  end
  def clean
    %w[v_invariant_errors v_ship_errors v_restriction_errors].each do |v|
      assert_empty @db.select_rows("SELECT * FROM #{v}"),v
    end
  end
  def order_id = @lab.results[9]["line_ids"].first
  def task_id = @lab.results[12]["line_ids"].first
  def free = BigDecimal(VAvailability.first.raw_available.to_s)
  def command(code,key,line: order_id,approval: MANAGER,**params)
    Executor.call(code,{request_key:key,source_id:key,effective_date:DAY,outbound_line_id:line}.merge(params),
      authorize:ALLOW,approval:approval)
  end
  def count(hold,qty,key:"CNT")
    Executor.call("SHORTAGE_COUNT",{request_key:key,source_id:key,effective_date:DAY,hold_id:hold,
      evidence_id:19,counted_qty:qty},authorize:ALLOW,approval:MANAGER)
  end
  def second_order(qty)
    @lab.issue("OUTBOUND_REGISTER",{request_key:"SO2",warehouse_id:1,owner_id:1,ship_to_party_id:2,
      ext_order_no:"SO2",split_no:1,lines:[{product_id:1,request_qty:qty}]})["line_ids"].first
  end
  def short_seventy
    @lab.run(12)
    @lab.step(13,task_line_id:task_id,pick_qty:70)
    command("PICK_SHORTAGE","S",task_line_id:task_id,short_qty:10)
  end
  def put_ten_into(location)
    common={warehouse_id:1,owner_id:1}
    arrival=@lab.issue("ARRIVAL_REGISTER",common.merge(request_key:"ARX",doc_no:"ARX",dock_location_id:1,
      lines:[{inbound_line_id:nil,actual_product_id:1,lot_id:1,arrived_base_qty:10}]))["line_ids"].first
    check=@lab.issue("INSPECTION_REGISTER",common.merge(request_key:"IX",
      lines:[{arrival_line_id:arrival,portion_no:1,pass_qty:10,fail_qty:0}]))["line_ids"].first
    receipt=@lab.issue("RECEIPT_CONFIRM",{request_key:"RX",source_id:"RX",effective_date:DAY,
      arrival_line_id:arrival,inspection_id:check,confirmed_qty:10})
    line=ReceiptLine.find(receipt["receipt_line_id"])
    task=@lab.task("PUTAWAY",line.id,[10],"EXTRA",line.slice_id,location)
    @lab.step(8,task_line_id:task["line_ids"].first,move_qty:10,request_key:"MX",source_id:"MX")
  end

  # ---- previous findings, re-checked against ADR-DEV-007 ----
  def test_fixed_r01_r05_shortage_hold_and_slice_block
    r=short_seventy
    reject("COUNT_REQUIRED") do
      @lab.issue("RELEASE_HOLD",{request_key:"REL",source_id:"REL",effective_date:DAY,hold_id:r["hold_id"]})
    end
    assert_equal 0,free                                # whole S2 contributes 0 (R05)
    other=second_order(10)
    reject("AVAILABLE"){command("STOCK_RESERVE","R2",line:other,reserve_qty:10)}
    row=VShortageStatus.find(r["case_id"])             # R04: queryable case
    assert_equal [10,1],[BigDecimal(row.unresolved_qty.to_s),row.investigation_open]
    count(r["hold_id"],20)                             # stock found, count closes the block
    assert_equal [20,0],[free,VShortageStatus.find(r["case_id"]).investigation_open]
    clean
  end

  def test_fixed_r02_r03_failed_unit_and_partial_return
    @lab.run(13)
    picked=@lab.results[13]["commitment_id"]
    chk=@lab.issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"Q",
      lines:[{commitment_id:picked,pass_qty:45,fail_qty:5}]})["line_ids"].first
    command("SHIP_CONFIRM","SH",commitment_id:picked,ship_qty:30)
    command("CHECK_DISPOSE","D",check_id:chk,evidence_id:3,disposition:"WRONG_PICK",dispose_qty:5)  # R02
    command("PICK_RETURN","B",commitment_id:picked,slice_id:2,return_qty:15)                       # R03
    assert_equal [0,0],[StockSlice.find(3).on_hand_qty,StockCommitment.find(picked).open_qty]
    clean
  end

  # ---- new findings ----
  # CX-11: a count that finds less than "book - shortage" (or more than book) cannot be
  # recorded. No other action closes the block, so S2 stays out of availability forever.
  def test_cx11_count_outside_hold_band_has_no_exit
    r=short_seventy                                    # S2 book 20, hold 10
    reject("COUNT_VARIANCE"){count(r["hold_id"],0)}    # picker finds the bin empty
    reject("COUNT_VARIANCE"){count(r["hold_id"],21)}   # one surplus unit
    reject("COUNT_REQUIRED") do
      @lab.issue("RELEASE_HOLD",{request_key:"REL",source_id:"REL",effective_date:DAY,hold_id:r["hold_id"]})
    end
    assert_equal 1,@db.select_value("select count(*) from v_count_block").to_i
  end

  # CX-12 (resolved by P06-A, ADR-DEV-009 R02 B plan): putaway into a slice under count was accepted at
  # 145f45f, letting the old observation 20 hide a wrong loss of 10 against physical 30. Now the executor
  # rejects it, so the book cannot move while the count evidence is being taken.
  def test_cx12_putaway_into_counted_slice_rejected
    r=short_seventy
    # the receipt commits; only the putaway to the counted slice is refused
    assert_equal "COUNT_REQUIRED",assert_raises(Error){put_ten_into(2)}.message
    assert_equal [20,10,0],[StockSlice.find(2).on_hand_qty,StockHold.find(r["hold_id"]).hold_qty,free]
    count(r["hold_id"],20,key:"C20")
    put_ten_into(2)                                    # after the count closes, the same putaway works
    assert_equal 30,StockSlice.find(2).on_hand_qty
    clean
  end

  # CX-13: after a reallocation the picked commitment has two origin slices. A wrong-pick
  # disposition is then refused and PICK_RETURN cannot take failed units, so the
  # wrong-picked quantity can only be called PASS, DAMAGE or MISSING.
  def test_cx13_wrong_pick_after_reallocation_ambiguous
    @lab.run(5)
    Location.create!(warehouse_id:1,location_id:4,location_type:"STORAGE",allocatable:"Y")
    line=@lab.results[4]["receipt_line_id"]
    t1=@lab.task("PUTAWAY",line,[80],"TP1",1,2)
    t2=@lab.task("PUTAWAY",line,[10],"TP2",1,4)
    @lab.step(7,task_line_id:t1["line_ids"].first,move_qty:80)
    @lab.step(8,task_line_id:t2["line_ids"].first,move_qty:10)
    other=StockSlice.find_by!(location_id:4)
    (9..12).each{|n| @lab.results[n]=@lab.execute_step(n)}
    @lab.step(13,task_line_id:task_id,pick_qty:70)
    r=command("PICK_SHORTAGE","S",task_line_id:task_id,short_qty:10)
    assert_equal "REALLOCATED",r["state"]
    t=@lab.task("PICK",r["commitment_id"],[10],"TP3",other.id,3)
    picked=@lab.step(17,task_line_id:t["line_ids"].first,pick_qty:10)["commitment_id"]
    chk=@lab.issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"Q",
      lines:[{commitment_id:picked,pass_qty:75,fail_qty:5}]})["line_ids"].first
    reject("AMBIGUOUS_ORIGIN"){command("CHECK_DISPOSE","W",check_id:chk,evidence_id:3,disposition:"WRONG_PICK",dispose_qty:5)}
    reject("FAIL_QUARANTINE"){command("PICK_RETURN","B",commitment_id:picked,slice_id:other.id,return_qty:80)}
  end

  # CX-14 (carried P05-R11): returned units stay in the task line's completed_qty.
  def test_cx14_completed_qty_still_counts_returned_units
    @lab.run(13)
    command("PICK_RETURN","B",commitment_id:@lab.results[13]["commitment_id"],slice_id:2,return_qty:50)
    @lab.step(17,task_line_id:task_id,pick_qty:30)
    assert_equal [80,"DONE",30],[WarehouseTaskLine.find(task_id).completed_qty,
      WarehouseTaskLine.find(task_id).status,StockSlice.find(3).on_hand_qty]
  end

  # CX-15 (resolved by P06-B, ADR-DEV-009 R04 C plan): at 145f45f MISSING removed staging stock with only an
  # approval callback. Now it is refused without server-verified count evidence; nothing is deducted.
  def test_cx15_missing_disposal_without_count_event_rejected
    @lab.run(13)
    picked=@lab.results[13]["commitment_id"]
    chk=@lab.issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"Q",
      lines:[{commitment_id:picked,pass_qty:45,fail_qty:5}]})["line_ids"].first
    reject("EVIDENCE_REQUIRED"){command("CHECK_DISPOSE","M",check_id:chk,evidence_id:3,disposition:"MISSING",dispose_qty:5)}
    assert_equal [50,0],[StockSlice.find(3).on_hand_qty,WorkEvent.where(event_type:"ADJUST_OUT").count]
    clean
  end
end
