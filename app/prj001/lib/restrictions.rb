module BusinessEngine
  # 도착 라인의 입고 대기 구역(dock) 보관 잔량 계산.
  module Custody
    # 도착 라인의 보관 이동 이력에서 입고 대기 구역으로 들어온 수량 - 나간 수량(= 현재 보관 잔량).
    def dock_balance(line)
      moves=CustodyMovement.where(arrival_line_id:line.id)
      moves.where(to_location_id:line.dock_location_id).sum(:qty) -
        moves.where(from_location_id:line.dock_location_id).sum(:qty)
    end
  end

  # 반송(CUSTODY_RETURN) 처리: 검수 불합격분을 공급처로 돌려보낸다.
  class Documents
    private

    # 불합격 수량 중 아직 반송하지 않은 만큼만 반송할 수 있고(FAIL_LIMIT), 반송 뒤 보관 잔량이 정확히 줄었는지 확인한다(RETURN_BALANCE).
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

  # 보류(STOCK_HOLD / RELEASE_HOLD) 처리와 피킹 부족 보류의 통제. 재고 보유량은 바꾸지 않고 보류 수량만 늘리거나 줄인다.
  class Executor
    include Custody
    private

    # 피킹 부족(PICK_SHORTAGE)으로 아직 해제되지 않은 보류가 걸린 구획 번호 목록. 이 구획은 실사로 해소하기 전까지 움직일 수 없다.
    def blocked_ids
      StockHold.where(hold_reason:"PICK_SHORTAGE",released_at:nil).select(:slice_id)
    end

    # 구획이 부족 보류 통제 중이 아니어야 한다. 통제 중이면 COUNT_REQUIRED 로 거절한다.
    def require_clear(id)
      guard(!blocked_ids.where(slice_id:id).exists?,"COUNT_REQUIRED")
    end

    # 보류 대상 구획(또는 해제할 보류의 구획)에서 창고·화주·상품 범위를 읽는다.
    def hold_scope
      id=@i["slice_id"] || StockHold.find(@i.fetch("hold_id")).slice_id
      s=StockSlice.find(id)
      {warehouse_id:s.warehouse_id,owner_id:s.owner_id,product_id:s.product_id}
    end

    # 보류·해제 대상 구획(과 해제할 보류)을 잠그고 사건 해시를 만든다. 저장 위치의 가용 구획만 보류할 수 있다(HOLD_LOCATION).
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

    # 구획에서 아직 해제되지 않은 보류 수량 합계.
    def active_held
      StockHold.where(slice_id:@slice.id,released_at:nil).sum(:hold_qty)
    end

    # 보류 이력 검산: 할당+보류가 보유량을 넘지 않는지(HOLD_DRIFT), 보류마다 열린 사건·해제 사건과 수량·시각이 일치하는지(HOLD_HISTORY, RELEASE_HISTORY).
    def check_hold_history
      guard(@slice.allocated_qty+active_held<=@slice.on_hand_qty,"HOLD_DRIFT")
      # 이전에 해제된 보류까지 보류별로 대조한다. 실습용 검사이며 대량 처리 방식은 아니다.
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

    # 보류를 만든다. 부족 보류 사유는 서버 전용이라 요청으로 만들 수 없고(RESERVED_REASON), 가용 수량(보유-할당-보류)을 넘길 수 없다.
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

    # 보류를 해제한다. 이미 해제된 보류(ALREADY_RELEASED)와 부족 보류(실사로만 해제, COUNT_REQUIRED), 보류일보다 이른 해제일(RELEASE_DATE)은 거절한다.
    def release_hold(args)
      guard(args.fetch("hold_id")==@hold.id,"SCOPE")
      guard(@hold.released_at.nil?,"ALREADY_RELEASED")
      guard(@hold.hold_reason!="PICK_SHORTAGE","COUNT_REQUIRED")
      opened=WorkEvent.find_by!(hold_id:@hold.id,event_type:"HOLD")
      guard(@day>=opened.effective_date,"RELEASE_DATE")
      @delta= -@hold.hold_qty
    end

    # 보류·해제 사건을 기록한다. 해제 사건이면 보류 행의 해제 시각을 조건부로 한 번만 갱신한다(STALE_HOLD).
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

    # 보류 사후 검증: 보유·할당이 변하지 않았고, 보류 합계와 가용 수량이 기대대로 바뀌었으며, 원장 행이 생기지 않았는지 확인한다.
    def verify_hold
      guard(@slice.reload.values_at(:on_hand_qty,:allocated_qty)==@balances,"PHYSICAL_CHANGE")
      guard(active_held==@held+@delta && available==@prior-(blocked_ids.where(slice_id:@slice.id).exists? ? 0 : @delta),"AVAILABILITY_DRIFT")
      guard(!StockLedger.exists?(event_id:@event.id) && !VStockCommitmentTxn.exists?(event_id:@event.id),"HOLD_POSTING")
      check_hold_history
    end
  end
end

module BusinessEngine
  # 부족 보류의 실사 해소(SHORTAGE_COUNT): 실사 수량으로 보유량을 확정하고 보류를 해제하며 차이만큼 감모 사건(ADJUST_OUT)을 기록한다.
  class CountResolution < Executor
    private

    # 실행 범위는 보류 대상 구획에서 읽는다(요청 값이 아님).
    def scope = hold_scope

    # 열린 부족 보류와 구획을 잠그고 실사 수량이 허용 범위인지 확인한다(COUNT_VARIANCE).
    # ADR-DEV-028: 신고한 부족보다 더 모자라도 승인된 실사면 받는다. 다만 장부를 넘거나, 이 구획의 다른 할당과 보류를 채우지 못하는 수량은 거절한다.
    def lock_resources
      @hold=StockHold.find(@i.fetch("hold_id"))
      @slice=StockSlice.lock.find_by!(**@scope,slice_id:@hold.slice_id)
      @hold.lock!
      guard(@hold.hold_reason=="PICK_SHORTAGE" && !@hold.released_at,"NOT_OPEN_SHORTAGE")
      check_hold_history
      @prior=available
      @before={@slice.id=>@slice.on_hand_qty}
      @loss=@slice.on_hand_qty-@qty
      claimed=(@slice.allocated_qty+active_held-@hold.hold_qty).round(3)
      guard(@loss>=0 && @qty>=claimed,"COUNT_VARIANCE")
      @event_hash=@hash
      collision if WorkEvent.exists?(source_key:@source)
    end

    def resolve_count(args)
      # ADR-DEV-011: 등록·승인·저장된 증빙이 필수이며, 승인만 있는 경로는 없다.
      @actor=verify_count_evidence
      @delta= -@hold.hold_qty
      record_hold_event({"command_id"=>@cmd.id,"hold_id"=>@hold.id},
        kind:"RELEASE_HOLD",source:"#{@source}:RELEASE")
      return if @loss.zero?
      @event=WorkEvent.create!(event_id:uid,command_id:@cmd.id,source_key:"#{@source}:LOSS",
        payload_hash:@hash,effective_date:@day,event_type:"ADJUST_OUT")
      @legs=[[@slice,-@loss]]
      post(args.merge("event_id"=>@event.id))
    end

    # ADR-DEV-010: 부모 사건(SHORTAGE_COUNT)은 RELEASE_HOLD/ADJUST_OUT 이 @event 를 바꾸기 전에 확보한다.
    # 증빙 상태·범위·원장 위치·수량·승인자를 모두 확인한 뒤 증빙을 한 번만 소비한다.
    def verify_count_evidence
      id=@i.fetch("evidence_id")
      ev=stored_count_evidence("SHORTAGE_COUNT")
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
      guard(!CountEvidenceStore.legacy_use?(id,except_command:@cmd.id),"EVIDENCE_USED")
      CountEvidenceStore.consume!(id,purpose:"SHORTAGE_COUNT",event_id:@event.id,command_id:@cmd.id,
        event_type:@event.event_type,slice_id:@slice.id,approver_id:actor,hold_id:@hold.id,check_id:nil,
        loss_milli:(@loss*1000).to_i,counted_milli:ev[:counted_milli],approved_grant_id:ev[:approved_grant_id])
      actor
    end

    # 실사 해소 사후 검증: 보유량이 실사 수량과 같고 보류가 해제됐으며 원장 합계와 가용 수량이 맞는지 확인한다(COUNT_DRIFT).
    def verify
      @slice.reload
      check_hold_history
      guard(@slice.on_hand_qty==@qty && @hold.reload.released_at &&
        StockLedger.where(slice_id:@slice.id).sum(:on_hand_delta)==@qty &&
        available==@prior+@qty-@slice.allocated_qty-active_held,"COUNT_DRIFT")
    end

    # 계획서 실행 결과에 보류·증빙·실사 수량과 확인한 승인자(manager_id), 감모 수량을 덧붙인다.
    def run_steps(plan)
      super.merge(@i.slice("hold_id","evidence_id","counted_qty"),
        "manager_id"=>@actor,"loss_qty"=>@loss.to_s("F"))
    end
  end
end
