module Wms
  # 엔진을 호출하는 유일한 코드.
  # 트랜잭션을 직접 열지 않으며 (E2: 엔진은 바깥 트랜잭션이 있으면 OUTER_TRANSACTION 으로 거부한다),
  # authorize 와 business_day 는 이 모듈이 직접 만든다 (E1).
  # BUSY 는 같은 입력(따라서 같은 request_key)으로 몇 번 재시도한다 (E4). 업무 규칙 실패는 재시도하지 않는다.
  #
  # AUTH-04 (E6): user 모드에서는 BUSY 재시도를 포함한 모든 시도마다, 인증된 principal 로 새
  # Wms::ExecutionPolicy 를 만든다. user 모드에서는 어떤 Proc 도 엔진에 전달되지 않는다.
  # legacy 모드는 변경이 없다.
  module EngineGateway
    # BUSY 일 때 최대 시도 횟수 (최초 시도 포함).
    MAX_ATTEMPTS = 3
    # 재시도 간 대기 시간의 기본 단위(초). 시도 횟수에 비례해 늘어난다.
    BACKOFF_SECONDS = 0.05

    # 입고 확정(RECEIPT_CONFIRM) 명령을 실행한다.
    # proposal: 저장된 제안 행 (Wms::Proposals.confirm 만 넘긴다, ADR-DEV-025). 요청에서 오는 값이 아니다.
    def self.receipt_confirm(input, principal: nil, proposal: nil) = execute("RECEIPT_CONFIRM", input, principal: principal, proposal: proposal)

    # P09-02: 문서 명령마다 고정된 진입점 하나씩. 명령 이름은 요청에서 가져오지 않는다.
    def self.inbound_register(input, principal: nil, proposal: nil) = execute("INBOUND_REGISTER", input, principal: principal, proposal: proposal)
    def self.arrival_register(input, principal: nil, proposal: nil) = execute("ARRIVAL_REGISTER", input, principal: principal, proposal: proposal)
    def self.inspection_register(input, principal: nil, proposal: nil) = execute("INSPECTION_REGISTER", input, principal: principal, proposal: proposal)
    def self.custody_return(input, principal: nil) = execute("CUSTODY_RETURN", input, principal: principal)
    # MVP S2: 적치. 지시 생성(문서)과 실행(명령)은 각각 고정 진입점이다.
    def self.putaway_task_create(input, principal: nil) = execute("PUTAWAY_TASK_CREATE", input, principal: principal)
    def self.putaway_execute(input, principal: nil) = execute("PUTAWAY_EXECUTE", input, principal: principal)
    # MVP S3: 출고. 명령마다 고정 진입점 하나씩.
    def self.outbound_register(input, principal: nil) = execute("OUTBOUND_REGISTER", input, principal: principal)
    def self.stock_reserve(input, principal: nil) = execute("STOCK_RESERVE", input, principal: principal)
    def self.stock_allocate(input, principal: nil) = execute("STOCK_ALLOCATE", input, principal: principal)
    def self.pick_task_create(input, principal: nil) = execute("PICK_TASK_CREATE", input, principal: principal)
    def self.pick_execute(input, principal: nil) = execute("PICK_EXECUTE", input, principal: principal)
    def self.outbound_check(input, principal: nil) = execute("OUTBOUND_CHECK", input, principal: principal)
    def self.ship_confirm(input, principal: nil) = execute("SHIP_CONFIRM", input, principal: principal)
  # MVP S4: 보류·해제.
  def self.stock_hold(input, principal: nil) = execute("STOCK_HOLD", input, principal: principal)
  def self.release_hold(input, principal: nil) = execute("RELEASE_HOLD", input, principal: principal)
    # ADR-DEV-027: 예외 업무. SHORTAGE_COUNT 는 저장된 승인 증빙이 있어야 성공한다.
    def self.pick_shortage(input, principal: nil) = execute("PICK_SHORTAGE", input, principal: principal)
    def self.pick_return(input, principal: nil) = execute("PICK_RETURN", input, principal: principal)
    def self.outbound_cancel(input, principal: nil) = execute("OUTBOUND_CANCEL", input, principal: principal)
    def self.shortage_count(input, principal: nil) = execute("SHORTAGE_COUNT", input, principal: principal)
    # ADR-DEV-030: 남은 시나리오 7개. CHECK_DISPOSE 의 분실(MISSING)은 저장된 승인 증빙이 있어야 성공한다.
    def self.transfer_plan_register(input, principal: nil) = execute("TRANSFER_PLAN_REGISTER", input, principal: principal)
    def self.inbound_revise(input, principal: nil) = execute("INBOUND_REVISE", input, principal: principal)
    def self.pick_task_cancel(input, principal: nil) = execute("PICK_TASK_CANCEL", input, principal: principal)
    def self.stock_deallocate(input, principal: nil) = execute("STOCK_DEALLOCATE", input, principal: principal)
    def self.stock_unreserve(input, principal: nil) = execute("STOCK_UNRESERVE", input, principal: principal)
    def self.check_dispose(input, principal: nil) = execute("CHECK_DISPOSE", input, principal: principal)
    def self.shortage_assign(input, principal: nil) = execute("SHORTAGE_ASSIGN", input, principal: principal)
    # ADR-DEV-026: 업무일.
    def self.day_open(input, principal: nil) = execute("DAY_OPEN", input, principal: principal)
    def self.day_close(input, principal: nil) = execute("DAY_CLOSE", input, principal: principal)

    # 엔진 호출 1회를 수행한다.
    # `principal` 은 인증된 행위자(user 모드)이며 legacy 모드는 무시한다.
    # 증빙 기반 명령 코드에는 저장된 증빙 출처(ADR-DEV-011)가 전달되고,
    # user 모드에서는 정책의 승인자 재검증이 함께 전달된다.
    def self.execute(code, input, principal: nil, proposal: nil)
      proposal_ready!(code, input, principal, proposal) if proposal
      # 열린 날이 없으면 빈 문자열을 넘긴다. 엔진이 권한과 재전송을 먼저 확인한 뒤 PERIOD_MISSING 으로 거절한다.
      # nil 은 넘기지 않는다: 엔진은 nil 을 하루짜리 시험 자료로 본다.
      business_day = BusinessDay.current.to_s
      trace = SecureRandom.uuid # 최초 시도와 BUSY 재시도를 묶는다. 시도마다 고유한 attempt_id 를 따로 가진다 (D18)
      attempts = 0
      begin
        with_busy_retry(trace: trace, action: code) do
          attempts += 1
          # 시도마다 새 정책(user 모드) 또는 기존 람다(legacy 모드)를 만든다.
          policy = if proposal
                     ProposalExecutionPolicy.new(principal: principal, action: code, proposal: proposal, business_day: business_day.presence)
                   else
                     authorize_for(principal, action_for(code, input))
                   end
          policy.trace_id = trace if policy.respond_to?(:trace_id=)
          begin
            plan_required!(code, input, policy)
            masters_active!(code, input, policy)
            BusinessEngine::Executor.call(code, input, authorize: policy, business_day: business_day,
                                          **approval_for(policy), **evidence_for(code))
          rescue BusinessEngine::Error => e
            e = ErrorMapper.reclassify(e, code) # R2: 저장된 도착 위치를 읽다가 난 DESTINATION 은 입력 오류가 아니다
            begin
              classify!(policy, e, trace, code)
            rescue StandardError
              nil # 여기서의 기록은 최선 노력(best effort)이다: 호출자는 반드시 최초의 거절을 받아야 한다
            end
            raise e
          end
        end
      rescue StandardError => e
        # BusinessEngine::Error 는 시도마다 이미 분류되었다. 엔진이 조회한 알 수 없는 참조
        # (RecordNotFound, ErrorMapper 가 404 로 응답)는 호출자의 입력이며 업무상의 답이다.
        # 그 밖의 모든 것(BUSY 소진, 데이터베이스나 저장소 장애)은 운영상 장애와 알람이며 DENIED 행이 되지 않는다 (D18).
        if e.is_a?(BusinessEngine::Error) && !Busy.busy?(e)
          nil
        elsif e.is_a?(ActiveRecord::RecordNotFound)
          Ops.business_rejection(trace: trace, action: code, code: "NOT_FOUND")
        elsif ErrorMapper.document_conflict?(e)
          Ops.business_rejection(trace: trace, action: code, code: "DOCUMENT_CONFLICT") # 알려진 업무상 유일성 규칙
        else
          Ops.system_fault(trace: trace, action: code, error: e, attempts: attempts)
        end
        HiddenTarget.conceal(e, code, input, principal) unless proposal # 제안의 확정은 본인 제안이라 숨길 번호가 없다
        raise
      end
    end

    # P09-02 (API 계약의 제안): 도착(arrival) 라인은 반드시 입고 계획 라인을 지정해야 한다.
    # 엔진 자체는 null 연결(계획 없는 도착)을 받아들이지만 그 승인 절차는 범위 밖이므로,
    # 엔진이 실행되기 전에 API 가 이를 거부한다.
    # 정책이 이미 통과시킨 호출자에게만 적용하므로, 거절된 호출자는 여전히 엔진의 DENIED 를 받는다.
    # 형식이 잘못된 입력은 엔진 자체의 검증에 맡긴다.
    # 같은 (WMS, request_key) 의 요청 행이 이미 있으면 이 선검사를 건너뛰고 엔진의 재현 정책
    # (소유자 확인 NOT_OWNER, 내용 불일치 REQUEST_CONFLICT)에 맡긴다. 그렇지 않으면 타인이 같은 키로
    # 예정 연결을 null 로 바꿔 보낼 때 거절 감사가 빠지고 재현 정책보다 앞서 응답한다.
    def self.plan_required!(code, input, policy)
      return unless code == "ARRIVAL_REGISTER" && input.is_a?(Hash)

      data = input.stringify_keys
      lines = data["lines"]
      # inbound_line_id 키는 있는데 값이 nil 인 라인이 하나라도 있는 경우만 대상이다.
      return unless lines.is_a?(Array) && lines.any? { |l| l.is_a?(Hash) && l.stringify_keys.key?("inbound_line_id") && l.stringify_keys["inbound_line_id"].nil? }
      return unless data["warehouse_id"].is_a?(Integer) && data["owner_id"].is_a?(Integer)
      return if data["request_key"].is_a?(String) &&
                BusinessEngine::BeDocRequest.exists?(source_system: "WMS", request_key: data["request_key"])
      return unless policy.call(code, { warehouse_id: data["warehouse_id"], owner_id: data["owner_id"] }) == true

      raise BusinessEngine::Error, "PLAN_REQUIRED"
    end

    # MST-01 (ADR-DEV-034): 새 문서와 작업지시에서 고르는 기준정보. 사용중지한 것은 고를 수 없고, 이미 시작한 업무는 막지 않는다.
    # 도착의 상품은 예정에서 이미 정해졌으므로 보지 않는다. 명령 => { 입력 항목 => 기준정보 }. 항목은 머리나 줄에 있다.
    CHOSEN_MASTERS = {
      "INBOUND_REGISTER" => { "source_party_id" => :party, "product_id" => :product }, "TRANSFER_PLAN_REGISTER" => { "product_id" => :product },
      "ARRIVAL_REGISTER" => { "dock_location_id" => :location }, "OUTBOUND_REGISTER" => { "ship_to_party_id" => :party, "product_id" => :product },
      "PUTAWAY_TASK_CREATE" => { "to_location_id" => :location }, "PICK_TASK_CREATE" => { "to_location_id" => :location }
    }.freeze
    # 이 창고·화주의 것만 본다. 다른 화주의 것이 중지됐는지는 알려 주지 않는다. 바인딩은 번호, 창고, 화주 순이다.
    STOPPED = {
      product: ["PRODUCT_STOPPED", "SELECT 1 FROM product p JOIN stock_avail_ctrl c ON c.product_id=p.product_id WHERE p.active=0 AND p.product_id=? AND c.warehouse_id=? AND c.owner_id=?"],
      party: ["PARTY_STOPPED", "SELECT 1 FROM party WHERE active=0 AND party_id=? AND ? IS NOT NULL AND owner_id=?"],
      location: ["LOCATION_STOPPED", "SELECT 1 FROM location WHERE active=0 AND location_id=? AND warehouse_id=? AND ? IS NOT NULL"]
    }.freeze

    # plan_required! 과 같은 순서를 지킨다: 권한이 없는 호출자는 엔진의 DENIED 를, 이미 처리한 요청 키는 처음 결과를 받는다.
    # 형식이 잘못된 입력은 엔진의 검증에 맡긴다. 이 확인과 엔진 실행 사이에 중지된 항목은 시작한 업무로 본다.
    def self.masters_active!(code, input, policy)
      fields = CHOSEN_MASTERS[code]
      return unless fields && input.is_a?(Hash)

      data = input.stringify_keys
      pair = data.values_at("warehouse_id", "owner_id")
      return unless pair.all?(Integer) && data["lines"].is_a?(Array) && data["lines"].size <= 100 && MasterInstall.installed?
      return if data["request_key"].is_a?(String) && BusinessEngine::BeDocRequest.exists?(source_system: "WMS", request_key: data["request_key"])

      parts = [data, *data["lines"].grep(Hash).map(&:stringify_keys)]
      stopped = fields.find do |field, kind|
        parts.filter_map { |part| part[field] }.grep(Integer).uniq.any? { |id| Sql.value(STOPPED.fetch(kind).last, id, *pair) }
      end
      return unless stopped && policy.call(code, { warehouse_id: pair[0], owner_id: pair[1] }) == true

      raise BusinessEngine::Error, STOPPED.fetch(stopped.last).first
    end

    # 한 시도의 단일 기록 경계. 엔진 트랜잭션이 끝난 뒤에 호출된다.
    # 권한/의무 거절은 DENIED 행 하나가 되고, 업무 실패는 업무 로그로 가며, BUSY 는 재시도되므로 기록하지 않는다.
    def self.classify!(policy, error, trace, code)
      return if Busy.busy?(error)

      if policy.respond_to?(:denied?) && policy.denied? && ExecutionPolicy::DENIAL_ERRORS.include?(error.message)
        policy.record_denied!(error)
      elsif ErrorMapper.system_code?(error.message)
        Ops.system_fault(trace: trace, action: code, error: error)
      else
        Ops.business_rejection(trace: trace, action: code, code: error.message)
      end
    end

    # CHECK_DISPOSE 는 처분 종류(disposition)별로 권한이 부여된다 (ADR-DEV-030).
    # 역할 표에 없는 값은 거부된다. 그 외 명령은 코드를 그대로 동작 이름으로 쓴다.
    def self.action_for(code, input)
      return code unless code == "CHECK_DISPOSE"

      # 같은 이름의 문자열 키와 심볼 키가 함께 있으면, 이 검사와 엔진의 stringify_keys (나중 값이 이김) 가
      # 서로 다른 값을 볼 수 있다. 추측하지 않고 그런 입력을 거부한다.
      raise BusinessEngine::Error, "FIELDS" if input.is_a?(Hash) && input.key?("disposition") && input.key?(:disposition)

      disposition = input.is_a?(Hash) ? (input["disposition"] || input[:disposition]) : nil
      "CHECK_DISPOSE:#{disposition}"
    end

    # 증빙 기반 명령(SHORTAGE_COUNT, CHECK_DISPOSE)에는 저장된 실사 증빙 출처를 엔진에 전달한다.
    def self.evidence_for(code)
      %w[SHORTAGE_COUNT CHECK_DISPOSE].include?(code) ? { evidence: BusinessEngine::CountEvidenceStore.source } : {}
    end

    # 현재 인증 모드 ("legacy" 또는 "user").
    def self.auth_mode = Rails.configuration.x.wms.auth_mode

    # legacy: 기존 람다를 그대로 쓴다. user: 새 정책 객체를 만든다. principal 이 없으면 프로그래밍 오류다.
    def self.authorize_for(principal, action)
      return AccessPolicy.authorizer if auth_mode == "legacy"
      # MCP 자격은 제안만 할 수 있다. 컨트롤러가 먼저 막으며, 여기까지 왔다면 호출자의 버그다 (ADR-DEV-025 A4).
      unless principal.is_a?(Principal) && principal.credential != "MCP"
        Ops.system_fault(trace: nil, action: action, error: ArgumentError.new("no usable principal")) # 호출자의 버그이지 거절이 아니다
        raise BusinessEngine::Error, "DENIED"
      end

      ExecutionPolicy.new(principal: principal, action: action, channel: principal.channel)
    end

    # 제안 확정은 user 모드의 브라우저 세션에서만 실행된다. 다른 조건으로 불리거나 엔진에 넘길 입력이 저장된 제안과
    # 다르면 호출자의 버그이므로 엔진을 부르기 전에 멈춘다. 일반 정책으로 대체 실행하지 않는다.
    def self.proposal_ready!(code, input, principal, proposal)
      return if auth_mode == "user" && LlmPropose.enabled? && principal.is_a?(Principal) && principal.credential == "SESSION" &&
                proposal[:action_code] == code && input == Proposals.engine_input(proposal)

      Ops.system_fault(trace: nil, action: code, error: ArgumentError.new("proposal context"))
      raise ProposalError, "PROPOSAL_BROKEN"
    end

    # 정책이 승인 재검증(verify_approval!)을 제공하면 엔진의 approval: 인자로 전달할 해시를 만든다.
    def self.approval_for(policy)
      policy.respond_to?(:verify_approval!) ? { approval: policy.method(:verify_approval!) } : {}
    end

    # 블록을 실행하되 BUSY 오류면 최대 MAX_ATTEMPTS 회까지 점점 길게 기다리며 재시도한다.
    # BUSY 가 아닌 오류나 시도 횟수를 다 쓴 BUSY 는 그대로 다시 발생시킨다.
    def self.with_busy_retry(trace: nil, action: nil)
      attempts = 0
      begin
        attempts += 1
        yield
      rescue StandardError => e
        raise unless Busy.busy?(e) && attempts < MAX_ATTEMPTS

        Rails.logger.warn("[wms] BUSY retry trace=#{trace} action=#{Ops.safe(action)} attempt=#{attempts}")
        sleep(BACKOFF_SECONDS * attempts)
        retry
      end
    end
  end
end
