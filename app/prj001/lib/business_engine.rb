require_relative "rules"
require_relative "plan"
require "active_record"
require "yaml"
require "digest"
require "json"
require "bigdecimal"
require "date"

module BusinessEngine
  # 엔진이 업무 규칙 위반을 알릴 때 쓰는 예외. 메시지는 거절 사유 코드(예: DENIED, QTY)다.
  class Error < StandardError; end
  # 엔진을 실행할 수 있는 데이터베이스 어댑터(ADR-DEV-002, ADR-DEV-018). SQLite 는 기능 확인용, PostgreSQL 은 P07 이식 대상이다.
  LAB_ADAPTERS = %w[SQLite PostgreSQL].freeze
  # SQLite 최소 버전. count_evidence.rb 의 IS NOT DISTINCT FROM(P07 M1)은 SQLite 3.39 부터 쓸 수 있다(P07-A 검토 L4).
  SQLITE_MIN_VERSION = "3.39.0"

  # 엔진을 실행할 수 있는 연결인지 확인한다. 허용 어댑터이고, SQLite 이면 최소 버전 이상이어야 한다.
  def self.lab_database?(db)
    return false unless LAB_ADAPTERS.include?(db.adapter_name)
    db.adapter_name != "SQLite" || db.database_version >= SQLITE_MIN_VERSION
  end

  # 공용 번호 공간(lab_seq)에서 새 번호 하나를 발급한다(ADR-DEV-018 Q4). SQLite 는 기존 표 방식 그대로이고,
  # PostgreSQL 은 시퀀스(db_pg/00_sequences.sql)를 쓴다. 롤백된 요청의 번호는 어느 쪽에서도 다시 쓰지 않는다.
  def self.next_id(db)
    return db.select_value("SELECT nextval('lab_seq')").to_i if db.adapter_name == "PostgreSQL"
    db.execute("INSERT INTO lab_seq DEFAULT VALUES")
    db.select_value("SELECT last_insert_rowid()").to_i
  end
  # 고정된 표 허용 목록("표:기본키"). 모델 이름이나 메서드 이름을 클라이언트 입력에서 받지 않는다.
  # 항목마다 ActiveRecord 모델을 하나씩 만들어 BusinessEngine 상수로 등록한다.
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

  # 입고 도착 라인. 창고와 도크 위치는 도착 문서에서 가져온다.
  class ArrivalLine
    belongs_to :arrival, class_name: "BusinessEngine::Arrival", foreign_key: :arrival_id
    delegate :warehouse_id, :dock_location_id, to: :arrival
  end

  # 업무 시나리오 실행기. 입력 검증, 멱등성(command_receipt), 자원 잠금, 계획 단계 실행, 사후 검증을 한 트랜잭션에서 수행한다.
  class Executor
    attr_writer :approval, :evidence

    # 승인자를 확인한다. 서버가 넘긴 승인 콜백이 양의 정수 행위자 번호를 돌려줘야 하며, 아니면 MANAGER_REQUIRED 로 거절한다.
    def approved_actor(facts={})
      actor=@approval&.call(@code,@scope.dup.freeze,@i.deep_dup.merge(facts).merge("command_id"=>@cmd&.command_id).freeze)
      guard(actor.is_a?(Integer) && actor.positive?,"MANAGER_REQUIRED")
      actor
    end

    # ADR-DEV-011: 실사 증빙은 서버 쪽 출처가 영속 행으로 답하고, 같은 행이 COUNT_EVIDENCE 에 같은 내용으로 있을 때만 받아들인다
    # (이 트랜잭션 안에서 읽는다). `persistent` 표시나 출처의 답만으로는 믿지 않는다. 출처가 없거나, 답이 없거나,
    # 조회 오류이거나, 위조된 답이면 모두 거절한다. 데이터베이스 오류(예: SQLite BUSY)는 거절로 바꾸지 않고 그대로 올려
    # 호출자가 같은 키로 다시 시도할 수 있게 한다.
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

    # 진입점. 시나리오 코드에 맞는 실행기(영수증 문서, 문서 묶음, 출고 변경, 실사 해소, 일반)를 골라 실행한다.
    def self.call(code, input, authorize:, business_day: nil, partial_policy: nil, approval: nil, evidence: nil)
      authorize = ExecutionPolicy.wrap(authorize)
      if code=="RECEIPT_CONFIRM" && input.is_a?(Hash) && (input.key?(:lines) || input.key?("lines"))
        return ReceiptDocument.new.run(code,input,authorize,business_day)
      end
      return Documents.new.run(code,input,authorize,business_day) if Documents::MANIFEST.key?(code)
      engine=OutboundChanges::CODES.include?(code) ? OutboundChanges : Executor
      engine=CountResolution if code=="SHORTAGE_COUNT"
      engine=BusinessDays if BusinessDays::INPUTS.key?(code)
      instance=engine.new
      instance.approval=approval
      instance.evidence=evidence
      instance.run(code, input, authorize, business_day, partial_policy)
    end

    # 입고 일괄은 모든 문서의 결과를 보고한다. 그 밖의 시나리오는 처음 실패에서 바로 멈춘다(fail-fast). 한 번에 1~100건.
    def self.batch(code, items, authorize:, business_day: nil, partial_policy: nil)
      raise Error, "BATCH_SIZE" unless items.is_a?(Array) && (1..100).cover?(items.size)
      return ReceiptDocument.process(items,authorize,business_day) if code=="RECEIPT_CONFIRM"
      items.map { |input| call(code, input, authorize:authorize, business_day:business_day, partial_policy:partial_policy) }
    end

    # 요청 하나를 검증하고 실행한다. 입력 필드·키·ID·수량 형식을 먼저 검사하고, 범위를 읽어 권한을 확인한 뒤 execute 로 넘긴다.
    # 열린 트랜잭션 안이거나 허용된 어댑터(LAB_ADAPTERS)가 아니면 거절한다.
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
      guard(BusinessEngine.lab_database?(@db), "UNSUPPORTED_LAB_DATABASE")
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

    # YYYY-MM-DD 문자열을 날짜로 바꾼다. 형식이나 달력이 틀리면 DATE 로 거절한다.
    def parse_day(value)
      guard(value.is_a?(String) && /\A\d{4}-\d\d-\d\d\z/.match?(value), "DATE")
      Date.iso8601(value)
    rescue Date::Error
      raise Error, "DATE"
    end

    # 영업일은 서버만 정한다. 하루짜리 SQLite 시험 자료에서는 생략할 수 있으며, 그때도 OPEN 기간의 집합으로 오늘 날짜를 짐작하지 않는다.
    # 대상 날짜가 오늘이거나(계획이면 미래도 가능) 기간이 OPEN 이어야 하고, 기간 행을 잠근다.
    def ensure_open_period!(target=nil, planning: false)
      today = if @business_day.nil?
        days = BePeriod.limit(2).pluck(:business_day)
        guard(days.first, "PERIOD_MISSING")
        guard(days.one?, "PERIOD_AMBIGUOUS")
        days.first
      else
        guard(@business_day.to_s != "", "PERIOD_MISSING") # 서버에 열린 업무일이 없다
        parse_day(@business_day.to_s)
      end
      day = target || today
      guard(day == today || (planning && day > today), "PERIOD_MISMATCH")
      period = BePeriod.lock(period_lock_clause).find_by(business_day: day)
      guard(period, "PERIOD_MISSING")
      guard(period.status == "OPEN", "CLOSED")
      day
    end

    # ADR-DEV-018 Q6: 업무일 행 잠금의 기준선은 FOR UPDATE 다. PRJ001_PERIOD_LOCK=share 는 P07-C 병행 시험(FOR SHARE)에서만
    # 켜는 스위치이며 채택 여부는 P08 측정 뒤 정한다. 다른 값은 조용히 기준선으로 돌리지 않고 거절한다.
    def period_lock_clause
      case ENV["PRJ001_PERIOD_LOCK"].to_s
      when "", "update" then true
      when "share" then "FOR SHARE"
      else raise Error, "PERIOD_LOCK_MODE"
      end
    end

    # 조건이 거짓이면 사유 코드로 Error 를 일으킨다.
    def guard(ok, reason)
      raise Error, reason unless ok
    end

    # 값의 SHA256 해시. 요청과 이벤트의 동일성 비교에 쓴다.
    def digest(value) = Digest::SHA256.hexdigest(JSON.generate(value))
    # lab_seq 시퀀스로 새 번호를 하나 발급한다.
    def uid = BusinessEngine.next_id(@db)

    # 요청이 다루는 범위(창고·소유자·품목)를 대상 행에서 읽어 돌려준다. 클라이언트가 보낸 값을 쓰지 않는다.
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

    # 같은 요청 키의 저장된 결과를 다시 돌려준다. 내용이 다르면 REQUEST_CONFLICT, 결과가 아직 없으면 INCOMPLETE.
    def replay(row)
      guard(row.payload_hash == @hash, "REQUEST_CONFLICT")
      guard(row.result_data.present?, "INCOMPLETE")
      JSON.parse(row.result_data)
    end

    # 권한 정책에 넘길 범위 목록. 기본은 요청 범위 하나다.
    def execution_scopes = [@scope]

    # D9: 요청 키 충돌 뒤에는 실패한 트랜잭션이 끝났으므로 새 트랜잭션에서 전체 정책 순서로 재생한다.
    # 기존 행이 없으면 재생이 아니므로 nil 을 돌려주고 호출자가 다시 예외를 올린다.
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

    # 한 트랜잭션에서 실행한다. 같은 요청 키가 이미 있으면 결과를 재생하고, 없으면 영수증을 만들고 영업일을 확인한 뒤 계획을 적용하고 결과를 저장한다.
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
      # 실패한 트랜잭션이 완전히 롤백된 뒤에만 재생을 시도한다.
      replayed = replay_after_conflict(CommandReceipt, :command, scopes)
      return replayed if replayed
      collision if @event_hash && WorkEvent.exists?(source_key: @source)
      raise
    end

    # 범위 행을 잠그고 자원을 잠근 뒤 계획 단계를 실행한다. 예약(RESERVE)은 주문 한도를 먼저 확인하고, 부분 허용이면 공급 가능량으로 줄인다.
    def apply_plan(plan)
      @ctrl = StockAvailCtrl.lock.find_by!(@scope)
      lock_resources
      guard(scope == @scope, "STALE_SCOPE")
      if @kind=="RESERVE"
        requested=@qty
        # 공급량으로 줄이기 전에 요청 전체를 주문 한도와 대조한다.
        Rules.check!("ORDER_LIMIT",issued:@order.issued_qty,cancelled:@order.cancelled_qty,
          open:@prior_open,qty:requested,requested:@order.request_qty)
        @qty=[requested,@prior].min if @partial && @prior.positive?
        result=run_steps(plan)
        return result.merge(track_reservation(requested)).merge("reserved_qty"=>@qty.to_s("F"),"short_qty"=>(requested-@qty).to_s("F"))
      end
      run_steps(plan)
    end

    # 계획의 단계를 차례로 실행한다. 각 단계의 입력은 bind 로 값 표에서 찾고, 출력은 선언된 키와 양의 정수 ID 여야 한다. 끝에 verify 로 사후 검증한다.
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

    # 시나리오 종류별로 필요한 행을 정해진 순서로 잠그고 이동 다리(@legs)와 이벤트 해시를 준비한다. 슬라이스는 번호순으로 잠가 교착을 피한다.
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
      target = StockSlice.find_by(attrs) || StockSlice.create!(**(StockSlice.column_names.include?("first_business_day") ? { first_business_day: @day } : {}), **attrs, slice_id: uid, on_hand_qty: 0, allocated_qty: 0)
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

    # 같은 source_key 의 이벤트가 이미 있을 때 내용이 같으면 DUPLICATE_EVENT, 다르면 EVENT_CONFLICT 로 거절한다.
    def collision
      e = WorkEvent.find_by!(source_key: @source)
      raise Error, (e.payload_hash == @event_hash ? "DUPLICATE_EVENT" : "EVENT_CONFLICT")
    end

    # 도크 인수 전 보관 잔량.
    def custody = dock_balance(@a)

    # 입고 확정 사전 검사: 근거 일치, 검수 유효, 합격 한도(PASS_LIMIT), 도크 보관 잔량(CUSTODY).
    def check_receipt(args)
      guard(args.values_at("arrival_line_id","inspection_id","qty")==[@a.arrival_line_id,@inspection.inspection_id,@qty],"BASIS")
      guard(@inspection.status == "ACTIVE", "INACTIVE")
      used = ReceiptLine.where(inspection_id: @inspection.inspection_id).sum(:confirmed_qty)
      Rules.check!("PASS_LIMIT", used:used, qty:@qty, passed:@inspection.pass_qty)
      @old_custody = custody
      Rules.check!("CUSTODY", balance:@old_custody, qty:@qty)
    end

    # 적치 작업 사전 검사: 작업·라인 상태, 근거 입고, 출발 구획 조건, 수량 한도(TASK_LIMIT), 가용 수량(FREE_QTY).
    def check_task(args)
      guard(args.values_at("task_line_id","qty")==[@line.task_line_id,@qty],"BASIS")
      guard(@task.task_type == "PUTAWAY" && %w[READY IN_PROGRESS].include?(@task.status) &&
        %w[READY IN_PROGRESS].include?(@line.status), "TASK_STATUS")
      basis = ReceiptLine.find(@line.receipt_line_id)
      guard(basis.slice_id == @from.slice_id && @line.request_qty <= basis.confirmed_qty, "BASIS")
      guard(@from.stock_status == "AVAILABLE" && Location.find(@from.location_id).location_type == "RECEIVING", "SOURCE")
      # P06-A (ADR-DEV-009 R02): 목적지는 고정하고 잠그며, 실사 통제 중인 슬라이스로는 적치할 수 없다.
      require_clear(@to.id)
      @done = @line.completed_qty + @qty
      @limit = @line.request_qty - @line.cancelled_qty
      Rules.check!("TASK_LIMIT", done:@done, limit:@limit)
      held = StockHold.where(slice_id: @from.slice_id, released_at: nil).sum(:hold_qty)
      Rules.check!("FREE_QTY", on_hand:@from.on_hand_qty, allocated:@from.allocated_qty, held:held, qty:@qty)
    end

    # 작업 이벤트(WORK_EVENT)를 만든다.
    def create_event(args)
      @event = WorkEvent.create!(event_id: uid, command_id: args.fetch("command_id"), source_key: @source,
        payload_hash: @event_hash, effective_date: @day, task_line_id: @line&.task_line_id, event_type: @kind)
      {"event_id"=>@event.event_id}
    end

    # 입고 문서 헤더를 만든다. 한 요청에서 한 번만 만들고 재사용한다.
    def create_receipt(_args)
      @doc ||= Receipt.create!(receipt_id: uid, warehouse_id: @a.warehouse_id, owner_id: @a.owner_id, status: "CONFIRMED")
      {"receipt_id"=>@doc.receipt_id}
    end

    # 입고 문서 라인을 만든다.
    def create_line(args)
      @rl = ReceiptLine.create!(receipt_line_id: uid, receipt_id: args.fetch("receipt_id"), line_no: @line_no || 1,
        arrival_line_id: @a.arrival_line_id, inspection_id: @inspection.inspection_id, slice_id: @to.slice_id,
        event_id: args.fetch("event_id"), confirmed_qty: args.fetch("qty"))
      {"receipt_line_id"=>@rl.receipt_line_id}
    end

    # 도크 보관 이동(ACCEPT)을 기록한다.
    def accept_custody(args)
      CustodyMovement.create!(custody_move_id: uid, arrival_line_id: @a.arrival_line_id,
        from_location_id: @a.dock_location_id, move_type: "ACCEPT", qty: args.fetch("qty"), receipt_line_id: args.fetch("receipt_line_id"))
    end

    # 재고 원장 한 줄을 쓴다. 시나리오 종류마다 허용되는 증감 조합이 정해져 있고, 어긋나면 거절한다.
    # 권리만 바꾸는 시나리오(RIGHTS_ONLY), 처분 다리(DISPOSAL_LEG), 이중 증감(DUAL_DELTA), 이동만(MOVEMENT_ONLY).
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

    # 이동 다리마다 원장을 쓰고 슬라이스 수량을 조건부 UPDATE 로 반영한다. 읽은 값과 달라졌으면 STALE_BALANCE 로 거절한다.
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

    # 작업 라인과 헤더의 완료 수량·상태를 갱신한다.
    def advance_task(args)
      guard(args.values_at("task_line_id","qty")==[@line.task_line_id,@qty],"TASK")
      @status = @done == @limit ? "DONE" : "IN_PROGRESS"
      @line.update!(completed_qty: @done, status: @status)
      pending = WarehouseTaskLine.where(task_id:@task.id).where.not(status:%w[DONE CANCELLED]).exists?
      @header_status = pending ? "IN_PROGRESS" : "DONE"
      @task.update!(status:@header_status)
    end

    def available
      # SQLite 는 뷰 값을 REAL 로 돌려주므로 소수 3자리 값을 정확히 읽는다(ADR-DEV-005).
      BigDecimal(VAvailability.find_by!(@scope).raw_available.to_s).round(3)
    end

    # 예약·할당(권리) 시나리오의 잠금: 출고 라인과 그 약정 행을 번호순으로 잠그고 사전 가용량·열린 수량을 기록한다.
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

    # 예약 사전 검사: 주문 일치, 주문 한도, 가용 수량.
    def check_reserve(args)
      guard(args.fetch("outbound_line_id")==@order.outbound_line_id,"ORDER")
      q=args.fetch("qty")
      Rules.check!("ORDER_LIMIT", issued:@order.issued_qty, cancelled:@order.cancelled_qty, open:@prior_open, qty:q, requested:@order.request_qty)
      Rules.check!("AVAILABLE", available:@prior, needed:q)
    end

    # 할당 사전 검사: 실사 통제 여부, 풀 잔량, 보관 구획 여부, 단계, 가용 수량.
    def check_allocate(args)
      require_clear(@target.id)
      guard(args.values_at("outbound_line_id","slice_id")==[@order.outbound_line_id,@target.slice_id],"ORDER")
      q=args.fetch("qty")
      guard(@pool && @pool.open_qty >= q && @ctrl.unalloc_reserved_qty >= q,"POOL")
      # 할당은 기존 예약을 바꾸는 것이므로 부족 상태에서도 물리 수량 한도를 지킨다.
      guard(@prior>=0 || blocked_ids.where(slice_id:StockSlice.where(**@scope).select(:slice_id)).exists?,"AVAILABLE")
      guard(@target.stock_status=="AVAILABLE" && Location.find(@target.location_id).location_type=="STORAGE","NOT_STORAGE")
      guard(!@assigned || @assigned.commitment_stage=="ALLOCATED","STAGE")
      held=StockHold.where(slice_id:@target.slice_id,released_at:nil).sum(:hold_qty)
      Rules.check!("FREE_QTY", on_hand:@target.on_hand_qty, allocated:@target.allocated_qty, held:held, qty:q)
    end

    # 약정(StockCommitment) 행의 열린 수량을 증감하고, 권리 시나리오는 원장에 쓰고 그 밖은 이중 원장이 있는지 확인한다.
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

    # 예약: 미할당 풀에 수량을 더하고 통제 행의 미할당 예약량을 늘린다.
    def reserve_stock(args)
      q=args.fetch("qty")
      @pool=change_claim(@pool,nil,q,args.fetch("event_id"),1)
      @ctrl.update!(unalloc_reserved_qty:@ctrl.unalloc_reserved_qty+q)
      {"commitment_id"=>@pool.commitment_id}
    end

    # 할당: 풀에서 빼고 대상 구획의 약정에 더하며 구획의 할당 수량과 통제 행을 맞춘다.
    def allocate_stock(args)
      q=args.fetch("qty")
      event=args.fetch("event_id")
      change_claim(@pool,nil,-q,event,1)
      @assigned=change_claim(@assigned,@target.slice_id,q,event,2)
      @target.update!(allocated_qty:@target.allocated_qty+q)
      @ctrl.update!(unalloc_reserved_qty:@ctrl.unalloc_reserved_qty-q)
      {"commitment_id"=>@assigned.commitment_id}
    end

    # 권리 시나리오 사후 검증: 원장 이력, 약정 합계, 통제 행, 할당 수량, 가용량 변화가 모두 기대와 같아야 한다.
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

    # 사후 검증. 시나리오별 검증으로 나누고, 일반 이동은 원장 다리·잔액·인수·이전 결과를 대조한다.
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
require_relative "business_days"
require_relative "shortage_history"
require_relative "warehouse_reports"
require_relative "stock_control"
