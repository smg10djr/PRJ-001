# Historical characterization of fbe369c. Update expectations when policy changes.
require "minitest/autorun"
require_relative "../../prj001/test/full_setup"

class IndependentP05 < Minitest::Test
  include FullSetup
  include BusinessEngine
  DAY="2026-12-15"
  def setup
    boot_lab
    @seq=0
  end
  def teardown
    refresh_models
  end
  def line = @lab.results[9]["line_ids"].first
  def task = @lab.results[12]["line_ids"].first
  def picked = @lab.results[13]["commitment_id"]
  def free = VAvailability.first.raw_available
  def invoke(code,**args)
    key="audit#{@seq+=1}"
    @lab.issue(code,{source_id:key,request_key:key,effective_date:DAY}.merge(args))
  end
  def change(code,**args)
    invoke(code,**{outbound_line_id:line}.merge(args))
  end
  def check(pass,fail_qty=0)
    @lab.issue("OUTBOUND_CHECK",{warehouse_id:1,owner_id:1,request_key:"Q#{@seq+=1}",
      lines:[{commitment_id:picked,pass_qty:pass,fail_qty:fail_qty}]})["line_ids"].first
  end
  def ship(qty)
    change("SHIP_CONFIRM",commitment_id:picked,ship_qty:qty)
  end
  def put_back(qty)
    change("PICK_RETURN",commitment_id:picked,slice_id:2,return_qty:qty)
  end
  def clean
    %w[v_invariant_errors v_ship_errors v_inbound_errors v_restriction_errors].each do |v|
      assert_empty @db.select_rows("select * from #{v}")
    end
  end
  def snapshot
    @db.tables.sort.map{|t| @db.select_rows("select * from #{@db.quote_table_name(t)} order by rowid")}
  end
  def blocked(code)
    before=snapshot
    assert_equal code,assert_raises(Error){yield}.message
    assert_equal before,snapshot
  end
  def test_r01_exhaust_other_free_units_before_release
    @lab.run(12)
    @lab.step(13,task_line_id:task,pick_qty:70)
    hold=change("PICK_SHORTAGE",task_line_id:task,short_qty:10)["hold_id"]
    second=@lab.issue("OUTBOUND_REGISTER",{request_key:"SO-X",warehouse_id:1,owner_id:1,
      ship_to_party_id:2,ext_order_no:"SO-X",split_no:1,lines:[{product_id:1,request_qty:10}]})["line_ids"].first
    change("STOCK_RESERVE",outbound_line_id:second,reserve_qty:10)
    change("STOCK_ALLOCATE",outbound_line_id:second,allocate_qty:10,slice_id:2)
    assert_equal 0,free
    blocked("AVAILABLE"){change("STOCK_RESERVE",reserve_qty:10)}
    invoke("RELEASE_HOLD",hold_id:hold)
    assert_equal 10,free
    change("STOCK_RESERVE",reserve_qty:10)
    change("STOCK_ALLOCATE",allocate_qty:10,slice_id:2)
    assert_equal [20,20,0],[StockSlice.find(2).on_hand_qty,StockSlice.find(2).allocated_qty,free]
    clean
  end
  def test_r02_failed_only_without_any_shipment
    @lab.run(13)
    check(0,50)
    blocked("CHECK_REVERSAL_UNSUPPORTED"){put_back(50)}
    blocked("RETURN_REQUIRED"){change("OUTBOUND_CANCEL",cancel_qty:80)}
    blocked("PASS_SHORTAGE"){ship(1)}
    blocked("CHECK_LIMIT"){check(1)}
    assert_equal 0,Shipment.count
    clean
  end
  def test_r03_single_check
    @lab.run(13)
    check(50)
    ship(30)
    blocked("CHECK_REVERSAL_UNSUPPORTED"){put_back(20)}
    blocked("RETURN_REQUIRED"){change("OUTBOUND_CANCEL",cancel_qty:50)}
    assert_equal [30,20],[OutboundLine.find(line).issued_qty,StockCommitment.find(picked).open_qty]
    clean
  end
  def test_r03_split_checks_same_quantities
    @lab.run(13)
    first=check(30)
    last=check(20)
    ship(30)
    assert_equal [last],put_back(20)["cancelled_checks"]
    change("OUTBOUND_CANCEL",cancel_qty:50)
    assert_equal [30,50,60],[OutboundLine.find(line).issued_qty,OutboundLine.find(line).cancelled_qty,StockSlice.sum(:on_hand_qty)]
    assert_equal 30,ShipCheckUse.where(check_id:first).sum(:use_qty)
    clean
  end
  def test_r04_original_shortfall_outlives_resolution
    @lab.run(9)
    h=invoke("STOCK_HOLD",slice_id:2,hold_qty:20,hold_reason:"REVIEW")
    args={request_key:"PART",source_id:"PART",effective_date:DAY,outbound_line_id:line,reserve_qty:80}
    result=Executor.call("STOCK_RESERVE",args,authorize:->(*){true},partial_policy:->(*){true})
    assert_equal "10.0",result["short_qty"]
    invoke("RELEASE_HOLD",hold_id:h["hold_id"])
    change("STOCK_RESERVE",reserve_qty:10)
    assert_equal 80,StockCommitment.where(outbound_line_id:line).sum(:open_qty)
    assert_equal "10.0",JSON.parse(CommandReceipt.find_by!(request_key:"PART").result_data)["short_qty"]
    clean
  end
  def test_r11_repick_after_return
    @lab.run(13)
    put_back(50)
    @lab.execute_step(17)
    assert_equal [80,30],[WarehouseTaskLine.find(task).completed_qty,StockSlice.find(3).on_hand_qty]
    replacement=@lab.task("PICK",@lab.results[11]["commitment_id"],[50],"T-NEW",2,3)
    @lab.step(13,task_line_id:replacement["line_ids"].first,request_key:"REPICK",source_id:"REPICK",pick_qty:50)
    assert_equal [130,80],[WarehouseTaskLine.where.not(commitment_id:nil).sum(:completed_qty),StockSlice.find(3).on_hand_qty]
    clean
  end
  def test_r07_hold_queries_per_candidate
    counts=[0,0]
    [0,12].each_with_index do |n,i|
      boot_lab
      @lab.run(12)
      @lab.step(13,task_line_id:task,pick_qty:70)
      n.times do |j|
        Location.create!(warehouse_id:1,location_id:100+j,location_type:"STORAGE",allocatable:"Y")
        StockSlice.create!(slice_id:100+j,warehouse_id:1,owner_id:1,product_id:1,lot_id:1,
          location_id:100+j,stock_status:"AVAILABLE")
      end
      capture=->(*a){counts[i]+=1 if a.last[:sql].match?(/SELECT SUM.*FROM "stock_hold"/)}
      ActiveSupport::Notifications.subscribed(capture,"sql.active_record") do
        change("PICK_SHORTAGE",task_line_id:task,short_qty:10)
      end
    end
    puts "hold sum queries (0/12 candidates) #{counts.inspect}"
    assert_equal 12,counts.last-counts.first
  end
end
