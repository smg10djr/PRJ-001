module BusinessEngine
  # 시나리오 계획서(config/scenarios/*.yml)를 읽고 검증하는 객체.
  # 승인된 해시(approved.json)와 일치하고, 단계 순서·입력·출력 형식이 아래 표와 같을 때만 실행 계획으로 인정한다.
  class Plan
    # 명령 코드 => [사건 종류, 입력 필드, 반드시 지켜야 하는 Action 순서, 외부에 공개되는 출력 필드]
    FLOWS = {
      "SHORTAGE_ASSIGN"=>["SHORTAGE_ASSIGN",%w[outbound_line_id case_id assignee_id],%w[CREATE_EVENT APPLY_SHORTAGE_ASSIGN],%w[event_id]],
      "PICK_TASK_CANCEL"=>["PICK_TASK_CANCEL",%w[outbound_line_id task_line_id cancel_qty],%w[CREATE_EVENT APPLY_PICK_TASK_CANCEL],%w[event_id]],
      "CHECK_DISPOSE"=>["CHECK_DISPOSE",%w[outbound_line_id check_id evidence_id disposition dispose_qty],%w[CREATE_EVENT APPLY_CHECK_DISPOSE],%w[event_id]],
      "SHORTAGE_COUNT"=>["SHORTAGE_COUNT",%w[hold_id evidence_id counted_qty],%w[CREATE_EVENT APPLY_SHORTAGE_COUNT],%w[event_id]],
      "STOCK_UNRESERVE"=>["UNRESERVE",%w[outbound_line_id release_qty],%w[CREATE_EVENT APPLY_UNRESERVE],%w[event_id]],
      "STOCK_DEALLOCATE"=>["DEALLOCATE",%w[outbound_line_id commitment_id release_qty],%w[CREATE_EVENT APPLY_DEALLOCATE],%w[event_id]],
      "PICK_SHORTAGE"=>["PICK_SHORTAGE",%w[outbound_line_id task_line_id short_qty],%w[CREATE_EVENT APPLY_PICK_SHORTAGE],%w[event_id]],
      "PICK_RETURN"=>["PICK_RETURN",%w[outbound_line_id commitment_id slice_id return_qty],%w[CREATE_EVENT APPLY_PICK_RETURN],%w[event_id]],
      "OUTBOUND_CANCEL"=>["OUTBOUND_CANCEL",%w[outbound_line_id cancel_qty],%w[CREATE_EVENT APPLY_OUTBOUND_CANCEL],%w[event_id]],
      "STOCK_HOLD"=>["HOLD",%w[slice_id hold_reason hold_qty],%w[HOLD_STOCK RECORD_HOLD_EVENT],%w[event_id hold_id]],
      "RELEASE_HOLD"=>["RELEASE_HOLD",%w[hold_id],%w[RELEASE_HOLD RECORD_HOLD_EVENT],%w[event_id hold_id]],
      "SHIP_CONFIRM"=>["SHIP", %w[outbound_line_id commitment_id ship_qty],
        %w[CHECK_SHIP CREATE_EVENT CREATE_SHIPMENT USE_CHECKS SHIP_STOCK], %w[event_id shipment_id]],
      "PICK_EXECUTE"=>["PICK", %w[task_line_id pick_qty],
        %w[CHECK_PICK CREATE_EVENT PICK_STOCK ADVANCE_TASK], %w[event_id commitment_id]],
      "RECEIPT_CONFIRM"=>["RECEIPT", %w[arrival_line_id inspection_id confirmed_qty],
        %w[CHECK_RECEIPT CREATE_EVENT CREATE_RECEIPT CREATE_RECEIPT_LINE ACCEPT_CUSTODY POST_STOCK], %w[event_id receipt_id receipt_line_id]],
      "PUTAWAY_EXECUTE"=>["PUTAWAY", %w[task_line_id move_qty],
        %w[CHECK_TASK CREATE_EVENT TRANSFER_STOCK ADVANCE_TASK], %w[event_id]],
      "STOCK_RESERVE"=>["RESERVE", %w[outbound_line_id reserve_qty],
        %w[CHECK_RESERVE CREATE_EVENT RESERVE_STOCK], %w[event_id commitment_id]],
      "STOCK_ALLOCATE"=>["ALLOCATE", %w[outbound_line_id slice_id allocate_qty],
        %w[CHECK_ALLOCATE CREATE_EVENT ALLOCATE_STOCK], %w[event_id commitment_id]]
    }.freeze
    # Action 이름 => [처리 메서드, 인자(형식 있음), 출력(형식 있음)]
    ACTIONS = {
      "APPLY_SHORTAGE_ASSIGN"=>[:assign_shortage,%w[event_id],[]],
      "APPLY_PICK_TASK_CANCEL"=>[:pick_task_cancel,%w[event_id qty],[]],
      "APPLY_CHECK_DISPOSE"=>[:dispose_check,%w[event_id qty],[]],
      "APPLY_SHORTAGE_COUNT"=>[:resolve_count,%w[event_id qty],[]],
      "APPLY_UNRESERVE"=>[:unreserve,%w[event_id qty],[]],
      "APPLY_DEALLOCATE"=>[:deallocate,%w[event_id qty],[]],
      "APPLY_PICK_SHORTAGE"=>[:pick_shortage,%w[event_id qty],[]],
      "APPLY_PICK_RETURN"=>[:pick_return,%w[event_id qty],[]],
      "APPLY_OUTBOUND_CANCEL"=>[:outbound_cancel,%w[event_id qty],[]],
      "HOLD_STOCK"=>[:hold_stock,%w[slice_id hold_reason qty],%w[hold_id]],
      "RELEASE_HOLD"=>[:release_hold,%w[hold_id],[]],
      "RECORD_HOLD_EVENT"=>[:record_hold_event,%w[command_id hold_id],%w[event_id]],
      "CHECK_SHIP"=>[:check_ship,%w[outbound_line_id commitment_id qty],[]],
      "CREATE_SHIPMENT"=>[:create_shipment,%w[event_id commitment_id qty],%w[shipment_id]],
      "USE_CHECKS"=>[:use_checks,%w[shipment_id commitment_id qty],[]],
      "SHIP_STOCK"=>[:ship_stock,%w[event_id shipment_id qty],[]],
      "CHECK_PICK"=>[:check_pick,%w[task_line_id qty],[]],
      "PICK_STOCK"=>[:pick_stock,%w[event_id task_line_id qty],%w[commitment_id]],
      "CHECK_RECEIPT"=>[:check_receipt,%w[arrival_line_id inspection_id qty],[]],
      "CHECK_TASK"=>[:check_task,%w[task_line_id qty],[]],
      "CHECK_RESERVE"=>[:check_reserve,%w[outbound_line_id qty],[]],
      "CHECK_ALLOCATE"=>[:check_allocate,%w[outbound_line_id slice_id qty],[]],
      "CREATE_EVENT"=>[:create_event,%w[command_id],%w[event_id]],
      "CREATE_RECEIPT"=>[:create_receipt,[],%w[receipt_id]],
      "CREATE_RECEIPT_LINE"=>[:create_line,%w[receipt_id event_id qty],%w[receipt_line_id]],
      "ACCEPT_CUSTODY"=>[:accept_custody,%w[receipt_line_id qty],[]],
      "POST_STOCK"=>[:post,%w[event_id qty],[]],
      "TRANSFER_STOCK"=>[:post,%w[event_id qty],[]],
      "ADVANCE_TASK"=>[:advance_task,%w[task_line_id qty],[]],
      "RESERVE_STOCK"=>[:reserve_stock,%w[event_id qty],%w[commitment_id]],
      "ALLOCATE_STOCK"=>[:allocate_stock,%w[event_id qty],%w[commitment_id]]
    }.freeze
    # 모든 명령이 공통으로 받는 입력 필드.
    COMMON = %w[request_key source_id effective_date].freeze
    # 조건이 거짓이면 사유 코드로 Error 를 발생시킨다.
    def self.check(ok, reason)
      raise Error, reason unless ok
    end
    # 명령 코드의 계획서를 읽는다. 코드가 알려진 것인지(UNKNOWN_CODE), 파일의 SHA256 이 승인된 값과 같은지(UNAPPROVED)를 먼저 확인한다.
    # 줄바꿈은 LF 로 통일해 해시를 비교한다(Windows 의 CRLF 로 해시가 달라지지 않게).
    def self.load(code)
      check(FLOWS.key?(code),"UNKNOWN_CODE")
      root = File.expand_path("../config", __dir__)
      raw = File.binread("#{root}/scenarios/#{code.downcase}.yml").gsub("\r\n","\n")
      check(Digest::SHA256.hexdigest(raw) == JSON.parse(File.read("#{root}/approved.json")).fetch(code),"UNAPPROVED")
      compile(code,YAML.safe_load(raw, aliases:false))
    end
    # 계획서 구조를 검증한다: 최상위 키·버전·입력 목록(PLAN), 단계의 Action 순서(ORDER), 단계 id 형식과 중복(STEP_ID).
    # 각 단계의 인자는 앞 단계의 출력이나 입력·시스템 값에서 오며, 형식이 맞아야 한다(bindings).
    def self.compile(code,p)
      _,fields,actions,results=FLOWS.fetch(code)
      check(p.is_a?(Hash) && p.keys.sort==%w[code inputs result steps version] &&
        p["code"]==code && p["version"].eql?(2) && p["inputs"]==COMMON+fields,"PLAN")
      steps=p["steps"]
      check(steps.is_a?(Array) && steps.all?{|s|s.is_a?(Hash)} && steps.map{|s|s["action"]}==actions,"ORDER")
      types={"system.command_id"=>"command_id"}
      fields.each{|f| types["input.#{f}"]=f.end_with?("_qty") ? "qty" : f}
      ids=%w[input system]
      steps.each do |s|
        id=s["id"]
        check(s.keys.sort==%w[action bind id] && id.is_a?(String) && /\A[a-z][a-z0-9_]*\z/.match?(id) && !ids.include?(id),"STEP_ID")
        ids << id
        _,args,outputs=ACTIONS.fetch(s["action"])
        bindings(s["bind"],args,types)
        outputs.each{|o| types["#{id}.#{o}"]=o}
      end
      bindings(p["result"],results,types)
      p
    end
    # 인자(port) 이름이 요구 목록과 정확히 같은지(PORTS), 참조가 존재하는지(REFERENCE), 형식이 맞는지(TYPE) 검사한다.
    def self.bindings(map,keys,types)
      check(map.is_a?(Hash) && map.keys.sort==keys.sort,"PORTS")
      map.each{|port,ref| check(types.key?(ref),"REFERENCE"); check(types[ref]==port,"TYPE") }
    end
  end
end
