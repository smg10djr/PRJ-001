module BusinessEngine
  # 작업 지시(적치 PUTAWAY, 피킹 PICK)와 피킹 실행 처리.
  class Documents
    private

    # 지시 대상 상품의 가용 제어와 출발 구획을 번호 순으로 잠그고, 피킹이면 할당도 잠근다.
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

    # 작업 지시 한 줄을 검사한다. 출발지/도착지 위치 유형(피킹: 저장→출고 대기, 적치: 입고 대기→저장), 피킹은 할당 근거와 지시 합계 한도(ASSIGNED_LIMIT),
    # 적치는 입고 라인 근거와 입고 수량 한도(RECEIPT_LIMIT)를 확인한다.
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
        # P06-A (ADR-DEV-009 R02): 실제 도착 구획이 피킹 부족 실사 통제 중이면 안 된다.
        # 조회만 하며, 지시를 등록해도 구획이 새로 만들어지지는 않는다.
        target = StockSlice.find_by(warehouse_id:source.warehouse_id,owner_id:source.owner_id,product_id:source.product_id,
          location_id:dest.location_id,lot_id:source.lot_id,stock_status:"AVAILABLE")
        require_clear(target.id) if target
        tasks = WarehouseTaskLine.where(receipt_line_id:receipt.id)
        guard(tasks.sum(:request_qty)-tasks.sum(:cancelled_qty)+q<=receipt.confirmed_qty,"RECEIPT_LIMIT")
      end
    end
  end

  # 피킹 실행(PICK_EXECUTE).
  class Executor
    private

    # 피킹 출발·도착 구획에 걸린 할당을 번호 순으로 잠그고, 할당(@allocated)과 이미 피킹된 할당(@picked)을 찾는다.
    def lock_pick_claims(stub)
      @order = OutboundLine.find(StockCommitment.find(stub.commitment_id).outbound_line_id)
      @claims = StockCommitment.where(outbound_line_id:@order.id)
      ids = @claims.where(slice_id:[@from.id,@to.id]).order(:commitment_id).pluck(:commitment_id)
      ids.each { |id| StockCommitment.lock.find(id) }
      @allocated = @claims.find_by!(commitment_id:stub.commitment_id)
      @picked = @claims.find_by(slice_id:@to.id)
    end

    # 피킹 전 검사: 작업 상태, 할당 근거, 출발/도착 구획 조건, 작업 한도, 할당 잔량. 갱신 전 값(@prior, @old_*)은 사후 검증용으로 저장한다.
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

    # 성공한 PICK 사건만 이 작업의 완료 수량이 된다(취소·되돌림은 EX-001 범위 밖). 원장 이력으로 완료 수량이 맞는지 확인한다.
    def verify_completed_qty(expected)
      events = WorkEvent.where(task_line_id:@line.id,event_type:"PICK").select(:event_id)
      legs = VStockLedger.where(event_id:events)
      outbound = legs.where(leg_no:1, slice_id:@from.id, commitment_id:@allocated.id).sum(:qty_delta)
      inbound = legs.where(leg_no:2, slice_id:@to.id).sum(:qty_delta)
      guard(-outbound==expected && inbound==expected,"PICK_COMPLETED_MISMATCH")
    end

    # 구획별로 할당+보류가 보유 수량을 넘지 않고 구획 할당이 할당 잔량 합계와 같은지 확인한다(SLICE_CLAIMS).
    def check_slice_totals
      [@from,@to].each do |slice|
        held=StockHold.where(slice_id:slice.id,released_at:nil).sum(:hold_qty)
        guard(slice.allocated_qty+held<=slice.on_hand_qty &&
          slice.allocated_qty==StockCommitment.where(slice_id:slice.id).sum(:open_qty),"SLICE_CLAIMS")
      end
    end

    # 재고를 출발 구획에서 도착 구획으로 옮기고 할당을 이동한다. 도착 구획의 PICKED 할당은 없으면 새로 만든다.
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

    # 피킹 사후 검증: 원장·할당 이력이 기대 두 줄과 같고, 할당·구획 수량과 전체 합계(@prior)가 변하지 않았는지 확인한다.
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
