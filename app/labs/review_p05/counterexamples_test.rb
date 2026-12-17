# PRJ-001 P05 independent review (Claude) - counterexamples on SQLite memory DB.
# Each test asserts the behaviour OBSERVED at fbe369c. A test named cx_* documents a
# problem; a test named ok_* documents an attack that the engine correctly blocks.
# Run: cd app/prj001 && LANG=C.UTF-8 ruby ../labs/review_p05/counterexamples_test.rb --seed 1234
require "minitest/autorun"
require_relative "../../prj001/test/full_setup"

class P05ReviewTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  DAY="2026-12-15"
  K={warehouse_id:1,owner_id:1,product_id:1}.freeze
  ALLOW=->(_,s){s==K}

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
  def picked_id = @lab.results[13]["commitment_id"]
  def free = BigDecimal(VAvailability.first.raw_available.to_s)
  def command(code,key,line: order_id,**params)
    Executor.call(code,{request_key:key,source_id:key,effective_date:DAY,outbound_line_id:line}.merge(params),authorize:ALLOW)
  end
  def second_order(qty)
    @lab.issue("OUTBOUND_REGISTER",{request_key:"SO2",warehouse_id:1,owner_id:1,ship_to_party_id:2,
      ext_order_no:"SO2",split_no:1,lines:[{product_id:1,request_qty:qty}]})["line_ids"].first
  end
  def release(hold_id,key)
    @lab.issue("RELEASE_HOLD",{request_key:key,source_id:key,effective_date:DAY,hold_id:hold_id})
  end

  # CX-01: the suspect quantity of a pick shortage returns to free stock through the
  # ordinary RELEASE_HOLD, without count, approval or adjustment (POL-03, POL-09).
  def test_cx01_shortage_hold_released_and_reused
    @lab.run(12)
    @lab.step(13,task_line_id:task_id,pick_qty:70)
    r=command("PICK_SHORTAGE","S",task_line_id:task_id,short_qty:10)
    assert_equal ["AWAITING_DECISION",10],[r["state"],free]
    assert_equal "PICK_SHORTAGE",StockHold.find(r["hold_id"]).hold_reason
    release(r["hold_id"],"REL")                       # any caller with K access may do this
    assert_equal 20,free                               # suspect 10 is available again
    command("STOCK_RESERVE","R2",reserve_qty:10)       # re-reserve the same order's shortage
    c=command("STOCK_ALLOCATE","A2",slice_id:2,allocate_qty:10)
    assert_equal 2,StockCommitment.find(c["commitment_id"]).slice_id  # same empty location
    assert_equal 20,StockSlice.find(2).on_hand_qty    # book 20, physically 10
    clean                                              # every invariant view is still clean
  end

  # CX-02: POL-03 controls only the short quantity. The rest of the slice in which the
  # discrepancy was found is allocatable to another order at once.
  def test_cx02_rest_of_suspect_slice_still_allocatable
    @lab.run(12)
    @lab.step(13,task_line_id:task_id,pick_qty:70)
    command("PICK_SHORTAGE","S",task_line_id:task_id,short_qty:10)
    other=second_order(10)
    command("STOCK_RESERVE","R2",line:other,reserve_qty:10)
    c=command("STOCK_ALLOCATE","A2",line:other,slice_id:2,allocate_qty:10)
    assert_equal 2,StockCommitment.find(c["commitment_id"]).slice_id
    assert_equal [20,10,10],[StockSlice.find(2).on_hand_qty,StockSlice.find(2).allocated_qty,StockHold.sum(:hold_qty)]
    clean
  end

  # CX-03: a failed inspection unit in staging has no exit. Return, cancel, ship and a
  # new check are all refused, so the order line can never close.
  def test_cx03_failed_check_unit_stuck_in_staging
    @lab.run(13)                                       # picked 50
    @lab.issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"Q",
      lines:[{commitment_id:picked_id,pass_qty:45,fail_qty:5}]})
    command("SHIP_CONFIRM","SH",commitment_id:picked_id,ship_qty:45)
    assert_equal 5,StockCommitment.find(picked_id).open_qty
    reject("RETURN_REQUIRED"){command("OUTBOUND_CANCEL","C",cancel_qty:35)}
    reject("CHECK_REVERSAL_UNSUPPORTED"){command("PICK_RETURN","B",commitment_id:picked_id,slice_id:2,return_qty:5)}
    reject("PASS_SHORTAGE"){command("SHIP_CONFIRM","SH2",commitment_id:picked_id,ship_qty:5)}
    reject("CHECK_LIMIT") do
      @lab.issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"Q2",
        lines:[{commitment_id:picked_id,pass_qty:5,fail_qty:0}]})
    end
    clean
  end

  # CX-04: after a partial ship, the remaining picked quantity can be shipped but neither
  # returned nor cancelled (customer cancellation cannot be honoured).
  def test_cx04_partial_ship_remainder_cannot_be_returned
    @lab.run(15)                                       # picked 50, checked 50, shipped 30
    reject("RETURN_REQUIRED"){command("OUTBOUND_CANCEL","C",cancel_qty:50)}
    reject("CHECK_REVERSAL_UNSUPPORTED"){command("PICK_RETURN","B",commitment_id:picked_id,slice_id:2,return_qty:20)}
    reject("TASK_ASSIGNED") do
      command("STOCK_DEALLOCATE","D",commitment_id:@lab.results[11]["commitment_id"],release_qty:30)
    end
  end

  # CX-05: the partial-reserve shortfall and the AWAITING_DECISION shortfall are kept only
  # inside COMMAND_RECEIPT.RESULT_DATA JSON. No table can list open shortages.
  def test_cx05_shortfall_only_in_result_json
    @lab.run(9)
    OutboundLine.find(order_id).update!(request_qty:100)   # fixture as in EX8-02
    r=Executor.call("STOCK_RESERVE",{request_key:"P",source_id:"P",effective_date:DAY,
      outbound_line_id:order_id,reserve_qty:100},authorize:ALLOW,partial_policy:->(*){true})
    assert_equal "10.0",r["short_qty"]
    line=OutboundLine.find(order_id)
    refute line.attributes.keys.any?{|k| k.include?("short")}
    hits=@db.select_values("SELECT result_data FROM command_receipt WHERE result_data LIKE '%short_qty%'")
    assert_equal 1,hits.size
  end

  # CX-06: completed_qty keeps units that were returned to storage. The same line can
  # then be "completed" past what is physically in staging.
  def test_cx06_task_completed_counts_returned_units
    @lab.run(13)                                       # line 80, picked 50
    command("PICK_RETURN","B",commitment_id:picked_id,slice_id:2,return_qty:50)
    line=WarehouseTaskLine.find(task_id)
    assert_equal [50,"IN_PROGRESS"],[line.completed_qty,line.status]
    @lab.step(17,task_line_id:task_id,pick_qty:30)
    line.reload
    assert_equal [80,"DONE"],[line.completed_qty,line.status]
    assert_equal 30,StockSlice.find(3).on_hand_qty     # staging holds 30, task says 80 done
    clean
  end

  # ---- attacks that are correctly blocked ----
  def test_ok_cross_order_and_cross_lot_blocked
    @lab.run(13)
    Lot.create!(lot_id:2,product_id:1)
    other=second_order(5)
    reject("CLAIM_LIMIT"){command("STOCK_DEALLOCATE","D",line:other,commitment_id:@lab.results[11]["commitment_id"],release_qty:1)}
    reject("CLAIM_LIMIT"){command("PICK_SHORTAGE","S",line:other,task_line_id:task_id,short_qty:30)}
    reject("RETURN_DESTINATION"){command("PICK_RETURN","B",commitment_id:picked_id,slice_id:1,return_qty:50)}
    reject("RETURN_LIMIT"){command("PICK_RETURN","B",commitment_id:picked_id,slice_id:2,return_qty:49)}
    reject("PRECISION"){command("PICK_SHORTAGE","S",task_line_id:task_id,short_qty:"0.0001")}
  end

  def test_ok_double_release_and_replay
    @lab.run(12)
    @lab.step(13,task_line_id:task_id,pick_qty:70)
    a=command("PICK_SHORTAGE","S",task_line_id:task_id,short_qty:10)
    assert_equal a,command("PICK_SHORTAGE","S",task_line_id:task_id,short_qty:10)
    reject("REQUEST_CONFLICT"){command("PICK_SHORTAGE","S",task_line_id:task_id,short_qty:9)}
    reject("CLAIM_LIMIT"){command("PICK_SHORTAGE","S2",task_line_id:task_id,short_qty:10)}
    command("STOCK_RESERVE","R",reserve_qty:10)
    command("STOCK_UNRESERVE","U",release_qty:10)
    reject("POOL"){command("STOCK_UNRESERVE","U2",release_qty:10)}
    clean
  end
end
