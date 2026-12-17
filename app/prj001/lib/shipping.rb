module BusinessEngine
  class Documents
    private

    def lock_checked_claims
      ids = @i["lines"].map { |r| r["commitment_id"] }.uniq.sort
      claims = ids.map { |id| StockCommitment.find_by!(**@scope,commitment_id:id) }
      claims.map(&:product_id).uniq.sort.each do |product|
        StockAvailCtrl.lock.find_by!(**@scope,product_id:product)
      end
      claims.map(&:slice_id).compact.uniq.sort.each { |id| StockSlice.lock.find(id) }
      @checked = ids.to_h { |id| [id,StockCommitment.lock.find_by!(**@scope,commitment_id:id)] }
    end

    def validate_check(item)
      claim = @checked.fetch(item["commitment_id"])
      guard(claim.commitment_stage=="PICKED","NOT_PICKED")
      q = BigDecimal(item["pass_qty"])+BigDecimal(item["fail_qty"])
      rows = VCheckRemaining.where(commitment_id:claim.id,status:"ACTIVE")
      # Failed units still occupy staging until an explicit rework/release workflow.
      pending = rows.sum{|r| BigDecimal(r.remaining_qty.to_s)+BigDecimal(r.fail_qty.to_s)}
      guard(q.positive? && pending+q<=claim.open_qty,"CHECK_LIMIT")
    end
  end

  class Executor
    private

    def lock_shipment
      stub = OutboundLine.find(@i["outbound_line_id"])
      guard(stub.outbound_id.present?,"ORDER_REQUIRED")
      @header = OutboundOrder.lock.find(stub.outbound_id)
      @order = OutboundLine.lock.find_by!(**@scope,outbound_id:@header.id,outbound_line_id:stub.id)
      ref = StockCommitment.find(@i["commitment_id"])
      guard(ref.outbound_line_id==@order.id && ref.slice_id.present?,"SHIP_BASIS")
      @stage = StockSlice.lock.find_by!(**@scope,slice_id:ref.slice_id)
      @claim = StockCommitment.lock.find_by!(**@scope,commitment_id:ref.id,outbound_line_id:@order.id,slice_id:@stage.id)
      @checks = OutboundCheck.where(commitment_id:@claim.id,status:"ACTIVE").order(:check_id).lock.to_a
      @event_hash = digest([@kind,@source,@i.except("request_key","source_id").sort,@stage.id])
      collision if WorkEvent.exists?(source_key:@source)
    end

    def check_ship(args)
      guard(args.values_at("outbound_line_id","commitment_id","qty")==[@order.id,@claim.id,@qty],"SHIP_BASIS")
      guard(%w[REQUESTED PARTIALLY_SHIPPED].include?(@header.status),"ORDER_CLOSED")
      guard(@claim.commitment_stage=="PICKED" && @stage.stock_status=="AVAILABLE" &&
        Location.find(@stage.location_id).location_type=="STAGING","NOT_PICKED")
      guard(@claim.open_qty>=@qty && @stage.allocated_qty>=@qty && @stage.on_hand_qty>=@qty,"PICKED_LIMIT")
      guard(@order.issued_qty+@order.cancelled_qty+@qty<=@order.request_qty,"ORDER_LIMIT")
      balances=VCheckRemaining.where(commitment_id:@claim.id,status:"ACTIVE").index_by(&:check_id)
      @uses = {}
      remaining = @qty
      pending = 0
      @checks.each do |check|
        balance=balances.fetch(check.id)
        free=BigDecimal(balance.remaining_qty.to_s)
        failed=BigDecimal(balance.fail_qty.to_s)
        guard(free>=0 && failed>=0,"CHECK_DRIFT")
        pending += free+failed
        take = [free,remaining].min
        @uses[check.id]=take if take.positive?
        remaining -= take
      end
      guard(pending<=@claim.open_qty,"CHECK_DRIFT")
      guard(remaining.zero?,"PASS_SHORTAGE")
      @legs=[[@stage,-@qty]]
      @leg_claims=[@claim.id]
      @before={@stage.id=>@stage.on_hand_qty}
      @old_alloc=@stage.allocated_qty
      @old_open=@claim.open_qty
      @old_issued=@order.issued_qty
      @prior=available
    end

    def create_shipment(args)
      id=uid
      @ship=Shipment.create!(shipment_id:id,outbound_id:@header.id,event_id:args.fetch("event_id"),
        shipment_no:"SH-#{id}",status:"CONFIRMED")
      @detail=ShipmentLine.create!(shipment_id:id,seq_no:1,outbound_id:@header.id,outbound_line_id:@order.id,
        commitment_id:args.fetch("commitment_id"),slice_id:@stage.id,ship_qty:args.fetch("qty"))
      {"shipment_id"=>id}
    end

    def use_checks(args)
      guard(args.fetch("qty")==@uses.values.sum,"USE_SUM")
      @uses.each do |check_id,qty|
        ShipCheckUse.create!(shipment_id:args.fetch("shipment_id"),seq_no:1,check_id:check_id,
          commitment_id:args.fetch("commitment_id"),use_qty:qty)
      end
    end

    def ship_stock(args)
      guard(args.fetch("shipment_id")==@ship.id,"SHIPMENT")
      post(args)
      change_claim(@claim,@stage.id,-@qty,args.fetch("event_id"),1)
      @order.update!(issued_qty:@old_issued+@qty)
      pending=OutboundLine.where(outbound_id:@header.id).where("issued_qty + cancelled_qty < request_qty").exists?
      @header.update!(status:pending ? "PARTIALLY_SHIPPED" : "COMPLETED")
    end

    def verify_shipment
      actual=ShipCheckUse.where(shipment_id:@ship.id,seq_no:1).pluck(:check_id,:use_qty).to_h
      guard(actual==@uses && actual.values.sum==@detail.reload.ship_qty &&
        !VCheckRemaining.where(commitment_id:@claim.id).where("remaining_qty < 0").exists?,"USE_SUM")
      # SHIP posts both deltas on a single leg. Read that row once.
      leg=StockLedger.where(event_id:@event.id).pluck(:leg_no,:slice_id,:commitment_id,:on_hand_delta,:commitment_delta)
      guard(leg==[[1,@stage.id,@claim.id,-@qty,-@qty]],"SHIP_HISTORY")
      guard(@stage.reload.on_hand_qty==@before[@stage.id]-@qty && @stage.allocated_qty==@old_alloc-@qty &&
        @stage.on_hand_qty==StockLedger.where(slice_id:@stage.id).sum(:on_hand_delta) &&
        @stage.allocated_qty==StockCommitment.where(slice_id:@stage.id).sum(:open_qty),"STAGE_DRIFT")
      guard(@claim.reload.open_qty==@old_open-@qty &&
        @claim.open_qty==VStockCommitmentTxn.where(commitment_id:@claim.id).sum(:qty_delta),"CLAIM_HISTORY")
      guard(@order.reload.issued_qty==@old_issued+@qty &&
        @order.issued_qty==ShipmentLine.where(outbound_line_id:@order.id).sum(:ship_qty) &&
        @order.issued_qty+@order.cancelled_qty+StockCommitment.where(outbound_line_id:@order.id).sum(:open_qty)<=@order.request_qty &&
        available==@prior,"SHIP_TOTAL")
    end
  end
end
