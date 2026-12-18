module BusinessEngine
  # 재고 이전 단계 문서(입고 예정·도착·검수·반출·작업 지시·반송)를 처리한다. 명령 트랜잭션과 별도의 정책을 쓰되, 번호 발급과 guard 는 Executor 것을 재사용한다.
  class Documents < Executor
    # 문서 계획서가 있는 설정 폴더와 승인된 계획서 해시 목록(manifest).
    ROOT = File.expand_path("../config", __dir__)
    MANIFEST = JSON.parse(File.read("#{ROOT}/document_manifest.json")).freeze
    # 쓰기 대상 => [모델, 컬럼마다 허용되는 값의 출처]. 출처는 input(요청), header(헤더 번호), item(줄), system(서버 값) 중 하나다.
    CATALOG = {
      "outbound_order"=>[OutboundOrder,%w[input.warehouse_id input.owner_id input.ship_to_party_id input.ext_order_no system.source_system input.split_no system.requested]],
      "outbound_line"=>[OutboundLine,%w[header.outbound_id system.line_no input.warehouse_id input.owner_id item.product_id item.request_qty]],
      "outbound_check"=>[OutboundCheck,%w[item.commitment_id item.pass_qty item.fail_qty system.active]],
      "warehouse_task"=>[WarehouseTask,%w[system.task_type input.task_no input.warehouse_id input.owner_id input.assigned_user_id system.ready]],
      "pick_line"=>[WarehouseTaskLine,%w[header.task_id system.line_no item.from_slice_id item.to_location_id item.commitment_id item.request_qty system.ready]],
      "putaway_line"=>[WarehouseTaskLine,%w[header.task_id system.line_no item.from_slice_id item.to_location_id item.receipt_line_id item.request_qty system.ready]],
      "inbound_order"=>[InboundOrder,%w[input.warehouse_id input.owner_id input.doc_no system.type]],
      "inbound_line"=>[InboundLine,%w[header.inbound_id system.line_no item.product_id item.plan_base_qty]],
      "arrival"=>[Arrival,%w[input.warehouse_id input.doc_no input.dock_location_id]],
      "arrival_line"=>[ArrivalLine,%w[header.arrival_id input.owner_id system.line_no item.inbound_line_id item.actual_product_id item.lot_id item.arrived_base_qty]],
      "inspection"=>[Inspection,%w[item.arrival_line_id item.portion_no item.pass_qty item.fail_qty system.active]]
    }.freeze
    # 문서 종류 => [헤더 대상, 줄 대상, 추가 입력 키, 줄 키]
    PROFILES = {
      "custody_return"=>[nil,nil,[],%w[arrival_line_id return_qty]],
      "outbound"=>["outbound_order","outbound_line",%w[ship_to_party_id ext_order_no split_no],%w[product_id request_qty]],
      "outbound_check"=>[nil,"outbound_check",[],%w[commitment_id pass_qty fail_qty]],
      "pick_task"=>["warehouse_task","pick_line",%w[task_no assigned_user_id],%w[from_slice_id to_location_id commitment_id request_qty]],
      "putaway_task"=>["warehouse_task","putaway_line",%w[task_no assigned_user_id],%w[from_slice_id to_location_id receipt_line_id request_qty]],
      "plan"=>["inbound_order","inbound_line",%w[doc_no],%w[product_id plan_base_qty]],
      "arrival"=>["arrival","arrival_line",%w[doc_no dock_location_id],%w[inbound_line_id actual_product_id lot_id arrived_base_qty]],
      "inspection"=>[nil,"inspection",[],%w[arrival_line_id portion_no pass_qty fail_qty]],
      "revise"=>[nil,"inbound_line",[],%w[inbound_line_id revision_no plan_base_qty]]
    }.freeze

    # 문서 계획서를 검증한다: 프로필·키·버전(DOCUMENT), 입고 유형(TYPE), 헤더 생성 단계(HEADER), 줄 단계가 프로필에서 정해진 것과 같은지(WRITE_CONTRACT).
    def self.compile(code,p)
      raise Error,"PROFILE" unless p.is_a?(Hash) && PROFILES.key?(p["profile"])
      profile=p["profile"]
      head,line=PROFILES.fetch(profile)
      keys=%w[code version profile each]
      keys << "type" if profile=="plan"
      keys << "header" if head
      raise Error,"DOCUMENT" unless p.keys.sort==keys.sort && p["code"]==code && p["version"].eql?(1)
      raise Error,"TYPE" if profile=="plan" && !%w[PURCHASE TRANSFER].include?(p["type"])
      create=lambda do |target|
        fields=CATALOG.fetch(target).last.to_h do |path|
          name={"system.requested"=>"status","system.ready"=>"status","system.type"=>"inbound_type","system.active"=>"status"}.fetch(path,path.split(".").last)
          [name,path]
        end
        {"action"=>"CREATE_RECORD","target"=>target,"fields"=>fields}
      end
      raise Error,"HEADER" if head && p["header"]!=create.call(head)
      body=if profile=="custody_return"
        [{"action"=>"RETURN_REJECTED"}]
      elsif profile=="revise"
        [{"action"=>"UPDATE_RECORD","target"=>"inbound_line","key"=>"item.inbound_line_id",
          "expected_revision"=>"item.revision_no","fields"=>{"plan_base_qty"=>"item.plan_base_qty"}}]
      else
        [create.call(line)]
      end
      body << {"action"=>"REGISTER_CUSTODY"} if profile=="arrival"
      raise Error,"WRITE_CONTRACT" unless body==p["each"]
      p
    end

    # 문서 한 건을 실행한다: 승인된 계획서 확인 → 입력 정규화 → 범위 권한 확인 → 바깥 트랜잭션 거부 → 트랜잭션 안에서 기록. 같은 요청 키는 재현 처리된다.
    def run(code,input,authorize,business_day=nil)
      @policy=ExecutionPolicy.wrap(authorize)
      @code=code
      @business_day=business_day
      guard(MANIFEST.key?(code) && /\A[A-Z_]+\z/.match?(code),"UNKNOWN_CODE")
      raw=File.binread("#{ROOT}/documents/#{code.downcase}.yml").gsub("\r\n","\n")
      guard(Digest::SHA256.hexdigest(raw)==MANIFEST.fetch(code),"UNAPPROVED")
      @plan=Documents.compile(code,YAML.safe_load(raw,aliases:false))
      @profile=@plan.fetch("profile")
      @task_kind={"pick_task"=>"PICK","putaway_task"=>"PUTAWAY"}[@profile]
      @i=normalize(input)
      @scope={warehouse_id:@i["warehouse_id"],owner_id:@i["owner_id"]}.freeze
      guard(@policy.call(code,@scope)==true,"DENIED")
      @db=ActiveRecord::Base.connection
      guard(!@db.transaction_open?,"OUTER_TRANSACTION")
      guard(LAB_ADAPTERS.include?(@db.adapter_name), "UNSUPPORTED_LAB_DATABASE")
      @key={source_system:"WMS",request_key:@i["request_key"]}
      @hash=digest([code,@plan["version"],@i])
      ActiveRecord::Base.uncached { transact(code) }
    end

    private

    # 입력 형식을 엄격히 검사하고 정규화한다: 허용 키만(FIELDS), 문서·작업 번호 형식, 줄 수 1~100, 수량 정밀도(PRECISION)와 양수, 번호는 양의 정수.
    def normalize(input)
      _,_,extra,fields=PROFILES.fetch(@profile)
      keys=%w[warehouse_id owner_id request_key lines]+extra
      keys << "source_party_id" if @profile=="plan" && input.is_a?(Hash) && input.stringify_keys.key?("source_party_id")
      if %w[plan outbound].include?(@profile) && input.is_a?(Hash) && input.stringify_keys.key?("effective_date")
        keys << "effective_date"
      end
      guard(input.is_a?(Hash) && input.size==keys.size && input.stringify_keys.keys.sort==keys.sort,"FIELDS")
      h=input.stringify_keys.slice(*keys)
      @target_day=h.key?("effective_date") ? parse_day(h["effective_date"]) : nil
      guard(h["request_key"].is_a?(String) && /\A[A-Za-z0-9_-]{1,100}\z/.match?(h["request_key"]),"KEY")
      guard(h["doc_no"].is_a?(String) && /\A[A-Za-z0-9_-]{1,40}\z/.match?(h["doc_no"]),"DOC_NO") if h.key?("doc_no")
      guard(h["task_no"].is_a?(String) && /\A[A-Za-z0-9_-]{1,40}\z/.match?(h["task_no"]),"TASK_NO") if @task_kind
      if @profile=="outbound"
        guard(h["ext_order_no"].is_a?(String) && /\A[A-Za-z0-9_-]{1,40}\z/.match?(h["ext_order_no"]),"ORDER_NO")
        positive_id(h["split_no"])
        guard(h["split_no"]<10**10,"SPLIT")
      end
      h.each{|k,v| positive_id(v) if k.end_with?("_id")}
      guard(h["lines"].is_a?(Array) && h["lines"].size.between?(1,100),"LINES")
      h["lines"]=h["lines"].map do |raw|
        if @profile=="outbound" && raw.is_a?(Hash)
          guard((raw.stringify_keys.keys & %w[lot_id required_lot_id]).empty?,"LOT_UNSUPPORTED")
        end
        guard(raw.is_a?(Hash) && raw.size==fields.size && raw.stringify_keys.keys.sort==fields.sort,"LINE_FIELDS")
        row=raw.stringify_keys.slice(*fields)
        row.each do |k,v|
          next if v.nil? && %w[inbound_line_id lot_id].include?(k) && @profile=="arrival"
          if k.end_with?("_qty")
            guard((v.is_a?(Integer)||v.is_a?(String)) && /\A\d{1,12}(\.\d{1,3})?\z/.match?(v.to_s),"PRECISION")
            q=BigDecimal(v.to_s)
            guard(q.positive? || %w[inspection outbound_check].include?(@profile),"QTY")
            row[k]=q.to_s("F")
          else
            positive_id(v)
            guard(v<10**10,"RANGE") if k.end_with?("_no")
          end
        end
        row
      end
      h
    end

    # 번호는 1 이상의 정수여야 한다(ID).
    def positive_id(value)
      guard(value.is_a?(Integer) && value.between?(1,10**19-1),"ID")
    end

    # 한 문서를 한 트랜잭션에 기록한다. 같은 요청 키가 있으면 권한을 다시 확인하고 저장된 결과를 재현하며, 없으면 요청 행·헤더·줄을 만들고 결과를 요청 행에 저장한다.
    # 동시에 같은 키가 들어와 유일 제약에 걸리면 새 트랜잭션에서 재현을 시도한다.
    def transact(code)
      scopes=[@scope]
      ActiveRecord::Base.transaction do
        @policy.begin_attempt!(code,:document,scopes)
        existing=BeDocRequest.find_by(@key)
        if existing
          @policy.authorize_replay!(:document,existing,scopes)
          result=replay(existing)
          @policy.record_replay!(:document,existing)
          next result
        end
        request=BeDocRequest.create!(**@key,request_id:uid,payload_hash:@hash)
        day=ensure_open_period!(@target_day, planning: %w[plan outbound].include?(@profile))
        Warehouse.find(@scope[:warehouse_id])
        Party.find(@scope[:owner_id])
        lock_basis
        context=@i.except("lines").transform_keys{|k| "input.#{k}"}
        context["system.source_system"]="ERP"
        context["system.requested"]="REQUESTED"
        context["system.ready"]="READY"
        context["system.task_type"]=@task_kind
        context["system.type"]=@plan["type"]
        context["system.active"]="ACTIVE"
        if @plan["header"]
          header=create_record(@plan["header"],context)
          context["header.#{header.class.primary_key}"]=header.id
        end
        ids=@i["lines"].each_with_index.map do |item,index|
          check_item(item)
          local=context.merge(item.transform_keys{|k| "item.#{k}"})
          local["system.line_no"]=index+1
          record=nil
          @plan["each"].each do |step|
            case step["action"]
            when "RETURN_REJECTED" then record=return_rejected(item)
            when "CREATE_RECORD" then record=create_record(step,local)
            when "UPDATE_RECORD" then record=update_record(step,local)
            when "REGISTER_CUSTODY" then register_custody(record)
            else raise Error,"ACTION"
            end
          end
          record.id.to_i
        end
        result={"business_day"=>day.iso8601,"scenario"=>code,"version"=>@plan["version"],"line_ids"=>ids}
        result[header.class.primary_key]=header.id.to_i if header
        request.update!(result_data:JSON.generate(result))
        @policy.record_success!(:document,request.reload,scopes)
        result
      end
    rescue ActiveRecord::RecordNotUnique
      replayed=replay_after_conflict(BeDocRequest,:document,scopes)
      return replayed if replayed
      raise
    end

    # 문서 종류별로 근거 행(주문 상대방, 도착·입고 예정 라인, 할당, 구획)을 번호 순으로 잠그고 같은 창고·화주 범위인지 확인한다(SCOPE).
    def lock_basis
      return Party.find(@i["ship_to_party_id"]) if @profile=="outbound"
      return lock_checked_claims if @profile=="outbound_check"
      return lock_task_inputs if @task_kind
      if @profile=="arrival"
        guard(Location.exists?(location_id:@i["dock_location_id"],warehouse_id:@scope[:warehouse_id],location_type:"RECEIVING"),"DOCK")
      end
      return if @profile=="plan"
      inspect_mode=%w[inspection custody_return].include?(@profile)
      key=inspect_mode ? "arrival_line_id" : "inbound_line_id"
      ids=@i["lines"].filter_map{|row|row[key]}
      guard(ids.uniq.size==ids.size,"DUPLICATE_LINE") if @profile=="revise"
      @locked=ids.uniq.sort.to_h do |id|
        row=inspect_mode ? ArrivalLine.lock.find(id) : InboundLine.lock.find(id)
        owner=inspect_mode ? row : InboundOrder.find(row.inbound_id)
        guard(owner.warehouse_id==@scope[:warehouse_id] && owner.owner_id==@scope[:owner_id],"SCOPE")
        [id,row]
      end
    end

    # 줄 하나를 문서 종류별 규칙으로 검사한다(상품·로트 존재, 입고 예정 수량 한도 PLAN_LIMIT, 검수 한도 INSPECTION_LIMIT, 이미 도착한 예정 수정 금지 ALREADY_ARRIVED 등).
    def check_item(item)
      return validate_instruction(item) if @task_kind
      case @profile
      when "outbound_check"
        validate_check(item)
      when "outbound"
        StockAvailCtrl.find_by!(**@scope,product_id:item["product_id"])
      when "plan"
        Product.find(item["product_id"])
      when "arrival"
        product=item["actual_product_id"]
        Product.find(product)
        guard(Lot.exists?(lot_id:item["lot_id"],product_id:product),"LOT") if item["lot_id"]
        if item["inbound_line_id"]
          basis=@locked.fetch(item["inbound_line_id"])
          guard(product==basis.product_id,"PRODUCT_MISMATCH")
          used=ArrivalLine.where(inbound_line_id:basis.id).sum(:arrived_base_qty)
          guard(used+BigDecimal(item["arrived_base_qty"])<=basis.plan_base_qty,"PLAN_LIMIT")
        end
      when "inspection"
        line=@locked.fetch(item["arrival_line_id"])
        prior=Inspection.where(arrival_line_id:line.id,status:"ACTIVE")
        qty=BigDecimal(item["pass_qty"])+BigDecimal(item["fail_qty"])
        guard(qty.positive? && prior.sum(:pass_qty)+prior.sum(:fail_qty)+qty<=line.arrived_base_qty,"INSPECTION_LIMIT")
      when "revise"
        guard(!ArrivalLine.exists?(inbound_line_id:item["inbound_line_id"]),"ALREADY_ARRIVED")
      end
    end

    # 계획서의 CREATE_RECORD 단계: 허용된 출처의 값으로 행을 만든다.
    def create_record(step,ctx)
      model=CATALOG.fetch(step.fetch("target")).first
      attrs=step.fetch("fields").transform_values{|ref|ctx.fetch(ref)}
      if model==InboundOrder && @i["source_party_id"]
        attrs["source_party_id"]=Party.find(@i["source_party_id"]).id
      end
      model.create!(attrs.merge(model.primary_key=>uid))
    end

    # 계획서의 UPDATE_RECORD 단계: 개정 번호가 기대값과 같을 때만 수정하고 개정 번호를 1 올린다(STALE_REVISION).
    def update_record(step,ctx)
      model=CATALOG.fetch(step.fetch("target")).first
      id=ctx.fetch(step["key"])
      previous=ctx.fetch(step["expected_revision"])
      guard(previous<9999999999,"REVISION_LIMIT")
      attrs=step["fields"].transform_values{|ref|ctx.fetch(ref)}
      count=model.where(model.primary_key=>id,"revision_no"=>previous).update_all(attrs.merge("revision_no"=>previous+1))
      guard(count==1,"STALE_REVISION")
      @locked.fetch(id).reload
    end

    # 도착 수량을 입고 대기 구역에 보관 이동(ARRIVAL)으로 기록하고 합계가 도착 수량과 같은지 확인한다.
    def register_custody(row)
      CustodyMovement.create!(custody_move_id:uid, arrival_line_id:row.id,
        to_location_id:row.dock_location_id, move_type:"ARRIVAL",qty:row.arrived_base_qty)
      guard(CustodyMovement.where(arrival_line_id:row.id,move_type:"ARRIVAL").sum(:qty)==row.arrived_base_qty,"CUSTODY")
    end
  end
end
