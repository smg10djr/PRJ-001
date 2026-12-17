module BusinessEngine
  # One command and receipt header. Each ordered line uses the approved
  # RECEIPT_CONFIRM plan, with its own event, custody movement and ledger leg.
  class ReceiptDocument < Executor
    class LineError < Error
      attr_reader :line_no
      def initialize(reason,number)
        @line_no=number
        super(reason)
      end
    end

    def self.process(items,authorize,business_day)
      authorize=ExecutionPolicy.wrap(authorize)
      raise Error,"OUTER_TRANSACTION" if ActiveRecord::Base.connection.transaction_open?
      items.each_with_index.map do |item,index|
        key=item.is_a?(Hash) ? item.stringify_keys["request_key"] : nil
        ref={"position"=>index+1,"request_key"=>key}
        begin
          result=Executor.call("RECEIPT_CONFIRM",item,authorize:authorize,business_day:business_day)
          ref.merge("status"=>"OK","result"=>result)
        rescue Error => e
          ref.merge("status"=>"FAILED","error"=>e.message,"line_no"=>e.is_a?(LineError) ? e.line_no : nil)
        rescue ActiveRecord::RecordNotFound
          ref.merge("status"=>"FAILED","error"=>"NOT_FOUND")
        rescue ActiveRecord::StatementInvalid,ActiveRecord::RecordInvalid
          ref.merge("status"=>"FAILED","error"=>"DB_ERROR")
        end
      end
    end

    def execution_scopes = @scopes.uniq

    def run(code,input,authorize,business_day=nil)
      @policy=ExecutionPolicy.wrap(authorize)
      @code=code
      @kind="RECEIPT"
      @receipt=true
      @business_day=business_day
      plan=Plan.load(code)
      h=fields(input,%w[effective_date lines request_key source_id])
      @day=parse_day(h["effective_date"])
      %w[request_key source_id].each do |name|
        guard(h[name].is_a?(String) && /\A[A-Za-z0-9_-]{1,100}\z/.match?(h[name]),"KEY")
      end
      @base_source="WMS:"+h["source_id"]
      @key={source_system:"WMS",request_key:h["request_key"]}
      guard(h["lines"].is_a?(Array) && h["lines"].size.between?(1,100),"LINES")
      @rows=h["lines"].each_with_index.map do |row,index|
        at_line(index+1) do
          r=fields(row,%w[arrival_line_id confirmed_qty inspection_id])
          %w[arrival_line_id inspection_id].each do |id|
            guard(r[id].is_a?(Integer) && r[id].between?(1,2**63-1),"ID")
          end
          qty=r["confirmed_qty"]
          guard((qty.is_a?(Integer) || qty.is_a?(String)) && /\A\d{1,12}(\.\d{1,3})?\z/.match?(qty.to_s),"PRECISION")
          guard(BigDecimal(qty.to_s).positive?,"QTY")
          r.merge("confirmed_qty"=>BigDecimal(qty.to_s).to_s("F"))
        end
      end
      @hash=digest([code,plan.fetch("version"),@base_source,h["effective_date"],@rows])
      @db=ActiveRecord::Base.connection
      guard(!@db.transaction_open?,"OUTER_TRANSACTION")
      guard(@db.adapter_name=="SQLite","UNSUPPORTED_LAB_DATABASE")
      ActiveRecord::Base.uncached do
        @scopes=@rows.each_with_index.map do |row,index|
          at_line(index+1) do
            @i=row
            scope.freeze
          end
        end
        @scopes.uniq.each{|s| guard(@policy.call(code,s)==true,"DENIED")}
        guard(@scopes.map{|s| s.values_at(:warehouse_id,:owner_id)}.uniq.one?,"DOCUMENT_SCOPE")
        execute(plan)
      end
    end

    private

    def fields(value,names)
      guard(value.is_a?(Hash) && value.size==names.size,"FIELDS")
      h=value.stringify_keys
      guard(h.size==names.size && names.all?{|k| h.key?(k)},"FIELDS")
      h.slice(*names)
    end

    def at_line(number)
      yield
    rescue Error => e
      raise LineError.new(e.message,number)
    rescue ActiveRecord::RecordNotFound
      raise LineError.new("NOT_FOUND",number)
    rescue ActiveRecord::StatementInvalid,ActiveRecord::RecordInvalid
      # Escape the transaction immediately. Never continue on a failed write.
      raise LineError.new("DB_ERROR",number)
    end

    def apply_plan(plan)
      @scopes.uniq.sort_by{|s| s.fetch(:product_id)}.each do |s|
        guard(StockAvailCtrl.lock.find_by(s),"CTRL_MISSING")
      end
      # Detect changed later lines even when the first line is identical.
      if (prior=WorkEvent.find_by(source_key:@base_source))
        original=CommandReceipt.find(prior.command_id)
        raise Error, (original.payload_hash==@hash ? "DUPLICATE_EVENT" : "EVENT_CONFLICT")
      end
      check_totals
      results=@rows.each_with_index.map do |row,index|
        @line_no=index+1
        at_line(@line_no) do
          @i=row
          @scope=@scopes[index]
          @qty=BigDecimal(row.fetch("confirmed_qty"))
          # The first source also prevents resubmission via the flat API.
          @source=index.zero? ? @base_source : "#{@base_source}:#{@line_no}"
          lock_resources
          guard(scope==@scope,"STALE_SCOPE")
          run_steps(plan).slice("receipt_line_id","event_id").merge("line_no"=>@line_no)
        end
      end
      {"receipt_id"=>@doc.id,"lines"=>results}
    end

    def check_totals
      arrivals=ArrivalLine.where(arrival_line_id:@rows.map{|r| r["arrival_line_id"]}.uniq)
        .order(:arrival_line_id).lock.index_by(&:id)
      inspections=Inspection.where(inspection_id:@rows.map{|r| r["inspection_id"]}.uniq)
        .order(:inspection_id).lock.index_by(&:id)
      used=ReceiptLine.where(inspection_id:inspections.keys).group(:inspection_id).sum(:confirmed_qty)
      balances={}
      basis=nil
      @rows.each_with_index do |row,index|
        at_line(index+1) do
          a=arrivals[row["arrival_line_id"]]
          i=inspections[row["inspection_id"]]
          guard(a && i && i.arrival_line_id==a.id,"BASIS")
          guard(i.status=="ACTIVE","INACTIVE")
          guard(a.has_attribute?(:inbound_line_id),"DOCUMENT_SCHEMA")
          if a.inbound_line_id
            line=InboundLine.find(a.inbound_line_id)
            order=InboundOrder.find(line.inbound_id)
            guard(order.warehouse_id==a.warehouse_id && order.owner_id==a.owner_id &&
              line.product_id==a.actual_product_id,"BASIS")
            source=[:plan,order.id]
          else
            source=[:unplanned,a.arrival_id]
          end
          basis ||= source
          guard(basis==source,"MIXED_PLAN")
          qty=BigDecimal(row["confirmed_qty"])
          used[i.id]=used.fetch(i.id,0)+qty
          guard(used[i.id]<=i.pass_qty,"PASS_LIMIT")
          balances[a.id] ||= dock_balance(a)
          balances[a.id]-=qty
          guard(balances[a.id]>=0,"CUSTODY")
        end
      end
    end
  end
end
