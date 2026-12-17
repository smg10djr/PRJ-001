module BusinessEngine
  module Custody
    def dock_balance(line)
      moves=CustodyMovement.where(arrival_line_id:line.id)
      moves.where(to_location_id:line.dock_location_id).sum(:qty) -
        moves.where(from_location_id:line.dock_location_id).sum(:qty)
    end
  end

  class Documents
    private

    def return_rejected(item)
      line=@locked.fetch(item.fetch("arrival_line_id"))
      q=BigDecimal(item.fetch("return_qty"))
      failed=Inspection.where(arrival_line_id:line.id,status:"ACTIVE").sum(:fail_qty)
      returned=CustodyMovement.where(arrival_line_id:line.id,move_type:"RETURN").sum(:qty)
      guard(q<=failed-returned,"FAIL_LIMIT")
      before=dock_balance(line)
      Rules.check!("CUSTODY",balance:before,qty:q)
      row=CustodyMovement.create!(custody_move_id:uid,arrival_line_id:line.id,
        from_location_id:line.dock_location_id,move_type:"RETURN",qty:q)
      guard(dock_balance(line)==before-q,"RETURN_BALANCE")
      row
    end
  end

  class Executor
    include Custody
    private

    def blocked_ids
      StockHold.where(hold_reason:"PICK_SHORTAGE",released_at:nil).select(:slice_id)
    end

    def require_clear(id)
      guard(!blocked_ids.where(slice_id:id).exists?,"COUNT_REQUIRED")
    end

    def hold_scope
      id=@i["slice_id"] || StockHold.find(@i.fetch("hold_id")).slice_id
      s=StockSlice.find(id)
      {warehouse_id:s.warehouse_id,owner_id:s.owner_id,product_id:s.product_id}
    end

    def lock_hold
      releasing=@kind=="RELEASE_HOLD"
      id=releasing ? StockHold.find(@i["hold_id"]).slice_id : @i.fetch("slice_id")
      @slice=StockSlice.lock.find_by!(**@scope,slice_id:id)
      @hold=StockHold.lock.find_by!(hold_id:@i["hold_id"],slice_id:id) if releasing
      @event_hash=digest([@kind,@source,@i.except("request_key","source_id").sort,id])
      collision if WorkEvent.exists?(source_key:@source)
      guard(@slice.stock_status=="AVAILABLE" && Location.find(@slice.location_id).location_type=="STORAGE","HOLD_LOCATION")
      @prior=available
      @balances=@slice.values_at(:on_hand_qty,:allocated_qty)
      @held=active_held
      check_hold_history
    end

    def active_held
      StockHold.where(slice_id:@slice.id,released_at:nil).sum(:hold_qty)
    end

    def check_hold_history
      guard(@slice.allocated_qty+active_held<=@slice.on_hand_qty,"HOLD_DRIFT")
      # Per-hold reconciliation, including older releases. A lab check, not a bulk strategy.
      StockHold.where(slice_id:@slice.id).each do |row|
        events=WorkEvent.where(hold_id:row.id)
        opening=events.find_by(event_type:"HOLD")
        closing=events.find_by(event_type:"RELEASE_HOLD")
        guard(opening && opening.hold_qty_delta==row.hold_qty,"HOLD_HISTORY")
        if row.released_at
          guard(closing && closing.hold_qty_delta == -row.hold_qty &&
            row.released_at==closing.posted_at && closing.effective_date>=opening.effective_date,"RELEASE_HISTORY")
        else
          guard(!closing,"RELEASE_HISTORY")
        end
      end
    end

    def hold_stock(args)
      guard(args.fetch("slice_id")==@slice.id,"SCOPE")
      require_clear(@slice.id)
      guard(args.fetch("hold_reason")!="PICK_SHORTAGE","RESERVED_REASON")
      @delta=args.fetch("qty")
      Rules.check!("FREE_QTY",on_hand:@slice.on_hand_qty,allocated:@slice.allocated_qty,held:@held,qty:@delta)
      Rules.check!("AVAILABLE",available:@prior,needed:@delta)
      @hold=StockHold.create!(hold_id:uid,slice_id:@slice.id,hold_qty:@delta,hold_reason:args.fetch("hold_reason"))
      {"hold_id"=>@hold.id}
    end

    def release_hold(args)
      guard(args.fetch("hold_id")==@hold.id,"SCOPE")
      guard(@hold.released_at.nil?,"ALREADY_RELEASED")
      guard(@hold.hold_reason!="PICK_SHORTAGE","COUNT_REQUIRED")
      opened=WorkEvent.find_by!(hold_id:@hold.id,event_type:"HOLD")
      guard(@day>=opened.effective_date,"RELEASE_DATE")
      @delta= -@hold.hold_qty
    end

    def record_hold_event(args)
      guard(args.fetch("hold_id")==@hold.id,"HOLD_LINK")
      @event=WorkEvent.create!(event_id:uid,command_id:args.fetch("command_id"),source_key:@source,
        payload_hash:@event_hash,effective_date:@day,event_type:@kind,hold_id:@hold.id,
        hold_qty_delta:@delta,posted_at:Time.current)
      if @kind=="RELEASE_HOLD"
        changed=StockHold.where(hold_id:@hold.id,released_at:nil).update_all(released_at:@event.reload.posted_at)
        guard(changed==1,"STALE_HOLD")
      end
      {"event_id"=>@event.id}
    end

    def verify_hold
      guard(@slice.reload.values_at(:on_hand_qty,:allocated_qty)==@balances,"PHYSICAL_CHANGE")
      guard(active_held==@held+@delta && available==@prior-(blocked_ids.where(slice_id:@slice.id).exists? ? 0 : @delta),"AVAILABILITY_DRIFT")
      guard(!StockLedger.exists?(event_id:@event.id) && !VStockCommitmentTxn.exists?(event_id:@event.id),"HOLD_POSTING")
      check_hold_history
    end
  end
end
