require_relative "pick_lab"
module ShipLab
  include PickLab
  def register_allocation
    Party.create!(party_id:2)
    @ob=issue("OUTBOUND_REGISTER",{request_key:"EX007-09",warehouse_id:1,owner_id:1,
      ship_to_party_id:2,ext_order_no:"SO1",split_no:1,lines:[{product_id:1,request_qty:80}]})
    @ol=@ob.fetch("line_ids").first
    step(10,outbound_line_id:@ol)
    @c1=step(11,outbound_line_id:@ol)["commitment_id"]
  end
  def inspect_out(key,pass,fail_qty=0,claim=@c2)
    issue("OUTBOUND_CHECK",{request_key:key,warehouse_id:1,owner_id:1,
      lines:[{commitment_id:claim,pass_qty:pass,fail_qty:fail_qty}]})["line_ids"].first
  end
  def ship(n,**opts)
    step(n==15 ? "15_ship" : 19,**{outbound_line_id:@ol,commitment_id:@c2}.merge(opts))
  end
  def prepare
    through_allocation
    new_pick
    @c2=pick["commitment_id"]
  end
  def measure(n,expected)
    check_rows=VCheckRemaining.where(commitment_id:@c2).order(:check_id).pluck(:remaining_qty)
    actual=[StockSlice.find(2).on_hand_qty,StockSlice.find(3).on_hand_qty,StockCommitment.find(@c2).open_qty,
      *[check_rows[0] || 0,check_rows[1] || 0],OutboundLine.find(@ol).issued_qty,VAvailability.first.raw_available]
    raise "STEP #{n} #{actual.inspect}" unless actual==expected
    %w[v_invariant_errors v_ship_errors].each do |view|
      raise view unless ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM #{view}").to_i.zero?
    end
    puts "STEP #{n} PASS #{actual.map(&:to_i).inspect}"
    @trace << [n,*actual.map(&:to_i),OutboundOrder.find(@ob["outbound_id"]).status]
  end
  def partial
    prepare
    @trace=[]
    @q1=inspect_out("EX007-14",50)
    measure(14,[40,50,50,50,0,0,10])
    @first=ship(15)
    measure(15,[40,20,20,20,0,30,10])
    hold_fixture
    measure(16,[40,20,20,20,0,30,5])
    raise "claim split" unless pick(17)["commitment_id"]==@c2
    measure(17,[10,50,50,20,0,30,5])
    @q2=inspect_out("EX007-18",30)
    measure(18,[10,50,50,20,30,30,5])
  end
  def exercise_ship
    partial
    @second=ship(19)
    measure(19,[10,0,0,0,0,80,5])
    @uses=ShipCheckUse.order(:shipment_id,:check_id).pluck(:shipment_id,:check_id,:use_qty)
    raise "use mismatch" unless @uses==[[@first["shipment_id"],@q1,30],[@second["shipment_id"],@q1,20],[@second["shipment_id"],@q2,30]]
    raise "status" unless @trace.first.last=="REQUESTED" && @trace[1..-2].all?{|r|r.last=="PARTIALLY_SHIPPED"} && @trace.last.last=="COMPLETED"
    raise "task" unless WarehouseTaskLine.find(@tl).completed_qty==80
    puts "PASS Q1=30+20 Q2=30"
  end
end
