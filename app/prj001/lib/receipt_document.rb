module BusinessEngine
  # 명령 하나와 입고(receipt) 헤더 하나를 만든다. 각 줄은 승인된 RECEIPT_CONFIRM 계획서를 따르며,
  # 줄마다 자기 사건, 보관 이동, 원장 한 줄을 갖는다.
  class ReceiptDocument < Executor
    # 오류가 난 줄 번호(line_no)를 함께 전달하는 오류.
    class LineError < Error
      attr_reader :line_no
      def initialize(reason,number)
        @line_no=number
        super(reason)
      end
    end

    # 문서 여러 건을 하나씩 처리하고 건별 결과(성공/실패, 오류 코드, 줄 번호)를 모두 돌려준다. 바깥 트랜잭션이 있으면 거부한다(E2).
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

    # 정책 훅에 넘길 실행 범위(창고·화주) 목록.
    def execution_scopes = @scopes.uniq

    # 입고 확정 한 건을 실행한다: 입력 형식 검사(키, 줄 수 1~100, 번호, 수량 정밀도) → 범위·권한 확인 → 같은 문서 범위 확인 → 계획서 실행.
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
      guard(LAB_ADAPTERS.include?(@db.adapter_name), "UNSUPPORTED_LAB_DATABASE")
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

    # 입력이 정확히 허용된 키만 가진 해시인지 확인하고 그 키만 돌려준다(FIELDS).
    def fields(value,names)
      guard(value.is_a?(Hash) && value.size==names.size,"FIELDS")
      h=value.stringify_keys
      guard(h.size==names.size && names.all?{|k| h.key?(k)},"FIELDS")
      h.slice(*names)
    end

    # 블록에서 난 오류에 줄 번호를 붙여 LineError 로 다시 던진다.
    def at_line(number)
      yield
    rescue Error => e
      raise LineError.new(e.message,number)
    rescue ActiveRecord::RecordNotFound
      raise LineError.new("NOT_FOUND",number)
    rescue ActiveRecord::StatementInvalid,ActiveRecord::RecordInvalid
      # 쓰기 실패는 즉시 트랜잭션을 빠져나가며, 실패한 쓰기 뒤로 계속 진행하지 않는다.
      raise LineError.new("DB_ERROR",number)
    end

    # 입고 줄을 순서대로 처리한다. 상품 가용 제어를 번호 순으로 잠그고, 같은 원천이 이미 있으면 내용이 같은지(DUPLICATE_EVENT)/다른지(EVENT_CONFLICT)로 거절한다.
    def apply_plan(plan)
      @scopes.uniq.sort_by{|s| s.fetch(:product_id)}.each do |s|
        guard(StockAvailCtrl.lock.find_by(s),"CTRL_MISSING")
      end
      # 첫 줄이 같아도 뒤쪽 줄이 바뀐 요청을 알아내기 위해 문서 전체 해시를 비교한다.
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
          # 첫 줄의 원천 키는 문서 원천 키와 같아, 평면(단건) API 로 같은 입고를 다시 보내는 것도 막는다.
          @source=index.zero? ? @base_source : "#{@base_source}:#{@line_no}"
          lock_resources
          guard(scope==@scope,"STALE_SCOPE")
          run_steps(plan).slice("receipt_line_id","event_id").merge("line_no"=>@line_no)
        end
      end
      {"receipt_id"=>@doc.id,"lines"=>results}
    end

    # 문서 전체 사전 검사: 도착·검수 근거 일치(BASIS), 검수 활성(INACTIVE), 계획 출처 혼합 금지(MIXED_PLAN), 검수 합격 한도(PASS_LIMIT), 도착 보관 잔량(CUSTODY).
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
