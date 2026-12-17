module BusinessEngine
  class OutboundChanges < Executor
    CODES=%w[SHORTAGE_ASSIGN PICK_TASK_CANCEL CHECK_DISPOSE STOCK_UNRESERVE STOCK_DEALLOCATE PICK_SHORTAGE PICK_RETURN OUTBOUND_CANCEL].freeze

    private

    def scope
      row=OutboundLine.find(@i.fetch("outbound_line_id"))
      {warehouse_id:row.warehouse_id,owner_id:row.owner_id,product_id:row.product_id}
    end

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

    def assigned(id)
      c=@rows.find{|row| row.id==id}
      guard(c && c.commitment_stage=="ALLOCATED" && c.open_qty>=@qty,"CLAIM_LIMIT")
      c
    end

    def outstanding(line)
      line.request_qty-line.completed_qty-line.cancelled_qty
    end

    def pending(claim)
      WarehouseTaskLine.where(commitment_id:claim.id).order(:task_line_id).lock.to_a.select{|l| outstanding(l)>0}
    end

    def pick_task_cancel(args)
      line=WarehouseTaskLine.lock.find(@i["task_line_id"])
      claim=assigned(line.commitment_id)
      guard(claim.slice_id==line.from_slice_id && WarehouseTask.find(line.task_id).task_type=="PICK","TASK_BASIS")
      cancel_task(line,@qty)
      @event.update!(task_line_id:line.id)
      @response.merge!("task_line_id"=>line.id,"cancelled_qty"=>@qty.to_s("F"))
    end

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

    def unreserve(args)
      guard(@pool && @pool.open_qty>=@qty,"POOL")
      adjust(@pool,nil,-@qty)
      @expected_open-=@qty
      @expected_available+=@qty
    end

    def deallocate(args)
      row=assigned(@i["commitment_id"])
      guard(pending(row).sum{|l| outstanding(l)}<=row.open_qty-@qty,"TASK_ASSIGNED")
      @expected_available-=@qty if blocked_ids.where(slice_id:row.slice_id).exists?
      adjust(row,@slices.fetch(row.slice_id),-@qty)
      @response["commitment_id"]=adjust(@pool,nil,@qty).id
    end

    # A single different storage location must cover the whole shortage.
    def alternative(source)
      return nil if @prior-@excluded<@qty
      storage=Location.where(warehouse_id:source.warehouse_id,location_type:"STORAGE").select(:location_id)
      StockSlice.where(**@scope,lot_id:source.lot_id,stock_status:"AVAILABLE",location_id:storage)
        .where.not(location_id:source.location_id).where.not(slice_id:blocked_ids)
        .joins("LEFT JOIN v_hold_sum h ON h.slice_id=stock_slice.slice_id")
        .where("round(on_hand_qty-allocated_qty-coalesce(h.hold_qty,0),3)>=?", @qty.to_f)
        .order(:slice_id).lock.first
    end

    def pick_shortage(args)
      source=@slices.fetch(@missing.slice_id)
      @expected_available-=@excluded
      cancel_task(@line)
      adjust(@missing,source,-@qty)
      # The suspect units never become free stock outside this transaction.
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

    # Unreserved demand first, then pooled and allocated rights. Never undo shipment.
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

    def dispose_check(args)
      check=OutboundCheck.lock.find(@i["check_id"])
      picked=@rows.find{|row| row.id==check.commitment_id}
      guard(check.status=="ACTIVE" && picked&.commitment_stage=="PICKED","CHECK_BASIS")
      balance=VCheckRemaining.find(check.id)
      failed=BigDecimal(balance.fail_qty.to_s)
      guard(@qty<=failed && failed<=picked.open_qty,"FAIL_LIMIT")
      action=@i["disposition"]
      # P06-B (ADR-DEV-009 R04 C plan): MISSING needs verified count evidence; an approver number alone never deducts.
      if action!="MISSING" && CountEvidenceStore.registered?(@i["evidence_id"])
        guard(false,"EVIDENCE_PURPOSE")   # ADR-DEV-010 #4: a count evidence number is never a disposition basis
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
        dest=StockSlice.lock.find_by(key) || StockSlice.create!(**key,slice_id:uid)
      else
        # Only a unique original storage slice can be inferred safely.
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

    # The evidence source is a server-side callback (`evidence:`), never the request. The request evidence_id
    # is only a lookup key. Consumption is recorded by the same CHECK_ACTION row that deducts the stock, so
    # evidence use, deduction, ledger and history commit or roll back together.
    def verify_missing_evidence(check,picked)
      id=@i.fetch("evidence_id")
      stage=@slices.fetch(picked.slice_id)
      raw=@evidence&.call(id,@scope.dup.freeze)
      guard(raw.respond_to?(:to_h) && !raw.to_h.empty?,"EVIDENCE_REQUIRED")
      ev=raw.to_h.symbolize_keys
      guard(ev[:evidence_id]==id && ev[:kind]=="COUNT","EVIDENCE_REQUIRED")
      guard(!ev[:persistent] || ev[:purpose]=="MISSING","EVIDENCE_PURPOSE")
      guard(ev[:status]!="CONSUMED","EVIDENCE_USED")
      guard(ev[:status]=="APPROVED","EVIDENCE_STATE")
      guard(!CheckAction.where(evidence_id:id).exists?,"EVIDENCE_USED")   # any earlier disposition counts as use
      guard(ev.values_at(:warehouse_id,:owner_id,:product_id)==@scope.values_at(:warehouse_id,:owner_id,:product_id) &&
        ev[:lot_id]==stage.lot_id && ev[:location_id]==stage.location_id && ev[:slice_id]==stage.id &&
        ev[:outbound_line_id]==@order.id && ev[:commitment_id]==picked.id && ev[:check_id]==check.id,"EVIDENCE_SCOPE")
      guard(ev[:ledger_mark]==StockLedger.where(slice_id:stage.id).maximum(:event_id),"EVIDENCE_STALE")
      # A PASS disposition lowers the failed remainder without a ledger event, so the book quantity is re-checked.
      guard(!ev[:persistent] || ev[:book_milli]==(BigDecimal(VCheckRemaining.find(check.id).fail_qty.to_s)*1000).to_i,"EVIDENCE_QTY")
      guard(ev[:qty].to_s.match?(/\A\d{1,12}(\.\d{1,3})?\z/) && BigDecimal(ev[:qty].to_s)==@qty,"EVIDENCE_QTY")
      guard(ev[:approver_id].is_a?(Integer) && ev[:approver_id].positive?,"MANAGER_REQUIRED")
      actor=approved_actor("evidence_id"=>id,"approver_id"=>ev[:approver_id],"slice_id"=>stage.id)
      guard(actor==ev[:approver_id],"MANAGER_REQUIRED")
      if ev[:persistent]
        # ADR-DEV-010: stored evidence is consumed by one conditional UPDATE in this transaction, before any ledger write.
        guard(!CountEvidenceStore.legacy_use?(id,except_command:@cmd.id),"EVIDENCE_USED")
        CountEvidenceStore.consume!(id,purpose:"MISSING",event_id:@event.id,command_id:@cmd.id,event_type:@event.event_type,
          slice_id:stage.id,approver_id:actor,hold_id:nil,check_id:check.id,
          loss_milli:(@qty*1000).to_i,counted_milli:ev[:counted_milli])
      end
      actor
    end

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

    def verify
      actual=StockLedger.where(event_id:@event.id).order(:leg_no)
        .pluck(:leg_no,:slice_id,:commitment_id,:on_hand_delta,:commitment_delta)
      guard(actual==@expected,"EVENT_LEGS")
      check_totals
    end

    def run_steps(plan)
      super.merge(@response)
    end
  end
end
