require "active_record"
require "yaml"
require "digest"
require "json"
require "bigdecimal"
require "date"

module BusinessEngine
  class Error < StandardError; end
  # Fixed table allowlist. No model or method names come from client input.
  %w[command_receipt:command_id work_event:event_id stock_slice:slice_id
     stock_ledger:event_id,leg_no stock_avail_ctrl:warehouse_id,owner_id,product_id
     stock_hold:hold_id receipt:receipt_id receipt_line:receipt_line_id
     custody_movement:custody_move_id warehouse_task:task_id warehouse_task_line:task_line_id
     location:location_id arrival_line:arrival_line_id inspection:inspection_id
     be_period:business_day].each do |entry|
    table, key = entry.split(":")
    model = const_set(table.camelize, Class.new(ActiveRecord::Base))
    model.table_name = table
    model.primary_key = key.include?(",") ? key.split(",") : key
  end

  class Executor
    CONTRACT = {
      "RECEIPT_CONFIRM" => [%w[arrival_line_id inspection_id confirmed_qty],
        %w[CHECK_RECEIPT CREATE_EVENT ACCEPT_CUSTODY POST_STOCK],
        "6712a42ef5044996f7cc81fea4c571c12a9e636709d2c3df6126dfece2c9d91b"],
      "PUTAWAY_EXECUTE" => [%w[task_line_id move_qty],
        %w[CHECK_TASK CREATE_EVENT TRANSFER_STOCK ADVANCE_TASK],
        "8e0cac12bd333be82298917fdd86965716bff196b71326c0419fdbf8345e65fe"]
    }.freeze
    ACTIONS = { "CHECK_RECEIPT"=>:check_receipt, "CHECK_TASK"=>:check_task,
      "CREATE_EVENT"=>:create_event, "ACCEPT_CUSTODY"=>:accept_custody,
      "POST_STOCK"=>:post, "TRANSFER_STOCK"=>:post, "ADVANCE_TASK"=>:advance_task }.freeze

    def self.call(code, input, authorize:)
      new.run(code, input, authorize)
    end

    def run(code, input, authorize)
      @code = code
      fields, required, signature = CONTRACT.fetch(code) { raise Error, "UNKNOWN_CODE" }
      raw = File.binread(File.expand_path("../config/scenarios/#{code.downcase}.yml", __dir__)).gsub("\r\n","\n")
      guard(Digest::SHA256.hexdigest(raw) == signature, "UNAPPROVED")
      plan = YAML.safe_load(raw, permitted_classes: [], aliases: false)
      names = %w[request_key source_id effective_date] + fields
      guard(plan == {"code"=>code,"version"=>1,"inputs"=>names,"steps"=>required}, "PLAN")
      @i = input.stringify_keys
      guard(input.size == names.size && @i.keys.sort == names.sort, "FIELDS")
      %w[request_key source_id].each { |k| guard(/\A[A-Za-z0-9_-]{1,100}\z/.match?(@i[k].to_s) && @i[k].is_a?(String), "KEY") }
      fields[0...-1].each { |k| guard(@i[k].is_a?(Integer) && @i[k].between?(1,10**19-1), "ID") }
      val = @i[fields.last]
      guard((val.is_a?(String) || val.is_a?(Integer)) && /\A\d{1,15}(\.\d{1,3})?\z/.match?(val.to_s), "PRECISION")
      @qty = BigDecimal(val.to_s)
      guard(@qty.positive?, "QTY")
      @i[fields.last] = @qty.to_s("F")
      day = @i["effective_date"]
      guard(day.is_a?(String) && /\A\d{4}-\d\d-\d\d\z/.match?(day), "DATE")
      @day = Date.iso8601(day)
      @source = "WMS:" + @i["source_id"]
      @key = {source_system: "WMS", request_key: @i["request_key"]}
      @hash = digest([code, 1, @i.except("request_key").sort])
      @receipt = code == "RECEIPT_CONFIRM"
      @db = ActiveRecord::Base.connection
      guard(!@db.transaction_open?, "OUTER_TRANSACTION")
      @oracle = @db.adapter_name.downcase.include?("oracle")
      ActiveRecord::Base.uncached do
        @scope = scope
        guard(authorize.call(code, @scope.dup.freeze) == true, "DENIED")
        execute(plan)
      end
    rescue Date::Error
      raise Error, "DATE"
    end

    private

    def guard(ok, reason)
      raise Error, reason unless ok
    end

    def digest(value) = Digest::SHA256.hexdigest(JSON.generate(value))
    def uid
      return @db.select_value("SELECT be_seq.NEXTVAL FROM dual").to_i if @oracle
      @db.execute("INSERT INTO lab_seq DEFAULT VALUES")
      @db.select_value("SELECT last_insert_rowid()").to_i
    end

    def scope
      if @receipt
        a = ArrivalLine.find(@i["arrival_line_id"])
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

    def execute(plan)
      ActiveRecord::Base.transaction do
        existing = CommandReceipt.find_by(@key)
        next replay(existing) if existing
        @cmd = CommandReceipt.create!(**@key, command_id: uid, payload_hash: @hash)
        guard(BePeriod.lock.find_by!(business_day: @day).status == "OPEN", "CLOSED")
        StockAvailCtrl.lock.find_by!(@scope)
        lock_resources
        guard(scope == @scope, "STALE_SCOPE")
        plan.fetch("steps").each { |step| send(ACTIONS.fetch(step)) }
        verify
        result = {"scenario"=>@code, "version"=>1, "event_id"=>@event.event_id}
        result["receipt_id"] = @doc.receipt_id if @receipt
        guard(CommandReceipt.where(command_id: @cmd.command_id, result_data: nil)
          .update_all(result_data: JSON.generate(result)) == 1, "RESULT")
        result
      end
    rescue ActiveRecord::RecordNotUnique
      # Only after the failed transaction has fully rolled back.
      existing = CommandReceipt.find_by(@key)
      return replay(existing) if existing
      collision if @event_hash && WorkEvent.exists?(source_key: @source)
      raise
    end

    def lock_resources
      if @receipt
        @a = ArrivalLine.lock.find(@i["arrival_line_id"])
        loc = @a.dock_location_id
        lot = @a.lot_id
      else
        stub = WarehouseTaskLine.find(@i["task_line_id"])
        @task = WarehouseTask.lock.find(stub.task_id)
        from = StockSlice.find(stub.from_slice_id)
        loc = stub.to_location_id
        lot = from.lot_id
      end
      dest = Location.find_by!(location_id: loc, warehouse_id: @scope[:warehouse_id])
      guard(dest.location_type == (@receipt ? "RECEIVING" : "STORAGE"), "DESTINATION")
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

    def custody
      moves = CustodyMovement.where(arrival_line_id: @a.arrival_line_id)
      moves.where(to_location_id: @a.dock_location_id).sum(:qty) -
        moves.where(from_location_id: @a.dock_location_id).sum(:qty)
    end

    def check_receipt
      guard(@inspection.status == "ACTIVE", "INACTIVE")
      used = ReceiptLine.where(inspection_id: @inspection.inspection_id).sum(:confirmed_qty)
      guard(used + @qty <= @inspection.pass_qty, "PASS_LIMIT")
      @old_custody = custody
      guard(@old_custody >= @qty, "CUSTODY")
    end

    def check_task
      guard(@task.task_type == "PUTAWAY" && @task.status == @line.status &&
        %w[READY IN_PROGRESS].include?(@line.status), "TASK_STATUS")
      basis = ReceiptLine.find(@line.receipt_line_id)
      guard(basis.slice_id == @from.slice_id && @line.request_qty <= basis.confirmed_qty, "BASIS")
      guard(@from.stock_status == "AVAILABLE" && Location.find(@from.location_id).location_type == "RECEIVING", "SOURCE")
      @done = @line.completed_qty + @qty
      @limit = @line.request_qty - @line.cancelled_qty
      guard(@done <= @limit, "TASK_LIMIT")
      held = StockHold.where(slice_id: @from.slice_id, released_at: nil).sum(:hold_qty)
      guard(@from.on_hand_qty - @from.allocated_qty - held >= @qty, "FREE_QTY")
    end

    def create_event
      @event = WorkEvent.create!(event_id: uid, command_id: @cmd.command_id, source_key: @source,
        payload_hash: @event_hash, effective_date: @day, task_line_id: @line&.task_line_id,
        event_type: @receipt ? "RECEIPT" : "PUTAWAY")
    end

    def accept_custody
      @doc = Receipt.create!(receipt_id: uid, warehouse_id: @a.warehouse_id, owner_id: @a.owner_id, status: "CONFIRMED")
      @rl = ReceiptLine.create!(receipt_line_id: uid, receipt_id: @doc.receipt_id, line_no: 1,
        arrival_line_id: @a.arrival_line_id, inspection_id: @inspection.inspection_id, slice_id: @to.slice_id,
        event_id: @event.event_id, confirmed_qty: @qty)
      CustodyMovement.create!(custody_move_id: uid, arrival_line_id: @a.arrival_line_id,
        from_location_id: @a.dock_location_id, move_type: "ACCEPT", qty: @qty, receipt_line_id: @rl.receipt_line_id)
    end

    def post
      @legs.each_with_index do |(slice,delta), index|
        StockLedger.create!(event_id: @event.event_id, leg_no: index+1, slice_id: slice.slice_id, qty_delta: delta)
        count = StockSlice.where(slice_id: slice.slice_id, on_hand_qty: @before.fetch(slice.slice_id))
          .update_all(on_hand_qty: slice.on_hand_qty + delta, updated_at: Time.current)
        guard(count == 1, "STALE_BALANCE")
      end
    end

    def advance_task
      @status = @done == @limit ? "DONE" : "IN_PROGRESS"
      @line.update!(completed_qty: @done, status: @status)
      @task.update!(status: @status)
    end

    def verify
      actual = StockLedger.where(event_id: @event.event_id).order(:leg_no).pluck(:slice_id,:qty_delta)
      guard(actual == @legs.map { |s,d| [s.slice_id,d] }, "LEGS")
      @legs.each do |s,d|
        guard(s.reload.on_hand_qty == @before.fetch(s.slice_id)+d &&
          StockLedger.where(slice_id: s.slice_id).sum(:qty_delta) == s.on_hand_qty, "BALANCE")
      end
      if @receipt
        guard(custody == @old_custody - @qty && @rl.reload.confirmed_qty == @qty, "ACCEPT")
      else
        guard(actual.sum(&:last).zero? && @line.reload.completed_qty == @done &&
          @line.status == @status && @task.reload.status == @status, "TRANSFER")
      end
    end
  end
end
