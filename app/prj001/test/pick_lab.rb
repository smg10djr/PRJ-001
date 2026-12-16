require_relative "../lib/business_engine"
# Test fixtures only. Never load in the application.
module PickLab
  include BusinessEngine
  DATA_SET=YAML.safe_load_file(File.join(__dir__,"ex007.yml"))
  def issue(code,input)
    Executor.call(code,input,authorize: ->(_,s){s[:warehouse_id]==1 && s[:owner_id]==1 && s.fetch(:product_id,1)==1})
  end
  def step(n,**extra)
    c=DATA_SET.fetch(n)
    issue(c["code"],c["input"].merge(extra.stringify_keys))
  end
  def task(kind,ref,amounts,code,src,dest)
    basis=kind=="PICK" ? "commitment_id" : "receipt_line_id"
    lines=amounts.map{|amt|{basis=>ref,"from_slice_id"=>src,"to_location_id"=>dest,"request_qty"=>amt}}
    issue("#{kind}_TASK_CREATE",{request_key:code,warehouse_id:1,owner_id:1,assigned_user_id:1,
      task_no:code,lines:lines})
  end
  def through_allocation
    f=YAML.safe_load_file(File.join(__dir__,"requests.yml"))
    p1=issue("INBOUND_REGISTER",f["plan"])
    f["arrival"]["lines"][0]["inbound_line_id"]=p1["line_ids"].first
    aid=issue("ARRIVAL_REGISTER",f["arrival"])["line_ids"].first
    f["inspection"]["lines"][0]["arrival_line_id"]=aid
    iid=issue("INSPECTION_REGISTER",f["inspection"])["line_ids"].first
    r=step(4,arrival_line_id:aid,inspection_id:iid)
    # STEP 05 fixture
    CustodyMovement.create!(custody_move_id:2,arrival_line_id:aid,from_location_id:1,move_type:"RETURN",qty:10)
    @receipt_ref=r["receipt_line_id"]
    tl=task("PUTAWAY",@receipt_ref,[90],"TP1",1,2)["line_ids"].first
    step(7,task_line_id:tl)
    step(8,task_line_id:tl)
    register_allocation
  end
  def register_allocation
    # STEP 09 fixture
    OutboundLine.create!(outbound_line_id:1,warehouse_id:1,owner_id:1,product_id:1,request_qty:80)
    step(10)
    @c1=step(11)["commitment_id"]
  end
  def new_pick(amounts=[80])
    @instruction=task("PICK",@c1,amounts,"TK1",2,3)
    @tl=@instruction["line_ids"].first
  end
  def pick(n=13,**opts)
    step(n,**{task_line_id:@tl}.merge(opts))
  end
  def check_step(n)
    source=StockCommitment.find(@c1)
    picked=StockCommitment.find_by(outbound_line_id:1,commitment_stage:"PICKED")
    actual=[StockSlice.find(2).on_hand_qty,StockSlice.find(3).on_hand_qty,source.open_qty,
      picked&.open_qty || 0,WarehouseTaskLine.find(@tl).completed_qty,OutboundLine.find(1).issued_qty,
      StockHold.where(released_at:nil).sum(:hold_qty),VAvailability.first.raw_available]
    raise "STEP #{n} #{actual.inspect}" unless actual==DATA_SET[n]["expected_pick"]
    raise "invariant" unless ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM v_invariant_errors").to_i.zero?
    puts "STEP #{n} PASS #{actual.map(&:to_i).inspect}"
    actual.map(&:to_i)
  end
  def fixture_event(n,id,kind,**extra)
    hash=Digest::SHA256.hexdigest("fixture-#{n}")
    CommandReceipt.create!(command_id:n,source_system:"WMS",request_key:"EX007-#{n}",payload_hash:hash,result_data:JSON.generate({"event_id"=>id}))
    WorkEvent.create!(event_id:id,command_id:n,source_key:"WMS:E%02d"%id,payload_hash:hash,
                      effective_date:Date.new(2026,12,15),event_type:kind,**extra)
  end
  def ship_fixture(c2)
    # STEP 14 assumed pass 50. No outbound inspection or shipment documents in this lab.
    ActiveRecord::Base.transaction do
      fixture_event(15,5,"SHIP")
      StockLedger.create!(event_id:5,leg_no:1,slice_id:3,commitment_id:c2,on_hand_delta:-30,commitment_delta:-30,commitment_recorded_at:Time.current)
      StockCommitment.find(c2).update!(open_qty:20)
      StockSlice.find(3).update!(on_hand_qty:20,allocated_qty:20)
      OutboundLine.find(1).update!(issued_qty:30)
    end
  end
  def hold_fixture
    ActiveRecord::Base.transaction do
      StockHold.create!(hold_id:1,slice_id:2,hold_qty:5,hold_reason:"RECALL_REVIEW")
      fixture_event(16,10,"HOLD",hold_id:1,hold_qty_delta:5)
    end
  end
  def exercise
    through_allocation
    new_pick
    check_step(12)
    r=pick
    check_step(13)
    ship_fixture(r["commitment_id"])
    check_step(15)
    hold_fixture
    check_step(16)
    r2=pick(17)
    check_step(17)
    raise "C2 split" unless r["commitment_id"]==r2["commitment_id"]
    raise "status" unless WarehouseTask.find(@instruction["task_id"]).status=="DONE"
    [r,r2]
  end
end
