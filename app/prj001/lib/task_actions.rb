module BusinessEngine
  class Documents
    private

    def lock_task_inputs
      lines = @i.fetch("lines")
      ids = lines.map { |r| r["from_slice_id"] }.uniq.sort
      keys = ids.map { |id| StockSlice.find_by!(**@scope,slice_id:id).product_id }.uniq.sort
      keys.each { |product| StockAvailCtrl.lock.find_by!(**@scope,product_id:product) }
      @sources = ids.to_h { |id| [id,StockSlice.lock.find_by!(**@scope,slice_id:id)] }
      if @task_kind=="PICK"
        lines.map { |r| r["commitment_id"] }.uniq.sort.each { |id| StockCommitment.lock.find(id) }
      end
    end

    def validate_instruction(item)
      source = @sources.fetch(item["from_slice_id"])
      dest = Location.find_by!(warehouse_id:source.warehouse_id,location_id:item["to_location_id"])
      picking = @task_kind=="PICK"
      guard(source.stock_status=="AVAILABLE" &&
        Location.find(source.location_id).location_type==(picking ? "STORAGE" : "RECEIVING"),"SOURCE")
      guard(dest.location_type==(picking ? "STAGING" : "STORAGE"),"DESTINATION")
      q = BigDecimal(item["request_qty"])
      if picking
        require_clear(source.id)
        claim = StockCommitment.find(item["commitment_id"])
        guard(claim.slice_id==source.id && claim.commitment_stage=="ALLOCATED","PICK_BASIS")
        tasks = WarehouseTaskLine.where(commitment_id:claim.id)
        pending = tasks.sum(:request_qty)-tasks.sum(:completed_qty)-tasks.sum(:cancelled_qty)
        guard(pending+q<=claim.open_qty,"ASSIGNED_LIMIT")
      else
        receipt = ReceiptLine.find(item["receipt_line_id"])
        guard(receipt.slice_id==source.id,"BASIS")
        # P06-A (ADR-DEV-009 R02): the real destination slice must not be under pick-shortage count control.
        # Lookup only; registering an instruction never creates a slice.
        target = StockSlice.find_by(warehouse_id:source.warehouse_id,owner_id:source.owner_id,product_id:source.product_id,
          location_id:dest.location_id,lot_id:source.lot_id,stock_status:"AVAILABLE")
        require_clear(target.id) if target
        tasks = WarehouseTaskLine.where(receipt_line_id:receipt.id)
        guard(tasks.sum(:request_qty)-tasks.sum(:cancelled_qty)+q<=receipt.confirmed_qty,"RECEIPT_LIMIT")
      end
    end
  end

  class Executor
    private

    def lock_pick_claims(stub)
      @order = OutboundLine.find(StockCommitment.find(stub.commitment_id).outbound_line_id)
      @claims = StockCommitment.where(outbound_line_id:@order.id)
      ids = @claims.where(slice_id:[@from.id,@to.id]).order(:commitment_id).pluck(:commitment_id)
      ids.each { |id| StockCommitment.lock.find(id) }
      @allocated = @claims.find_by!(commitment_id:stub.commitment_id)
      @picked = @claims.find_by(slice_id:@to.id)
    end

    def check_pick(args)
      require_clear(@from.id)
      guard(args.values_at("task_line_id","qty")==[@line.id,@qty],"BASIS")
      guard(@task.task_type=="PICK" && %w[READY IN_PROGRESS].include?(@task.status) &&
        %w[READY IN_PROGRESS].include?(@line.status),"TASK_STATUS")
      guard(@allocated.id==@line.commitment_id && @allocated.slice_id==@from.id &&
        @allocated.commitment_stage=="ALLOCATED","PICK_BASIS")
      guard(!@picked || @picked.commitment_stage=="PICKED","PICK_STAGE")
      guard(@from.stock_status=="AVAILABLE" && Location.find(@from.location_id).location_type=="STORAGE","SOURCE")
      guard(@from.lot_id==@to.lot_id && @from.id!=@to.id,"IDENTITY")
      @done = @line.completed_qty+@qty
      @limit = @line.request_qty-@line.cancelled_qty
      Rules.check!("TASK_LIMIT",done:@done,limit:@limit)
      guard(@allocated.open_qty>=@qty && @from.allocated_qty>=@qty,"CLAIM_LIMIT")
      verify_completed_qty(@line.completed_qty)
      @prior = available
      @prior_open = @claims.sum(:open_qty)
      @old_claim = [@allocated.open_qty,@picked&.open_qty || 0]
      @old_alloc = [@from.allocated_qty,@to.allocated_qty]
      check_slice_totals
    end

    # Only successful PICK events contribute to this task. Reversals are outside EX-001.
    def verify_completed_qty(expected)
      events = WorkEvent.where(task_line_id:@line.id,event_type:"PICK").select(:event_id)
      legs = VStockLedger.where(event_id:events)
      outbound = legs.where(leg_no:1, slice_id:@from.id, commitment_id:@allocated.id).sum(:qty_delta)
      inbound = legs.where(leg_no:2, slice_id:@to.id).sum(:qty_delta)
      guard(-outbound==expected && inbound==expected,"PICK_COMPLETED_MISMATCH")
    end

    def check_slice_totals
      [@from,@to].each do |slice|
        held=StockHold.where(slice_id:slice.id,released_at:nil).sum(:hold_qty)
        guard(slice.allocated_qty+held<=slice.on_hand_qty &&
          slice.allocated_qty==StockCommitment.where(slice_id:slice.id).sum(:open_qty),"SLICE_CLAIMS")
      end
    end

    def pick_stock(args)
      guard(args.values_at("event_id","task_line_id","qty")==[@event.id,@line.id,@qty],"PICK_ARGUMENT")
      @picked ||= StockCommitment.create!(**@scope,commitment_id:uid,outbound_line_id:@order.id,
        slice_id:@to.id,commitment_stage:"PICKED",open_qty:0)
      @leg_claims=[@allocated.id,@picked.id]
      post(args)
      change_claim(@allocated,@from.id,-@qty,@event.id,1)
      change_claim(@picked,@to.id,@qty,@event.id,2)
      {"commitment_id"=>@picked.id}
    end

    def verify_pick
      actual=StockLedger.where(event_id:@event.id).order(:leg_no).pluck(:leg_no,:commitment_id,:on_hand_delta)
      history=VStockCommitmentTxn.where(event_id:@event.id).order(:leg_no).pluck(:leg_no,:commitment_id,:qty_delta)
      expected=[[1,@allocated.id,-@qty],[2,@picked.id,@qty]]
      guard(actual==expected && history==expected,"PICK_HISTORY")
      [@allocated,@picked].each_with_index do |claim,index|
        delta=expected[index].last
        guard(claim.reload.open_qty==@old_claim[index]+delta &&
          claim.open_qty==VStockCommitmentTxn.where(commitment_id:claim.id).sum(:qty_delta),"CLAIM_HISTORY")
        guard(@legs[index].first.allocated_qty==@old_alloc[index]+delta,"PICK_ALLOCATION")
      end
      verify_completed_qty(@line.completed_qty)
      check_slice_totals
      guard(@claims.sum(:open_qty)==@prior_open && available==@prior,"PICK_TOTALS")
    end
  end
end
