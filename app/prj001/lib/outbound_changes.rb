module BusinessEngine
  # 반출 주문 변경 명령 8종: 부족 담당 지정, 피킹 작업 취소, 검수 불합격 처분, 예약 해제, 할당 해제, 피킹 부족, 피킹 되돌림, 주문 취소.
  # 모두 주문 라인과 그 할당·구획을 잠그고 시작하며, 끝에 수량·이력 합계(check_totals)를 다시 검산해 어긋나면 롤백한다.
  class OutboundChanges < Executor
    # 이 클래스가 처리하는 명령 코드.
    CODES=%w[SHORTAGE_ASSIGN PICK_TASK_CANCEL CHECK_DISPOSE STOCK_UNRESERVE STOCK_DEALLOCATE PICK_SHORTAGE PICK_RETURN OUTBOUND_CANCEL].freeze

    private

    # 실행 범위(창고·화주·상품)는 요청이 아니라 주문 라인에서 읽는다.
    def scope
      row=OutboundLine.find(@i.fetch("outbound_line_id"))
      {warehouse_id:row.warehouse_id,owner_id:row.owner_id,product_id:row.product_id}
    end

    # 주문 헤더·라인, 할당(@rows, 미할당 풀 @pool), 구획을 번호 순으로 잠그고 사건 해시와 검산용 기대값(@expected_*)을 준비한다.
    # 피킹 부족이면 작업 라인·출발 구획을 확인하고 대체 저장 구획(@alternative)을 찾는다.
    def lock_resources
      @rights=@kind!="PICK_RETURN"
      @event_hash=digest([@code,@source,@i.except("request_key","source_id").sort])
      collision if WorkEvent.exists?(source_key:@source)
      stub=OutboundLine.find(@i["outbound_line_id"])
      @header=OutboundOrder.lock.find(stub.outbound_id)
      @order=OutboundLine.lock.find_by!(**@scope,outbound_id:@header.id,outbound_line_id:stub.id)
      guard(@kind=="SHORTAGE_ASSIGN" || %w[REQUESTED PARTIALLY_SHIPPED].include?(@header.status),"ORDER_CLOSED")
      @claims=StockCommitment.where(outbound_line_id:@order.id)
      ids=@claims.pluck(:slice_id).compact
      ids << @i["slice_id"] if @i["slice_id"]
      @slices=StockSlice.where(**@scope,slice_id:ids).order(:slice_id).lock.index_by(&:id)
      @rows=@claims.order(:commitment_id).lock.to_a
      @pool=@rows.find{|c| c.slice_id.nil?}
      @prior=available
      @issued=@order.issued_qty
      @expected=[]
      @hand_changes=Hash.new(0)
      @response={}
      @expected_available=@prior
      @expected_open=@claims.sum(:open_qty)
      @rows.each do |claim|
        guard(claim.attributes.symbolize_keys.slice(*@scope.keys)==@scope,"CLAIM_SCOPE")
        guard(@slices.key?(claim.slice_id),"CLAIM_SLICE") if claim.slice_id
      end
      if @kind=="PICK_SHORTAGE"
        @line=WarehouseTaskLine.lock.find(@i["task_line_id"])
        @task=WarehouseTask.lock.find(@line.task_id)
        @missing=assigned(@line.commitment_id)
        guard(@task.task_type=="PICK" && @task.warehouse_id==@scope[:warehouse_id] &&
          @task.owner_id==@scope[:owner_id] && %w[READY IN_PROGRESS].include?(@task.status) &&
          @missing.slice_id==@line.from_slice_id &&
          %w[READY IN_PROGRESS].include?(@line.status) && outstanding(@line)==@qty,"SHORT_BASIS")
        source=@slices.fetch(@missing.slice_id)
        require_clear(source.id)
        @excluded=source.on_hand_qty-source.allocated_qty-StockHold.where(slice_id:source.id,released_at:nil).sum(:hold_qty)
        @alternative=alternative(source)
        @slices[@alternative.id]=@alternative if @alternative
      end
      @before=@slices.transform_values(&:on_hand_qty)
      check_totals
    end

    # 번호의 할당이 구획에 배정된 상태(ALLOCATED)이고 잔량이 @qty 이상인지 확인하고 돌려준다(CLAIM_LIMIT).
    def assigned(id)
      c=@rows.find{|row| row.id==id}
      guard(c && c.commitment_stage=="ALLOCATED" && c.open_qty>=@qty,"CLAIM_LIMIT")
      c
    end

    # 작업 라인의 미완료 수량(요청 - 완료 - 취소).
    def outstanding(line)
      line.request_qty-line.completed_qty-line.cancelled_qty
    end

    # 할당에 걸린 작업 라인 중 미완료 수량이 남은 것(번호 순, 잠금).
    def pending(claim)
      WarehouseTaskLine.where(commitment_id:claim.id).order(:task_line_id).lock.to_a.select{|l| outstanding(l)>0}
    end

    # 피킹 작업 라인을 취소 수량만큼 취소한다.
    def pick_task_cancel(args)
      line=WarehouseTaskLine.lock.find(@i["task_line_id"])
      claim=assigned(line.commitment_id)
      guard(claim.slice_id==line.from_slice_id && WarehouseTask.find(line.task_id).task_type=="PICK","TASK_BASIS")
      cancel_task(line,@qty)
      @event.update!(task_line_id:line.id)
      @response.merge!("task_line_id"=>line.id,"cancelled_qty"=>@qty.to_s("F"))
    end

    # 작업 라인을 amount 만큼 취소한다. 일부면 취소 수량만 늘리고, 전부면 라인을 CANCELLED 로 바꾸고 형제 라인이 모두 끝났을 때 작업 상태도 DONE/CANCELLED 로 바꾼다.
    def cancel_task(line,amount=outstanding(line))
      guard(%w[READY IN_PROGRESS].include?(line.status),"TASK_STATUS")
      guard(amount.positive? && amount<=outstanding(line),"CANCEL_LIMIT")
      if amount<outstanding(line)
        line.update!(cancelled_qty:line.cancelled_qty+amount)
        return
      end
      line.update!(status:"CANCELLED",cancelled_qty:line.request_qty-line.completed_qty)
      task=WarehouseTask.lock.find(line.task_id)
      siblings=WarehouseTaskLine.where(task_id:task.id)
      unless siblings.where.not(status:%w[DONE CANCELLED]).exists?
        task.update!(status:siblings.where("completed_qty>0").exists? ? "DONE" : "CANCELLED")
      end
    end

    # 할당 수량을 amount 만큼 바꾼다(미할당 풀이면 상품 제어의 미할당 예약량). 원장의 기대 행(@expected)에 같은 변화를 기록한다.
    def adjust(claim,slice,amount)
      row=change_claim(claim,slice&.id,amount,@event.id,@expected.size+1)
      @expected << [@expected.size+1,slice&.id,row.id,0,amount]
      if slice
        slice.update!(allocated_qty:slice.allocated_qty+amount)
      else
        @ctrl.update!(unalloc_reserved_qty:@ctrl.unalloc_reserved_qty+amount)
      end
      row
    end

    # 예약 해제: 미할당 풀에서 @qty 만큼 줄인다(POOL). 그 수량으로 해소했던 부족 건은 다시 연다.
    def unreserve(args)
      guard(@pool && @pool.open_qty>=@qty,"POOL")
      adjust(@pool,nil,-@qty)
      @expected_open-=@qty
      @expected_available+=@qty
      reopened=reopen_cases(@qty)
      @response["reopened_case_ids"]=reopened unless reopened.empty?
      check_case_gap
    end

    # 할당 해제: 구획 할당에서 @qty 를 줄이고 미할당 풀로 돌린다. 작업 지시가 남아 있으면 먼저 취소해야 한다(TASK_ASSIGNED).
    def deallocate(args)
      row=assigned(@i["commitment_id"])
      guard(pending(row).sum{|l| outstanding(l)}<=row.open_qty-@qty,"TASK_ASSIGNED")
      @expected_available-=@qty if blocked_ids.where(slice_id:row.slice_id).exists?
      adjust(row,@slices.fetch(row.slice_id),-@qty)
      @response["commitment_id"]=adjust(@pool,nil,@qty).id
    end

    # 부족 전체를 채울 수 있는 다른 저장 위치의 가용 구획 하나를 찾는다(보류 중 구획 제외, 구획 번호 순).
    def alternative(source)
      return nil if @prior-@excluded<@qty
      storage=Location.where(warehouse_id:source.warehouse_id,location_type:"STORAGE").select(:location_id)
      StockSlice.where(**@scope,lot_id:source.lot_id,stock_status:"AVAILABLE",location_id:storage)
        .where.not(location_id:source.location_id).where.not(slice_id:blocked_ids)
        .joins("LEFT JOIN v_hold_sum h ON h.slice_id=stock_slice.slice_id")
        .where("round(on_hand_qty-allocated_qty-coalesce(h.hold_qty,0),3)>=?", @qty.to_f)
        .order(:slice_id).lock("FOR UPDATE OF stock_slice").first # P07-A: PostgreSQL cannot lock the grouped view side; SQLite ignores the clause
    end

    # 피킹 부족: 작업을 취소하고 부족분을 할당에서 빼 보류(PICK_SHORTAGE)로 묶는다. 대체 구획이 있으면 재할당(REALLOCATED)하고, 없으면 결정 대기(AWAITING_DECISION)다.
    def pick_shortage(args)
      source=@slices.fetch(@missing.slice_id)
      @expected_available-=@excluded
      cancel_task(@line)
      adjust(@missing,source,-@qty)
      # 부족분(의심 수량)은 이 트랜잭션 밖에서 자유 재고가 되지 않도록 바로 보류로 묶는다.
      hold=StockHold.create!(hold_id:uid,slice_id:source.id,hold_qty:@qty,hold_reason:"PICK_SHORTAGE")
      WorkEvent.create!(event_id:uid,command_id:@cmd.id,source_key:"#{@source}:HOLD",
        payload_hash:@event_hash,effective_date:@day,event_type:"HOLD",hold_id:hold.id,hold_qty_delta:@qty)
      @slice=source
      check_hold_history
      @response["case_id"]=open_case("PICK_SHORTAGE",@qty,hold:hold.id,slice:source.id,replaced:@alternative ? @qty : 0)
      @response.merge!("hold_id"=>hold.id,"short_qty"=>@qty.to_s("F"))
      @response["reservation_deficit"]=[-@expected_available,BigDecimal("0")].max.to_s("F")
      if @alternative
        target=@claims.find_by(slice_id:@alternative.id)
        guard(!target || target.commitment_stage=="ALLOCATED","STAGE")
        replacement=adjust(target,@alternative,@qty)
        @expected_available-=@qty
        @response.merge!("state"=>"REALLOCATED","commitment_id"=>replacement.id,"slice_id"=>@alternative.id)
      else
        @expected_open-=@qty
        @response["state"]="AWAITING_DECISION"
      end
    end

    # 주문 취소: 아직 예약되지 않은 수요부터 줄이고, 그다음 풀·할당 순으로 해제한다. 출고된 수량은 되돌리지 않으며, 피킹이 끝난 할당은 반송 처리가 필요하다(RETURN_REQUIRED).
    # 모든 라인이 끝나면 헤더를 CLOSED(출고 있음) 또는 CANCELLED 로 바꾼다.
    def outbound_cancel(args)
      remaining=@order.request_qty-@issued-@order.cancelled_qty
      guard(@qty<=remaining,"CANCEL_LIMIT")
      cover_cases("REDUCE",[@qty,remaining-@expected_open].min)
      release=[@expected_open-(remaining-@qty),0].max
      @rows.sort_by{|r| [r.slice_id ? 1 : 0,r.id]}.each do |row|
        break if release.zero?
        next if row.open_qty.zero? || row.commitment_stage=="PICKED"
        amount=[release,row.open_qty].min
        if row.slice_id
          tasks=pending(row)
          excess=tasks.sum{|l| outstanding(l)}-(row.open_qty-amount)
          tasks.reverse_each do |line|
            break unless excess.positive?
            take=[excess,outstanding(line)].min
            cancel_task(line,take)
            excess-=take
          end
        end
        adjust(row,@slices[row.slice_id],-amount)
        @expected_available+=amount unless row.slice_id && blocked_ids.where(slice_id:row.slice_id).exists?
        @expected_open-=amount
        release-=amount
      end
      guard(release.zero?,"RETURN_REQUIRED")
      @order.update!(cancelled_qty:@order.cancelled_qty+@qty)
      lines=OutboundLine.where(outbound_id:@header.id)
      remaining=lines.any?{|l| l.issued_qty+l.cancelled_qty<l.request_qty}
      unless remaining
        @header.update!(status:lines.where("issued_qty>0").exists? ? "CLOSED" : "CANCELLED")
      end
      @response["cancelled_qty"]=@qty.to_s("F")
    end

    # 피킹 되돌림: 피킹된 수량을 저장 위치의 구획으로 돌려보낸다. 불합격 수량은 격리되어 있어 돌릴 수 없고(FAIL_QUARANTINE), 합격 검수는 VOID_PASS 로 무효화한다.
    def pick_return(args)
      picked=@rows.find{|c| c.id==@i["commitment_id"]}
      guard(picked && picked.commitment_stage=="PICKED" && picked.open_qty>=@qty,"RETURN_LIMIT")
      source=@slices.fetch(picked.slice_id)
      dest=@slices[@i["slice_id"]]
      guard(dest && dest.stock_status=="AVAILABLE" && dest.lot_id==source.lot_id &&
        Location.find(dest.location_id).location_type=="STORAGE","RETURN_DESTINATION")
      require_clear(dest.id)
      checks=VCheckRemaining.where(commitment_id:picked.id,status:"ACTIVE").order(:check_id).to_a
      failed=checks.sum{|r| BigDecimal(r.fail_qty.to_s)}
      passed=checks.sum{|r| BigDecimal(r.remaining_qty.to_s)}
      guard(failed+passed<=picked.open_qty,"CHECK_DRIFT")
      guard(@qty<=picked.open_qty-failed,"FAIL_QUARANTINE")
      cancelled=[]
      left=@qty
      checks.each do |check|
        break if left.zero?
        free=BigDecimal(check.remaining_qty.to_s)
        guard(free>=0 && check.fail_qty>=0,"CHECK_DRIFT")
        next if free.zero?
        amount=[free,left].min
        CheckAction.create!(event_id:@event.id,check_id:check.check_id,action:"VOID_PASS",qty:amount)
        if free==amount && check.used_qty.zero? && check.fail_qty.zero?
          OutboundCheck.find(check.check_id).update!(status:"CANCELLED")
        end
        cancelled << check.check_id
        left-=amount
      end
      guard(checks.sum{|r| BigDecimal(r.reload.remaining_qty.to_s)}==passed-(@qty-left),"CHECK_DRIFT")
      target=@claims.find_by(slice_id:dest.id)
      guard(!target || target.commitment_stage=="ALLOCATED","STAGE")
      target ||= StockCommitment.create!(**@scope,commitment_id:uid,outbound_line_id:@order.id,
        slice_id:dest.id,commitment_stage:"ALLOCATED",open_qty:0)
      @legs=[[source,-@qty],[dest,@qty]]
      @leg_claims=[picked.id,target.id]
      post(args)
      @legs.each_with_index do |(slice,delta),index|
        row=[picked,target][index]
        change_claim(row,slice.id,delta,@event.id,index+1)
        @hand_changes[slice.id]=delta
        @expected << [index+1,slice.id,row.id,delta,delta]
      end
      @response.merge!("commitment_id"=>target.id,"cancelled_checks"=>cancelled)
    end

    # 검수 불합격분 처분. PASS 는 불합격 잔량만 줄이고, MISSING 은 분실로 출고 대기 구획에서 차감만 하며, DAMAGE 는 손상 구획으로, 그 밖은 원래 저장 구획으로 옮긴다.
    # 처분 수량은 불합격 잔량 이하여야 한다(FAIL_LIMIT).
    def dispose_check(args)
      check=OutboundCheck.lock.find(@i["check_id"])
      picked=@rows.find{|row| row.id==check.commitment_id}
      guard(check.status=="ACTIVE" && picked&.commitment_stage=="PICKED","CHECK_BASIS")
      balance=VCheckRemaining.find(check.id)
      failed=BigDecimal(balance.fail_qty.to_s)
      guard(@qty<=failed && failed<=picked.open_qty,"FAIL_LIMIT")
      action=@i["disposition"]
      # P06-B (ADR-DEV-009 R04 C안): MISSING 은 검증된 실사 증빙이 있어야 하며, 승인자 번호만으로는 차감하지 않는다.
      if action!="MISSING" && CountEvidenceStore.registered?(@i["evidence_id"])
        guard(false,"EVIDENCE_PURPOSE")   # ADR-DEV-010 #4: 실사 증빙 번호는 처분 근거로 쓸 수 없다
      end
      manager=action=="MISSING" ? verify_missing_evidence(check,picked) : approved_actor
      CheckAction.create!(event_id:@event.id,check_id:check.id,action:action,qty:@qty,
        evidence_id:@i["evidence_id"],manager_id:manager)
      guard(BigDecimal(balance.reload.fail_qty.to_s)==failed-@qty,"FAIL_DRIFT")
      @response.merge!("check_id"=>check.id,"disposition"=>action)
      return if action=="PASS"

      stage=@slices.fetch(picked.slice_id)
      @response["case_id"]=open_case(action,@qty,slice:picked.slice_id)
      @rights=false
      disposal_leg(stage,picked,-@qty)
      @expected_open-=@qty
      return if action=="MISSING"
      if action=="DAMAGE"
        key=@scope.merge(location_id:stage.location_id,lot_id:stage.lot_id,stock_status:"DAMAGED")
        dest=StockSlice.lock.find_by(key) || StockSlice.create!(**(StockSlice.column_names.include?("first_business_day") ? { first_business_day: @day } : {}), **key,slice_id:uid)
      else
        # 원래 저장 구획이 하나로 정해질 때만 안전하게 추정할 수 있다(AMBIGUOUS_ORIGIN).
        events=WorkEvent.where(event_type:"PICK",event_id:StockLedger.where(
          commitment_id:picked.id,leg_no:2).select(:event_id)).select(:event_id)
        origins=StockLedger.where(event_id:events,leg_no:1).distinct.pluck(:slice_id)
        guard(origins.one?,"AMBIGUOUS_ORIGIN")
        dest=@slices.fetch(origins.first)
        require_clear(dest.id)
        guard(dest.stock_status=="AVAILABLE" && dest.lot_id==stage.lot_id &&
          Location.find(dest.location_id).location_type=="STORAGE","RETURN_DESTINATION")
        @expected_available+=@qty
      end
      @slices[dest.id]=dest
      @before[dest.id]=dest.on_hand_qty
      disposal_leg(dest,nil,@qty)
      @response["slice_id"]=dest.id
    end

    # 증빙 출처는 서버 쪽 콜백(`evidence:`)이며 요청이 아니다. 요청의 evidence_id 는 조회 키일 뿐이다.
    # 증빙 소비는 재고를 차감하는 같은 CHECK_ACTION 행에 기록되므로, 증빙 사용·차감·원장·이력이 함께 확정되거나 함께 롤백된다.
    def verify_missing_evidence(check,picked)
      id=@i.fetch("evidence_id")
      stage=@slices.fetch(picked.slice_id)
      ev=stored_count_evidence("MISSING")
      guard(ev[:status]!="CONSUMED","EVIDENCE_USED")
      guard(ev[:status]=="APPROVED","EVIDENCE_STATE")
      guard(!CheckAction.where(evidence_id:id).exists?,"EVIDENCE_USED")   # 이전 처분에 쓰인 번호는 모두 사용한 것으로 본다
      guard(ev.values_at(:warehouse_id,:owner_id,:product_id)==@scope.values_at(:warehouse_id,:owner_id,:product_id) &&
        ev[:lot_id]==stage.lot_id && ev[:location_id]==stage.location_id && ev[:slice_id]==stage.id &&
        ev[:outbound_line_id]==@order.id && ev[:commitment_id]==picked.id && ev[:check_id]==check.id,"EVIDENCE_SCOPE")
      guard(ev[:ledger_mark]==StockLedger.where(slice_id:stage.id).maximum(:event_id),"EVIDENCE_STALE")
      # PASS 처분은 원장 사건 없이 불합격 잔량을 줄이므로 장부 수량을 다시 확인한다.
      guard(ev[:book_milli]==(BigDecimal(VCheckRemaining.find(check.id).fail_qty.to_s)*1000).to_i,"EVIDENCE_QTY")
      guard(ev[:qty].to_s.match?(/\A\d{1,12}(\.\d{1,3})?\z/) && BigDecimal(ev[:qty].to_s)==@qty,"EVIDENCE_QTY")
      guard(ev[:approver_id].is_a?(Integer) && ev[:approver_id].positive?,"MANAGER_REQUIRED")
      actor=approved_actor("evidence_id"=>id,"approver_id"=>ev[:approver_id],"slice_id"=>stage.id)
      guard(actor==ev[:approver_id],"MANAGER_REQUIRED")
      # ADR-DEV-010/011: 저장된 증빙은 원장을 쓰기 전에 이 트랜잭션 안의 조건부 UPDATE 한 번으로 소비한다.
      guard(!CountEvidenceStore.legacy_use?(id,except_command:@cmd.id),"EVIDENCE_USED")
      CountEvidenceStore.consume!(id,purpose:"MISSING",event_id:@event.id,command_id:@cmd.id,event_type:@event.event_type,
        slice_id:stage.id,approver_id:actor,hold_id:nil,check_id:check.id,
        loss_milli:(@qty*1000).to_i,counted_milli:ev[:counted_milli],approved_grant_id:ev[:approved_grant_id])
      actor
    end

    # 처분으로 구획 수량이 바뀌는 원장 한 줄(leg)을 기록하고 구획·할당 수량과 기대 행(@expected)을 갱신한다.
    def disposal_leg(slice,claim,delta)
      n=@expected.size+1
      amount=claim ? delta : 0
      apply_stock_change(event_id:@event.id,leg_no:n,slice_id:slice.id,commitment_id:claim&.id,
        on_hand_delta:delta,commitment_delta:amount)
      change_claim(claim,slice.id,delta,@event.id,n) if claim
      slice.update!(on_hand_qty:slice.on_hand_qty+delta,allocated_qty:slice.allocated_qty+amount,updated_at:Time.current)
      @hand_changes[slice.id]=delta
      @expected << [n,slice.id,claim&.id,delta,amount]
    end

    # 합계 검산: 미할당 예약량, 할당 잔량의 이력 합계, 작업 한도, 구획 위치 유형, 보유·할당·보류 합계, 주문 출고·취소 한도, 가용 수량이 기대값과 같은지 확인한다.
    def check_totals
      guard(@ctrl.reload.unalloc_reserved_qty==StockCommitment.where(**@scope,slice_id:nil).sum(:open_qty),"CTRL")
      @claims.reload.each do |c|
        guard(c.open_qty==StockLedger.where(commitment_id:c.id).sum(:commitment_delta),"CLAIM_HISTORY")
        next unless c.slice_id
        guard(pending(c).sum{|l| outstanding(l)}<=c.open_qty,"TASK_LIMIT")
        next if c.open_qty.zero?
        s=@slices.fetch(c.slice_id)
        expected=c.commitment_stage=="PICKED" ? "STAGING" : "STORAGE"
        guard(s.stock_status=="AVAILABLE" && Location.find(s.location_id).location_type==expected,"STAGE")
      end
      @slices.each_value do |s|
        s.reload
        held=StockHold.where(slice_id:s.id,released_at:nil).sum(:hold_qty)
        guard(s.on_hand_qty==@before.fetch(s.id)+@hand_changes[s.id] &&
          s.on_hand_qty==StockLedger.where(slice_id:s.id).sum(:on_hand_delta),"BALANCE")
        guard(s.allocated_qty==StockCommitment.where(slice_id:s.id).sum(:open_qty) &&
          s.allocated_qty+held<=s.on_hand_qty,"ALLOCATED")
      end
      guard(@order.reload.issued_qty==@issued && @issued==ShipmentLine.where(outbound_line_id:@order.id).sum(:ship_qty) &&
        @claims.sum(:open_qty)==@expected_open &&
        @issued+@order.cancelled_qty+@expected_open<=@order.request_qty,"ORDER_LIMIT")
      guard(available==@expected_available,"AVAILABILITY_DRIFT")
    end

    # 사후 검증: 원장 행이 기대한 목록(@expected)과 같은지 확인하고 합계를 다시 검산한다(EVENT_LEGS).
    def verify
      actual=StockLedger.where(event_id:@event.id).order(:leg_no)
        .pluck(:leg_no,:slice_id,:commitment_id,:on_hand_delta,:commitment_delta)
      guard(actual==@expected,"EVENT_LEGS")
      check_totals
    end

    # 계획서 실행 결과에 명령별 응답 필드(@response)를 덧붙인다.
    def run_steps(plan)
      super.merge(@response)
    end
  end
end
