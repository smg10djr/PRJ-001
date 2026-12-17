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

    def record_hold_event(args,kind:@kind,source:@source)
      guard(args.fetch("hold_id")==@hold.id,"HOLD_LINK")
      @event=WorkEvent.create!(event_id:uid,command_id:args.fetch("command_id"),source_key:source,
        payload_hash:@event_hash,effective_date:@day,event_type:kind,hold_id:@hold.id,
        hold_qty_delta:@delta,posted_at:Time.current)
      if kind=="RELEASE_HOLD"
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

module BusinessEngine
  class CountResolution < Executor
    private

    def scope = hold_scope

    def lock_resources
      @hold=StockHold.find(@i.fetch("hold_id"))
      @slice=StockSlice.lock.find_by!(**@scope,slice_id:@hold.slice_id)
      @hold.lock!
      guard(@hold.hold_reason=="PICK_SHORTAGE" && !@hold.released_at,"NOT_OPEN_SHORTAGE")
      check_hold_history
      @prior=available
      @before={@slice.id=>@slice.on_hand_qty}
      @loss=@slice.on_hand_qty-@qty
      guard(@loss.between?(0,@hold.hold_qty),"COUNT_VARIANCE")
      @event_hash=@hash
      collision if WorkEvent.exists?(source_key:@source)
    end

    def resolve_count(args)
      # Legacy path (no evidence source wired): approval callback only. With an evidence source, or for a number
      # that is registered count evidence, the evidence must verify and is consumed against the parent event.
      @actor=if @evidence || CountEvidenceStore.registered?(@i["evidence_id"])
        verify_count_evidence
      else
        approved_actor("book_qty"=>@slice.on_hand_qty.to_s("F"),"slice_id"=>@slice.id)
      end
      @delta= -@hold.hold_qty
      record_hold_event({"command_id"=>@cmd.id,"hold_id"=>@hold.id},
        kind:"RELEASE_HOLD",source:"#{@source}:RELEASE")
      return if @loss.zero?
      @event=WorkEvent.create!(event_id:uid,command_id:@cmd.id,source_key:"#{@source}:LOSS",
        payload_hash:@hash,effective_date:@day,event_type:"ADJUST_OUT")
      @legs=[[@slice,-@loss]]
      post(args.merge("event_id"=>@event.id))
    end

    # ADR-DEV-010: parent event (SHORTAGE_COUNT) is captured before RELEASE_HOLD/ADJUST_OUT replace @event.
    def verify_count_evidence
      id=@i.fetch("evidence_id")
      raw=@evidence&.call(id,@scope.dup.freeze)
      guard(raw.respond_to?(:to_h) && !raw.to_h.empty?,"EVIDENCE_REQUIRED")
      ev=raw.to_h.symbolize_keys
      guard(ev[:evidence_id]==id && ev[:kind]=="COUNT","EVIDENCE_REQUIRED")
      guard(!ev[:persistent] || ev[:purpose]=="SHORTAGE_COUNT","EVIDENCE_PURPOSE")
      guard(ev[:status]!="CONSUMED","EVIDENCE_USED")
      guard(ev[:status]=="APPROVED","EVIDENCE_STATE")
      guard(!CheckAction.where(evidence_id:id).exists?,"EVIDENCE_USED")
      guard(ev.values_at(:warehouse_id,:owner_id,:product_id)==@scope.values_at(:warehouse_id,:owner_id,:product_id) &&
        ev[:lot_id]==@slice.lot_id && ev[:location_id]==@slice.location_id && ev[:slice_id]==@slice.id &&
        ev[:hold_id]==@hold.id,"EVIDENCE_SCOPE")
      guard(ev[:ledger_mark]==StockLedger.where(slice_id:@slice.id).maximum(:event_id),"EVIDENCE_STALE")
      guard(ev[:counted_milli]==(@qty*1000).to_i && ev[:book_milli]==(@slice.on_hand_qty*1000).to_i &&
        ev[:approved_loss_milli]==(@loss*1000).to_i,"EVIDENCE_QTY")
      guard(ev[:approver_id].is_a?(Integer) && ev[:approver_id].positive?,"MANAGER_REQUIRED")
      actor=approved_actor("evidence_id"=>id,"approver_id"=>ev[:approver_id],"slice_id"=>@slice.id)
      guard(actor==ev[:approver_id],"MANAGER_REQUIRED")
      if ev[:persistent]
        guard(!CountEvidenceStore.legacy_use?(id,except_command:@cmd.id),"EVIDENCE_USED")
        CountEvidenceStore.consume!(id,purpose:"SHORTAGE_COUNT",event_id:@event.id,command_id:@cmd.id,
          event_type:@event.event_type,slice_id:@slice.id,approver_id:actor,hold_id:@hold.id,check_id:nil,
          loss_milli:(@loss*1000).to_i,counted_milli:ev[:counted_milli])
      end
      actor
    end

    def verify
      @slice.reload
      check_hold_history
      guard(@slice.on_hand_qty==@qty && @hold.reload.released_at &&
        StockLedger.where(slice_id:@slice.id).sum(:on_hand_delta)==@qty &&
        available==@prior+@qty-@slice.allocated_qty-active_held,"COUNT_DRIFT")
    end

    def run_steps(plan)
      super.merge(@i.slice("hold_id","evidence_id","counted_qty"),
        "manager_id"=>@actor,"loss_qty"=>@loss.to_s("F"))
    end
  end
end
