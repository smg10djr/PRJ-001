require_relative "rules"
require_relative "plan"
require "active_record"
require "yaml"
require "digest"
require "json"
require "bigdecimal"
require "date"

module BusinessEngine
  class Error < StandardError; end
  # Fixed table allowlist. No model or method names come from client input.
  %w[shortage_entry:case_id,event_id v_shortage_status:case_id check_action:event_id,check_id outbound_order:outbound_id outbound_check:check_id shipment:shipment_id
     shipment_line:shipment_id,seq_no ship_check_use:shipment_id,seq_no,check_id v_check_remaining:check_id inbound_order:inbound_id inbound_line:inbound_line_id arrival:arrival_id be_doc_request:request_id
     product:product_id lot:lot_id party:party_id warehouse:warehouse_id command_receipt:command_id work_event:event_id stock_slice:slice_id
     stock_ledger:event_id,leg_no stock_avail_ctrl:warehouse_id,owner_id,product_id
     stock_hold:hold_id receipt:receipt_id receipt_line:receipt_line_id
     custody_movement:custody_move_id warehouse_task:task_id warehouse_task_line:task_line_id
     location:location_id arrival_line:arrival_line_id inspection:inspection_id
     outbound_line:outbound_line_id stock_commitment:commitment_id v_stock_ledger:event_id,leg_no v_stock_commitment_txn:event_id,leg_no
     v_availability:warehouse_id,owner_id,product_id be_period:business_day].each do |entry|
    table, key = entry.split(":")
    model = const_set(table.camelize, Class.new(ActiveRecord::Base))
    model.table_name = table
    model.primary_key = key.include?(",") ? key.split(",") : key
  end

  class ArrivalLine
    belongs_to :arrival, class_name: "BusinessEngine::Arrival", foreign_key: :arrival_id
    delegate :warehouse_id, :dock_location_id, to: :arrival
  end

  class Executor
    attr_writer :approval, :evidence

    # The server verifies actor, evidence, scope and normalized facts.
    def approved_actor(facts={})
      actor=@approval&.call(@code,@scope.dup.freeze,@i.deep_dup.merge(facts).merge("command_id"=>@cmd&.command_id).freeze)
      guard(actor.is_a?(Integer) && actor.positive?,"MANAGER_REQUIRED")
      actor
    end

    # ADR-DEV-011: count evidence is accepted only when the server's source answers with a persistent row that also
    # exists, with identical content, in COUNT_EVIDENCE (read inside this transaction). The `persistent` flag and the
    # source answer alone are never trusted. No source, no answer, a lookup error or a forged answer all refuse.
    # Database errors (for example SQLite BUSY) are not turned into a refusal so the caller can retry the same key.
    def stored_count_evidence(purpose)
      id=@i.fetch("evidence_id")
      raw=begin
        @evidence&.call(id,@scope.dup.freeze)
      rescue Error, ActiveRecord::ActiveRecordError
        raise
      rescue StandardError
        nil
      end
      guard(raw.respond_to?(:to_h) && !raw.to_h.empty?,"EVIDENCE_REQUIRED")
      ev=raw.to_h.symbolize_keys
      guard(ev[:evidence_id]==id && ev[:kind]=="COUNT" && ev[:persistent]==true,"EVIDENCE_REQUIRED")
      guard(ev[:purpose]==purpose,"EVIDENCE_PURPOSE")
      stored=CountEvidenceStore.lookup(id)
      guard(stored,"EVIDENCE_REQUIRED")
      guard(stored[:purpose]==purpose,"EVIDENCE_PURPOSE")
      guard(ev==stored,"EVIDENCE_REQUIRED")
      stored
    end

    def self.call(code, input, authorize:, business_day: nil, partial_policy: nil, approval: nil, evidence: nil)
      authorize = ExecutionPolicy.wrap(authorize)
      if code=="RECEIPT_CONFIRM" && input.is_a?(Hash) && (input.key?(:lines) || input.key?("lines"))
        return ReceiptDocument.new.run(code,input,authorize,business_day)
      end
      return Documents.new.run(code,input,authorize,business_day) if Documents::MANIFEST.key?(code)
      engine=OutboundChanges::CODES.include?(code) ? OutboundChanges : Executor
      engine=CountResolution if code=="SHORTAGE_COUNT"
      instance=engine.new
      instance.approval=approval
      instance.evidence=evidence
      instance.run(code, input, authorize, business_day, partial_policy)
    end

    # Receipt batches report every document. Other scenarios retain fail-fast behavior.
    def self.batch(code, items, authorize:, business_day: nil, partial_policy: nil)
      raise Error, "BATCH_SIZE" unless items.is_a?(Array) && (1..100).cover?(items.size)
      return ReceiptDocument.process(items,authorize,business_day) if code=="RECEIPT_CONFIRM"
      items.map { |input| call(code, input, authorize:authorize, business_day:business_day, partial_policy:partial_policy) }
    end

    def run(code, input, authorize, business_day=nil, partial_policy=nil)
      @policy = ExecutionPolicy.wrap(authorize)
      @business_day = business_day
      @code = code
      plan = Plan.load(code)
      @kind, fields = Plan::FLOWS.fetch(code)
      @rights = %w[RESERVE ALLOCATE].include?(@kind)
      names = plan.fetch("inputs")
      guard(input.is_a?(Hash),"FIELDS")
      @i = input.stringify_keys
      if @kind=="CHECK_DISPOSE"
        guard(%w[PASS DAMAGE WRONG_PICK MISSING].include?(@i["disposition"]),"DISPOSITION")
      end
      if @kind=="RESERVE"
        guard((@i.keys & %w[lot_id required_lot_id]).empty?,"LOT_UNSUPPORTED")
      end
      guard(input.size == names.size && @i.keys.sort == names.sort, "FIELDS")
      %w[request_key source_id].each { |k| guard(/\A[A-Za-z0-9_-]{1,100}\z/.match?(@i[k].to_s) && @i[k].is_a?(String), "KEY") }
      @restriction=%w[HOLD RELEASE_HOLD].include?(@kind)
      fields.select { |field| field.end_with?("_id") }.each { |k| guard(@i[k].is_a?(Integer) && @i[k].between?(1,10**19-1), "ID") }
      if @kind=="HOLD"
        reason=@i["hold_reason"]
        guard(reason.is_a?(String) && /\A[A-Z][A-Z0-9_]{0,39}\z/.match?(reason),"HOLD_REASON")
      end
      if fields.last.end_with?("_qty")
        val = @i[fields.last]
        guard((val.is_a?(String) || val.is_a?(Integer)) && /\A\d{1,12}(\.\d{1,3})?\z/.match?(val.to_s), "PRECISION")
        @qty = BigDecimal(val.to_s)
        guard(@qty.positive? || fields.last=="counted_qty", "QTY")
        @i[fields.last] = @qty.to_s("F")
      end
      @day = parse_day(@i["effective_date"])
      @source = "WMS:" + @i["source_id"]
      @key = {source_system: "WMS", request_key: @i["request_key"]}
      @hash = digest([code, plan.fetch("version"), @i.except("request_key").sort])
      @receipt = code == "RECEIPT_CONFIRM"
      @db = ActiveRecord::Base.connection
      guard(!@db.transaction_open?, "OUTER_TRANSACTION")
      guard(@db.adapter_name == "SQLite", "UNSUPPORTED_LAB_DATABASE")
      ActiveRecord::Base.uncached do
        @scope = scope
        guard(@policy.call(code, @scope.dup.freeze) == true, "DENIED")
        if @kind=="RESERVE" && partial_policy
          @partial=partial_policy.call(@scope.dup.freeze,@i.fetch("outbound_line_id"))==true
        end
        execute(plan)
      end
    end

    private

    def parse_day(value)
      guard(value.is_a?(String) && /\A\d{4}-\d\d-\d\d\z/.match?(value), "DATE")
      Date.iso8601(value)
    rescue Date::Error
      raise Error, "DATE"
    end

    # Only the server supplies business_day. Single-day SQLite fixtures
    # may omit it. Never infer today's date from the set of OPEN periods.
    def ensure_open_period!(target=nil, planning: false)
      today = if @business_day.nil?
        days = BePeriod.limit(2).pluck(:business_day)
        guard(days.first, "PERIOD_MISSING")
        guard(days.one?, "PERIOD_AMBIGUOUS")
        days.first
      else
        parse_day(@business_day.to_s)
      end
      day = target || today
      guard(day == today || (planning && day > today), "PERIOD_MISMATCH")
      period = BePeriod.lock.find_by(business_day: day)
      guard(period, "PERIOD_MISSING")
      guard(period.status == "OPEN", "CLOSED")
      day
    end

    def guard(ok, reason)
      raise Error, reason unless ok
    end

    def digest(value) = Digest::SHA256.hexdigest(JSON.generate(value))
    def uid
      @db.execute("INSERT INTO lab_seq DEFAULT VALUES")
      @db.select_value("SELECT last_insert_rowid()").to_i
    end

    def scope
      return hold_scope if @restriction
      if @rights || @kind=="SHIP"
        r = OutboundLine.find(@i["outbound_line_id"])
        {warehouse_id:r.warehouse_id, owner_id:r.owner_id, product_id:r.product_id}
      elsif @receipt
        a = ArrivalLine.find(@i["arrival_line_id"])
        guard(a.actual_product_id.present?,"UNKNOWN_PRODUCT")
        {warehouse_id: a.warehouse_id, owner_id: a.owner_id, product_id: a.actual_product_id}
      else
        s = StockSlice.find(WarehouseTaskLine.find(@i["task_line_id"]).from_slice_id)
        {warehouse_id: s.warehouse_id, owner_id: s.owner_id, product_id: s.product_id}
      end
    end

    def replay(row)
      guard(row.payload_hash == @hash, "REQUEST_CONFLICT")
      guard(row.result_data.present?, "INCOMPLETE")
      JSON.parse(row.result_data)
    end

    def execution_scopes = [@scope]

    # D9: after a request-key conflict the failed transaction has ended; replay in a NEW transaction with the full
    # policy sequence. Without an existing row the conflict is not a replay and the caller re-raises.
    def replay_after_conflict(model, resource, scopes)
      ActiveRecord::Base.transaction do
        @policy.begin_attempt!(@code, resource, scopes)
        existing = model.find_by(@key)
        next nil unless existing
        @policy.authorize_replay!(resource, existing, scopes)
        result = replay(existing)
        @policy.record_replay!(resource, existing)
        result
      end
    end

    def execute(plan)
      scopes = execution_scopes
      ActiveRecord::Base.transaction do
        @policy.begin_attempt!(@code, :command, scopes)
        existing = CommandReceipt.find_by(@key)
        if existing
          @policy.authorize_replay!(:command, existing, scopes)
          result = replay(existing)
          @policy.record_replay!(:command, existing)
          next result
        end
        @cmd = CommandReceipt.create!(**@key, command_id: uid, payload_hash: @hash)
        ensure_open_period!(@day)
        result = apply_plan(plan)
        result.merge!("scenario"=>@code, "version"=>plan["version"])
        guard(CommandReceipt.where(command_id: @cmd.command_id, result_data: nil)
          .update_all(result_data: JSON.generate(result)) == 1, "RESULT")
        @policy.record_success!(:command, @cmd.reload, scopes)
        result
      end
    rescue ActiveRecord::RecordNotUnique
      # Only after the failed transaction has fully rolled back.
      replayed = replay_after_conflict(CommandReceipt, :command, scopes)
      return replayed if replayed
      collision if @event_hash && WorkEvent.exists?(source_key: @source)
      raise
    end

    def apply_plan(plan)
      @ctrl = StockAvailCtrl.lock.find_by!(@scope)
      lock_resources
      guard(scope == @scope, "STALE_SCOPE")
      if @kind=="RESERVE"
        requested=@qty
        # Check the full request against the order before trimming for supply.
        Rules.check!("ORDER_LIMIT",issued:@order.issued_qty,cancelled:@order.cancelled_qty,
          open:@prior_open,qty:requested,requested:@order.request_qty)
        @qty=[requested,@prior].min if @partial && @prior.positive?
        result=run_steps(plan)
        return result.merge(track_reservation(requested)).merge("reserved_qty"=>@qty.to_s("F"),"short_qty"=>(requested-@qty).to_s("F"))
      end
      run_steps(plan)
    end

    def run_steps(plan)
      values = @i.transform_keys { |k| "input.#{k}" }
      values["input.#{plan["inputs"].last}"] = @qty if @qty
      values["system.command_id"] = @cmd.command_id
      plan.fetch("steps").each do |step|
        handler, _, outputs = Plan::ACTIONS.fetch(step["action"])
        args = step.fetch("bind").transform_values { |ref| values.fetch(ref) }.freeze
        returned = send(handler, args)
        next if outputs.empty?
        guard(returned.is_a?(Hash) && returned.keys.sort == outputs.sort, "OUTPUT")
        returned.each do |key,value|
          guard(value.is_a?(Numeric) && value.positive? && value.to_i == value, "OUTPUT_ID")
          values["#{step["id"]}.#{key}"] = value.to_i
        end
      end
      verify
      plan["result"].transform_values { |ref| values.fetch(ref) }
    end

    def lock_resources
      return lock_hold if @restriction
      return lock_shipment if @kind=="SHIP"
      return lock_rights if @rights
      if @receipt
        @a = ArrivalLine.lock.find(@i["arrival_line_id"])
        guard([@a.warehouse_id,@a.owner_id,@a.actual_product_id]==@scope.values_at(:warehouse_id,:owner_id,:product_id),"ARRIVAL_SCOPE")
        loc = @a.dock_location_id
        lot = @a.lot_id
      else
        stub = WarehouseTaskLine.find(@i["task_line_id"])
        @task = WarehouseTask.lock.find(stub.task_id)
        guard(@task.task_type==@kind && @task.owner_id==@scope[:owner_id] && @task.warehouse_id==@scope[:warehouse_id],"TASK_STATUS")
        guard(stub.commitment_id.present?,"PICK_BASIS") if @kind=="PICK"
        from = StockSlice.find(stub.from_slice_id)
        loc = stub.to_location_id
        lot = from.lot_id
      end
      dest = Location.find_by!(location_id: loc, warehouse_id: @scope[:warehouse_id])
      guard(dest.location_type == {"RECEIPT"=>"RECEIVING","PUTAWAY"=>"STORAGE","PICK"=>"STAGING"}.fetch(@kind), "DESTINATION")
      attrs = @scope.merge(location_id: loc, lot_id: lot, stock_status: "AVAILABLE")
      target = StockSlice.find_by(attrs) || StockSlice.create!(**attrs, slice_id: uid, on_hand_qty: 0, allocated_qty: 0)
      ids = [from&.slice_id, target.slice_id].compact.sort
      rows = ids.to_h { |id| [id, StockSlice.lock.find(id)] }
      @to = rows.fetch(target.slice_id)
      if @receipt
        @inspection = Inspection.lock.find_by!(inspection_id: @i["inspection_id"], arrival_line_id: @a.arrival_line_id)
        @legs = [[@to, @qty]]
      else
        @from = rows.fetch(from.slice_id)
        lock_pick_claims(stub) if @kind=="PICK"
        @line = WarehouseTaskLine.lock.find(stub.task_line_id)
        guard([@line.task_id,@line.from_slice_id,@line.to_location_id] == [@task.task_id,@from.slice_id,loc], "STALE_TASK")
        @legs = [[@from, -@qty], [@to, @qty]]
      end
      @before = rows.transform_values(&:on_hand_qty)
      @event_hash = digest([@code, @source, @i.except("request_key","source_id").sort,
        @legs.map { |s,q| [s.slice_id, q.to_s("F")] }])
      collision if WorkEvent.exists?(source_key: @source)
    end

    def collision
      e = WorkEvent.find_by!(source_key: @source)
      raise Error, (e.payload_hash == @event_hash ? "DUPLICATE_EVENT" : "EVENT_CONFLICT")
    end

    def custody = dock_balance(@a)

    def check_receipt(args)
      guard(args.values_at("arrival_line_id","inspection_id","qty")==[@a.arrival_line_id,@inspection.inspection_id,@qty],"BASIS")
      guard(@inspection.status == "ACTIVE", "INACTIVE")
      used = ReceiptLine.where(inspection_id: @inspection.inspection_id).sum(:confirmed_qty)
      Rules.check!("PASS_LIMIT", used:used, qty:@qty, passed:@inspection.pass_qty)
      @old_custody = custody
      Rules.check!("CUSTODY", balance:@old_custody, qty:@qty)
    end

    def check_task(args)
      guard(args.values_at("task_line_id","qty")==[@line.task_line_id,@qty],"BASIS")
      guard(@task.task_type == "PUTAWAY" && %w[READY IN_PROGRESS].include?(@task.status) &&
        %w[READY IN_PROGRESS].include?(@line.status), "TASK_STATUS")
      basis = ReceiptLine.find(@line.receipt_line_id)
      guard(basis.slice_id == @from.slice_id && @line.request_qty <= basis.confirmed_qty, "BASIS")
      guard(@from.stock_status == "AVAILABLE" && Location.find(@from.location_id).location_type == "RECEIVING", "SOURCE")
      # P06-A (ADR-DEV-009 R02): destination fixed and locked; no putaway into a slice under count control.
      require_clear(@to.id)
      @done = @line.completed_qty + @qty
      @limit = @line.request_qty - @line.cancelled_qty
      Rules.check!("TASK_LIMIT", done:@done, limit:@limit)
      held = StockHold.where(slice_id: @from.slice_id, released_at: nil).sum(:hold_qty)
      Rules.check!("FREE_QTY", on_hand:@from.on_hand_qty, allocated:@from.allocated_qty, held:held, qty:@qty)
    end

    def create_event(args)
      @event = WorkEvent.create!(event_id: uid, command_id: args.fetch("command_id"), source_key: @source,
        payload_hash: @event_hash, effective_date: @day, task_line_id: @line&.task_line_id, event_type: @kind)
      {"event_id"=>@event.event_id}
    end

    def create_receipt(_args)
      @doc ||= Receipt.create!(receipt_id: uid, warehouse_id: @a.warehouse_id, owner_id: @a.owner_id, status: "CONFIRMED")
      {"receipt_id"=>@doc.receipt_id}
    end

    def create_line(args)
      @rl = ReceiptLine.create!(receipt_line_id: uid, receipt_id: args.fetch("receipt_id"), line_no: @line_no || 1,
        arrival_line_id: @a.arrival_line_id, inspection_id: @inspection.inspection_id, slice_id: @to.slice_id,
        event_id: args.fetch("event_id"), confirmed_qty: args.fetch("qty"))
      {"receipt_line_id"=>@rl.receipt_line_id}
    end

    def accept_custody(args)
      CustodyMovement.create!(custody_move_id: uid, arrival_line_id: @a.arrival_line_id,
        from_location_id: @a.dock_location_id, move_type: "ACCEPT", qty: args.fetch("qty"), receipt_line_id: args.fetch("receipt_line_id"))
    end

    def apply_stock_change(event_id:,leg_no:,slice_id:,commitment_id:,on_hand_delta:,commitment_delta:,reason_code:nil)
      guard(event_id==@event.id && leg_no.positive?, "INVALID_LEG")
      if @rights
        guard(on_hand_delta.zero? && !commitment_delta.zero?, "RIGHTS_ONLY")
      elsif @kind=="CHECK_DISPOSE"
        guard((on_hand_delta.negative? && on_hand_delta==commitment_delta && commitment_id) ||
          (on_hand_delta.positive? && commitment_delta.zero? && !commitment_id),"DISPOSAL_LEG")
      elsif %w[PICK SHIP PICK_RETURN].include?(@kind)
        guard(!on_hand_delta.zero? && on_hand_delta==commitment_delta, "DUAL_DELTA")
      else
        guard(%w[RECEIPT PUTAWAY SHORTAGE_COUNT].include?(@kind) && !on_hand_delta.zero? &&
          commitment_delta.zero? && commitment_id.nil?, "MOVEMENT_ONLY")
      end
      unless commitment_delta.zero?
        claim=StockCommitment.find(commitment_id)
        guard(claim.slice_id==slice_id && (slice_id.nil? == (claim.commitment_stage=="UNALLOCATED")), "CLAIM_SLICE")
      end
      StockLedger.create!(event_id:,leg_no:,slice_id:,commitment_id:,on_hand_delta:,commitment_delta:,
        reason_code:,commitment_recorded_at: commitment_delta.zero? ? nil : Time.current)
    end

    def post(args)
      guard(args.fetch("qty")==@qty, "QTY")
      @legs.each_with_index do |(slice,delta), index|
        apply_stock_change(event_id: args.fetch("event_id"), leg_no: index+1, slice_id: slice.slice_id,
          on_hand_delta:delta, commitment_delta: @leg_claims ? delta : 0,
          commitment_id: @leg_claims && @leg_claims[index])
        changes = {on_hand_qty:slice.on_hand_qty+delta,updated_at:Time.current}
        changes[:allocated_qty]=slice.allocated_qty+delta if @leg_claims
        count = StockSlice.where(slice_id: slice.slice_id, on_hand_qty: @before.fetch(slice.slice_id))
          .update_all(changes)
        guard(count == 1, "STALE_BALANCE")
      end
    end

    def advance_task(args)
      guard(args.values_at("task_line_id","qty")==[@line.task_line_id,@qty],"TASK")
      @status = @done == @limit ? "DONE" : "IN_PROGRESS"
      @line.update!(completed_qty: @done, status: @status)
      pending = WarehouseTaskLine.where(task_id:@task.id).where.not(status:%w[DONE CANCELLED]).exists?
      @header_status = pending ? "IN_PROGRESS" : "DONE"
      @task.update!(status:@header_status)
    end

    def available
      # SQLite returns the view as REAL; read the 3-decimal value exactly (ADR-DEV-005).
      BigDecimal(VAvailability.find_by!(@scope).raw_available.to_s).round(3)
    end

    def lock_rights
      @order = OutboundLine.lock.find(@i.fetch("outbound_line_id"))
      @target = StockSlice.lock.find_by!(**@scope, slice_id:@i["slice_id"]) if @kind=="ALLOCATE"
      @claims = StockCommitment.where(outbound_line_id:@order.outbound_line_id)
      @claims.order(:commitment_id).pluck(:commitment_id).each { |id| StockCommitment.lock.find(id) }
      @pool = @claims.find_by(slice_id:nil)
      @assigned = @claims.find_by(slice_id:@target.slice_id) if @target
      @prior = available
      @prior_open = @claims.sum(:open_qty)
      @before_hand = @target&.on_hand_qty
      @event_hash = digest([@kind,@source,@i.except("request_key","source_id").sort])
      collision if WorkEvent.exists?(source_key:@source)
    end

    def check_reserve(args)
      guard(args.fetch("outbound_line_id")==@order.outbound_line_id,"ORDER")
      q=args.fetch("qty")
      Rules.check!("ORDER_LIMIT", issued:@order.issued_qty, cancelled:@order.cancelled_qty, open:@prior_open, qty:q, requested:@order.request_qty)
      Rules.check!("AVAILABLE", available:@prior, needed:q)
    end

    def check_allocate(args)
      require_clear(@target.id)
      guard(args.values_at("outbound_line_id","slice_id")==[@order.outbound_line_id,@target.slice_id],"ORDER")
      q=args.fetch("qty")
      guard(@pool && @pool.open_qty >= q && @ctrl.unalloc_reserved_qty >= q,"POOL")
      # Allocation converts existing reservations. Enforce physical capacity even in deficit.
      guard(@prior>=0 || blocked_ids.where(slice_id:StockSlice.where(**@scope).select(:slice_id)).exists?,"AVAILABLE")
      guard(@target.stock_status=="AVAILABLE" && Location.find(@target.location_id).location_type=="STORAGE","NOT_STORAGE")
      guard(!@assigned || @assigned.commitment_stage=="ALLOCATED","STAGE")
      held=StockHold.where(slice_id:@target.slice_id,released_at:nil).sum(:hold_qty)
      Rules.check!("FREE_QTY", on_hand:@target.on_hand_qty, allocated:@target.allocated_qty, held:held, qty:q)
    end

    def change_claim(row, slice, delta, event, seq)
      row ||= StockCommitment.create!(**@scope, commitment_id:uid, outbound_line_id:@order.outbound_line_id,
        slice_id:slice, commitment_stage:slice ? "ALLOCATED" : "UNALLOCATED", open_qty:0)
      row.update!(open_qty:row.open_qty+delta)
      if @rights
        apply_stock_change(event_id:event,leg_no:seq,slice_id:slice,commitment_id:row.id,on_hand_delta:0,commitment_delta:delta)
      else
        guard(StockLedger.exists?(event_id:event,leg_no:seq,slice_id:slice,commitment_id:row.id,
          on_hand_delta:delta,commitment_delta:delta),"MISSING_DUAL_LEG")
      end
      row
    end

    def reserve_stock(args)
      q=args.fetch("qty")
      @pool=change_claim(@pool,nil,q,args.fetch("event_id"),1)
      @ctrl.update!(unalloc_reserved_qty:@ctrl.unalloc_reserved_qty+q)
      {"commitment_id"=>@pool.commitment_id}
    end

    def allocate_stock(args)
      q=args.fetch("qty")
      event=args.fetch("event_id")
      change_claim(@pool,nil,-q,event,1)
      @assigned=change_claim(@assigned,@target.slice_id,q,event,2)
      @target.update!(allocated_qty:@target.allocated_qty+q)
      @ctrl.update!(unalloc_reserved_qty:@ctrl.unalloc_reserved_qty-q)
      {"commitment_id"=>@assigned.commitment_id}
    end

    def verify_rights
      eid=@event.event_id
      guard(!VStockLedger.exists?(event_id:eid),"UNEXPECTED_LEDGER")
      expected = @target ? [[1,@pool.commitment_id,-@qty],[2,@assigned.commitment_id,@qty]] : [[1,@pool.commitment_id,@qty]]
      guard(VStockCommitmentTxn.where(event_id:eid).order(:leg_no).pluck(:leg_no,:commitment_id,:qty_delta)==expected,"TXN")
      [@pool,@assigned].compact.each do |row|
        guard(row.reload.open_qty==VStockCommitmentTxn.where(commitment_id:row.commitment_id).sum(:qty_delta),"HISTORY")
      end
      guard(@ctrl.reload.unalloc_reserved_qty==StockCommitment.where(**@scope,slice_id:nil).sum(:open_qty),"CTRL")
      if @target
        guard(@target.reload.on_hand_qty==@before_hand &&
          @target.allocated_qty==StockCommitment.where(slice_id:@target.slice_id).sum(:open_qty),"ALLOCATED")
      end
      increase=@target ? 0 : @qty
      guard(available==@prior-increase && @claims.sum(:open_qty)==@prior_open+increase,"RIGHTS")
    end

    def verify
      return verify_hold if @restriction
      return verify_shipment if @kind=="SHIP"
      return verify_rights if @rights
      actual = StockLedger.where(event_id: @event.event_id).order(:leg_no).pluck(:slice_id,:on_hand_delta)
      guard(actual == @legs.map { |s,d| [s.slice_id,d] }, "LEGS")
      @legs.each do |s,d|
        guard(s.reload.on_hand_qty == @before.fetch(s.slice_id)+d &&
          StockLedger.where(slice_id: s.slice_id).sum(:on_hand_delta) == s.on_hand_qty, "BALANCE")
      end
      if @receipt
        guard(custody == @old_custody - @qty && @rl.reload.confirmed_qty == @qty, "ACCEPT")
      else
        guard(actual.sum(&:last).zero? && @line.reload.completed_qty == @done &&
          @line.status == @status && @task.reload.status == @header_status, "TRANSFER")
        verify_pick if @kind=="PICK"
      end
    end
  end
end
require_relative "execution_policy"
require_relative "count_evidence"
require_relative "documents"
require_relative "task_actions"
require_relative "shipping"
require_relative "restrictions"
require_relative "receipt_document"
require_relative "outbound_changes"
require_relative "shortage_history"
