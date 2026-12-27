module Ui
  # 예외 처리 화면 (ADR-DEV-027): 피킹 부족 신고, 실사 등록·승인·취소·확정, 피킹 되돌림, 주문 취소.
  # ADR-DEV-030: 피킹지시 취소, 할당·예약 해제, 검수 불합격 처분(분실은 실사와 승인을 거친다), 부족 담당자 지정.
  # 폼마다 고정 경로 하나가 명령 하나를 부른다. 재고 명령은 Wms::EngineGateway, 실사 증빙은 Wms::EvidenceService 를 쓰므로
  # API 와 같은 권한 정책, 감사, 엔진 검사를 거친다.
  #
  # E1: 아래 fields 만 폼에서 읽는다. 실사자·승인자·업무일은 서버가 정하고, 실사 확정과 분실 처분의 대상과 수량은 저장된 실사에서 읽는다.
  # E2: 여기서 트랜잭션을 열지 않는다. E3: request_key 는 폼과 함께 발급하고 거절되면 유지한다. E4: 오류는 ErrorMapper 로 바꾼다.
  #
  # UI-DESIGN-08: 목록(부족 건, 검수 불합격, 끝나지 않은 출고 줄)과 상세 패널은 Ui::Board 를 쓴다. 번호는 고른 줄에서 채운다.
  # 되돌리기와 취소는 되돌릴 수 없어 폼을 미리 열지 않는다. 버튼을 눌러야 열린다.
  class ExceptionsController < BaseController
    include Board

    DATE = { name: "effective_date", label: "적용일" }.freeze
    # action: 이 권한이 있는 사용자에게만 폼을 보여 준다. 실행 권한은 서비스와 엔진이 다시 판정한다.
    STEPS = {
      "shortage" => {
        title: "피킹 부족 신고", action: "PICK_SHORTAGE", submit: "부족 신고",
        fields: [{ name: "source_id", label: "부족 전표 번호" }, DATE, { name: "task_line_id", label: "피킹지시 줄 번호" },
                 { name: "outbound_line_id", label: "출고 줄 번호" }, { name: "short_qty", label: "부족 수량", hint: "지시 줄의 남은 수량 전부" }]
      },
      "count_register" => {
        title: "실사 등록", action: "EVIDENCE_REGISTER", submit: "실사 등록",
        fields: [{ name: "source_ref", label: "실사 전표 번호" }, { name: "hold_id", label: "부족 보류 번호" },
                 { name: "counted_qty", label: "센 수량", hint: "구획에 실제로 있는 전체 수량" }]
      },
      "count_approve" => {
        title: "실사 승인", action: "EVIDENCE_APPROVE", submit: "승인",
        fields: [{ name: "evidence_id", label: "실사 번호", hint: "승인하면 감모 수량까지 재고를 줄일 수 있습니다. 감모와 신고 초과를 먼저 확인하세요." }]
      },
      "count_cancel" => {
        title: "실사 취소", action: "EVIDENCE_CANCEL", submit: "실사 취소",
        fields: [{ name: "evidence_id", label: "실사 번호" }, { name: "reason", label: "취소 사유", default: "RECOUNT", options: [["다시 세기", "RECOUNT"], ["대상을 잘못 고름", "WRONG_TARGET"], ["수량을 잘못 적음", "WRONG_QTY"], ["기타", "OTHER"]] }]
      },
      "count_confirm" => {
        title: "실사 확정", action: "SHORTAGE_COUNT", submit: "실사 확정",
        fields: [{ name: "source_id", label: "확정 전표 번호" }, DATE,
                 { name: "evidence_id", label: "승인된 실사 번호", hint: "센 수량으로 재고를 맞추고 부족 보류를 끝냅니다." }]
      },
      "pick_return" => {
        title: "피킹 되돌림", action: "PICK_RETURN", submit: "되돌리기",
        fields: [{ name: "source_id", label: "되돌림 전표 번호" }, DATE, { name: "commitment_id", label: "피킹 완료 번호" },
                 { name: "outbound_line_id", label: "출고 줄 번호" }, { name: "slice_id", label: "되돌릴 저장 구획", slice: true }, { name: "return_qty", label: "되돌릴 수량" }]
      },
      "order_cancel" => {
        title: "주문 취소", action: "OUTBOUND_CANCEL", submit: "주문 취소",
        fields: [{ name: "source_id", label: "취소 전표 번호" }, DATE, { name: "outbound_line_id", label: "출고 줄 번호" },
                 { name: "cancel_qty", label: "취소 수량", hint: "취소는 되돌릴 수 없습니다. 피킹한 수량은 먼저 되돌려야 합니다." }]
      },
      "task_cancel" => {
        title: "피킹지시 취소", action: "PICK_TASK_CANCEL", submit: "지시 취소",
        fields: [{ name: "source_id", label: "지시 취소 전표 번호" }, DATE, { name: "task_line_id", label: "피킹지시 줄 번호" },
                 { name: "outbound_line_id", label: "출고 줄 번호" }, { name: "cancel_qty", label: "취소할 지시 수량", hint: "할당은 그대로 남습니다. 재고가 없어서라면 부족 신고를 하세요" }]
      },
      "deallocate" => {
        title: "할당 해제", action: "STOCK_DEALLOCATE", submit: "할당 해제",
        fields: [{ name: "source_id", label: "할당 해제 전표 번호" }, DATE, { name: "commitment_id", label: "할당 번호" },
                 { name: "outbound_line_id", label: "출고 줄 번호" }, { name: "release_qty", label: "해제 수량", hint: "예약 상태로 돌아갑니다. 피킹지시가 남은 수량은 지시를 먼저 취소하세요" }]
      },
      "unreserve" => {
        title: "예약 해제", action: "STOCK_UNRESERVE", submit: "예약 해제",
        fields: [{ name: "source_id", label: "예약 해제 전표 번호" }, DATE, { name: "outbound_line_id", label: "출고 줄 번호" },
                 { name: "release_qty", label: "해제 수량", hint: "다른 주문이 쓸 수 있게 됩니다. 주문은 그대로 남습니다" }]
      },
      "dispose" => {
        title: "불합격 처분", action: "CHECK_DISPOSE:PASS", submit: "처분",
        fields: [{ name: "source_id", label: "처분 전표 번호" }, DATE, { name: "check_id", label: "검수 번호" }, { name: "outbound_line_id", label: "출고 줄 번호" },
                 { name: "disposition", label: "처분 종류", options: [["정상: 출고 가능", "PASS"], ["파손: 파손 재고로", "DAMAGE"], ["오피킹: 저장 구획으로", "WRONG_PICK"]] },
                 { name: "dispose_qty", label: "처분 수량", hint: "처분하면 내 승인으로 기록되고 되돌릴 수 없습니다. 실물이 없으면 분실 실사를 하세요" }]
      },
      "loss_register" => {
        title: "분실 실사 등록", action: "EVIDENCE_REGISTER", submit: "분실 실사 등록",
        fields: [{ name: "source_ref", label: "실사 전표 번호" }, { name: "check_id", label: "검수 번호" },
                 { name: "counted_qty", label: "찾은 수량", hint: "남은 불합격 수량 중 실제로 있는 수량. 모두 없으면 0. 처분을 확정할 때까지 이 상품의 피킹과 출고를 멈추세요. 움직이면 다시 세어야 합니다" }]
      },
      "loss_confirm" => {
        title: "분실 처분 확정", action: "CHECK_DISPOSE:MISSING", submit: "분실 처분",
        fields: [{ name: "source_id", label: "분실 처분 전표 번호" }, DATE,
                 { name: "evidence_id", label: "승인된 분실 실사 번호", hint: "못 찾은 수량만큼 보유 재고를 줄입니다." }]
      },
      "assign" => {
        title: "부족 담당자 지정", action: "SHORTAGE_ASSIGN", submit: "담당자 지정",
        fields: [{ name: "source_id", label: "지정 전표 번호" }, DATE, { name: "case_id", label: "부족 건 번호" },
                 { name: "outbound_line_id", label: "출고 줄 번호" }, { name: "assignee_id", label: "담당자 번호", slice: true }]
      }
    }.freeze
    INTEGER_FIELDS = %w[outbound_line_id task_line_id hold_id evidence_id commitment_id slice_id check_id case_id assignee_id].freeze
    # 줄의 종류는 ExceptionBoardQuery 를 따른다. "처리 대기"에는 끝난 것과 되돌리기·취소를 넣지 않는다.
    TABS = { "all" => "처리 대기", "count" => "부족 실사", "fail" => "검수 불합격", "short" => "미해결 부족", "undo" => "되돌리기·취소", "done" => "최근 완료" }.freeze
    # 패널의 버튼 이름. 순서는 처음 열 폼을 고르는 순서다.
    VERBS = { "dispose" => "처분", "count_approve" => "승인", "count_confirm" => "실사 확정", "loss_confirm" => "분실 확정", "count_register" => "실사 등록", "loss_register" => "분실 실사",
              "count_cancel" => "실사 취소", "assign" => "담당자 지정", "unreserve" => "예약 해제", "deallocate" => "할당 해제", "shortage" => "부족 신고", "task_cancel" => "지시 취소",
              "pick_return" => "되돌리기", "order_cancel" => "주문 취소" }.freeze
    ON_REQUEST = %w[count_cancel assign unreserve deallocate shortage task_cancel pick_return order_cancel].freeze # 누르기 전에는 폼을 열지 않는다
    DANGER = %w[count_cancel unreserve deallocate shortage task_cancel pick_return order_cancel].freeze
    NEW_STEPS = [].freeze
    FILTERS = [{ name: "doc", label: "주문번호" }, { name: "location", label: "위치" }, { name: "product", label: "상품" }].freeze
    # 고른 줄에서 정해지는 번호. 값을 채우지 못한 때에만 칸을 보인다.
    HIDDEN_FIELDS = %w[outbound_line_id task_line_id hold_id evidence_id commitment_id check_id case_id].freeze
    # 대상이 여러 개일 때 폼의 어느 번호가 대상을 가리키는가.
    CANDIDATE_FIELDS = { "count_approve" => "evidence_id", "count_cancel" => "evidence_id", "count_confirm" => "evidence_id", "loss_confirm" => "evidence_id",
                         "shortage" => "task_line_id", "task_cancel" => "task_line_id", "deallocate" => "commitment_id", "pick_return" => "commitment_id" }.freeze
    ISSUER = "WMS-UI".freeze # 이 화면에서 등록한 실사 전표의 발행처. 전표 번호는 창고·화주와 무관하게 한 번만 쓴다 (ADR-DEV-016)
    SOURCE_REF = Api::V1::CountEvidencesController::SOURCE_REF
    COUNT_STATUS = Wms::CodeNames::EVIDENCE_STATUS
    COUNT_READ = %w[EVIDENCE_REGISTER EVIDENCE_APPROVE EVIDENCE_CANCEL AUDIT_READ].freeze # 실사 증빙 화면과 같은 조회 권한

    MESSAGES = Ui::InboundController::MESSAGES.merge(
      "ORDER_CLOSED" => "이미 끝났거나 취소된 출고 지시입니다.",
      "COUNT_REQUIRED" => "실사를 기다리는 구획입니다. 실사를 확정한 뒤 다시 하세요.",
      "SHORT_BASIS" => "출고 줄과 피킹지시 줄이 맞지 않거나, 부족 수량이 지시 줄의 남은 수량과 다릅니다. 찾은 만큼 먼저 피킹하고 나머지 전부를 신고하세요.",
      "CLAIM_LIMIT" => "출고 줄과 피킹지시 줄 또는 할당 번호가 맞지 않거나, 할당 수량을 넘습니다.", "TASK_STATUS" => "이미 끝난 피킹지시입니다.",
      "NOT_OPEN_SHORTAGE" => "실사를 기다리는 부족 보류가 아닙니다.", "COUNT_VARIANCE" => "허용 범위를 벗어난 수량입니다. 장부보다 많거나, 이 구획에 남은 할당(같은 주문 포함)과 다른 보류보다 적습니다. 다시 세어도 적으면 주문을 취소해 할당을 줄이거나 보류를 푼 뒤 등록하세요.",
      "EVIDENCE_REF" => "실사 전표 번호는 영문·숫자·_.:- 로 100자까지 입력합니다.",
      "EVIDENCE_SOURCE_CONFLICT" => "이 실사 전표 번호는 다른 내용으로 이미 쓰였습니다. 새 번호로 등록하세요.",
      "EVIDENCE_NO_BASIS" => "재고 기록이 없는 구획입니다.", "EVIDENCE_QTY" => "실사 수량이 장부와 맞지 않습니다. 새 전표 번호로 다시 등록하세요.",
      "EVIDENCE_STATE" => "이 단계에서 처리할 수 없는 실사입니다. 이력에서 상태를 확인하세요.", "EVIDENCE_USED" => "이미 확정에 쓰인 실사입니다.",
      "EVIDENCE_STALE" => "실사 등록 뒤 이 구획의 재고가 움직였습니다. 다시 세어 새 전표 번호로 등록하세요.",
      "EVIDENCE_SCOPE" => "실사 대상과 재고가 맞지 않습니다.", "SELF_APPROVAL" => "본인이 등록한 실사는 승인할 수 없습니다.",
      "MANAGER_REQUIRED" => "승인이 유효하지 않습니다. 승인한 사람은 확정할 수 없고, 승인자의 권한이 회수됐으면 다시 승인받아야 합니다.",
      "REASON" => "취소 사유는 영문 대문자로 시작하고 영문 대문자·숫자·_ 만 쓸 수 있습니다(40자까지).",
      "RETURN_LIMIT" => "피킹 완료 번호가 맞지 않거나 남은 피킹 수량을 넘습니다.",
      "RETURN_DESTINATION" => "되돌릴 곳은 같은 상품·로트의 사용 가능한 저장 구획이어야 합니다.",
      "FAIL_QUARANTINE" => "검수에서 불합격한 수량은 되돌릴 수 없습니다. 불합격 처분을 먼저 하세요.",
      "CANCEL_LIMIT" => "남은 수량보다 많이 취소할 수 없습니다.",
      "RETURN_REQUIRED" => "이미 피킹한 수량이 들어 있습니다. 피킹 되돌림을 먼저 하세요. 검수 불합격이면 처분을 먼저 하세요.",
      "TASK_ASSIGNED" => "피킹지시가 남아 있는 수량입니다. 피킹지시를 먼저 취소하세요.", "TASK_BASIS" => "이 할당의 피킹지시가 아닙니다.",
      "POOL" => "아직 할당하지 않은 예약 수량보다 많이 풀 수 없습니다. 할당한 수량은 할당 해제를 먼저 하세요.",
      "DISPOSITION" => "처분 종류를 고르세요.", "CHECK_BASIS" => "검수 번호와 출고 줄이 맞지 않거나 이미 끝난 검수입니다.",
      "FAIL_LIMIT" => "남은 불합격 수량을 넘거나 남은 불합격이 없습니다.",
      "AMBIGUOUS_ORIGIN" => "여러 저장 구획에서 모은 재고라 되돌릴 구획을 자동으로 정할 수 없습니다. 출고를 멈추고 정상으로 처분한 뒤, 피킹 되돌림에서 구획을 직접 고르세요.",
      "CASE_CLOSED" => "이미 끝났거나 이 출고 줄의 부족 건이 아닙니다.", "ASSIGNEE" => "이 창고·화주에 역할이 있는 사용자만 지정할 수 있습니다.",
      "EVIDENCE_PURPOSE" => "이 처리에 쓸 수 없는 번호입니다."
    ).freeze

    rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, Wms::ServiceError, with: :command_failed

    helper_method :plain_steps, :work_items, :work_note, :work_forms

    def show
      @errors = {}
      @keys = {}
      load_board
    end

    def shortage
      result = Wms::EngineGateway.pick_shortage(engine_input, principal: principal)
      @next_line = case_key(result["hold_id"]) # 다음 일은 그 구획의 실사다
      text = "부족 신고를 마쳤습니다(수량 #{qty(result['short_qty'])}, 보류 번호 #{result['hold_id']}). 이 구획은 실사가 끝날 때까지 쓸 수 없습니다. "
      text += if result["state"] == "REALLOCATED"
                "구획 #{result['slice_id']}에서 대신 할당했습니다(할당 번호 #{result['commitment_id']}). 출고 화면에서 새 피킹지시를 만드세요."
              else
                "대신 할당할 수 있는 구획이 없습니다. 출고 화면에서 다시 예약하거나 주문을 취소하세요."
              end
      text += " 다른 예약이 가용 재고보다 #{qty(result['reservation_deficit'])} 많습니다." if BigDecimal(result["reservation_deficit"].to_s).positive?
      done text
    end

    def count_register
      input = form_input
      id = register_count("SHORTAGE_COUNT", input, "hold_id") { |pair| check_range!(pair, input["hold_id"], input["counted_qty"]) }
      excess = live_count!(id)
      done "실사를 등록했습니다(실사 번호 #{id}). 관리자가 승인하면 확정할 수 있습니다.#{excess_note(excess)}"
    end

    def count_approve
      id = evidence_id!
      replay = -> { Wms::EvidenceReplay.approved_by?(id, principal.user_id) }
      evidence_call("EVIDENCE_APPROVE", Wms::EvidenceScope.evidence_pair(id), replay: replay) { Wms::EvidenceService.approve(principal, id) }
      excess = Wms::ExceptionStatusQuery.count_facts([id]).dig(id, :excess)
      done "실사 번호 #{id} 승인을 마쳤습니다. 작업자가 확정하면 재고에 반영됩니다.#{excess_note(excess)}"
    end

    def count_cancel
      id = evidence_id!
      reason = form_input["reason"]
      replay = -> { Wms::EvidenceReplay.cancelled_by?(id, principal.user_id, reason) }
      evidence_call("EVIDENCE_CANCEL", Wms::EvidenceScope.evidence_pair(id), replay: replay) { Wms::EvidenceService.cancel(principal, id, reason: reason) }
      done "실사 번호 #{id} 취소를 마쳤습니다. 부족 보류나 검수 불합격은 그대로 남습니다."
    end

    # 수량과 보류는 승인받은 실사에서 읽는다. 사용자가 다시 입력하면 승인 내용과 어긋날 수 있을 뿐이다.
    def count_confirm
      result = with_stored_count("SHORTAGE_COUNT") do |stored|
        input = engine_input.merge("hold_id" => stored[:hold_id], "counted_qty" => Wms::Qty.milli_text(stored[:counted_milli]))
        Wms::EngineGateway.shortage_count(input, principal: principal)
      end
      loss = BigDecimal(result["loss_qty"].to_s)
      done "실사를 확정했습니다. 구획 수량 #{qty(result['counted_qty'])}, 감모 #{qty(loss)}. 이 구획을 다시 쓸 수 있습니다."
    end

    def pick_return
      result = Wms::EngineGateway.pick_return(engine_input, principal: principal)
      text = "저장 구획으로 되돌렸습니다(할당 번호 #{result['commitment_id']}). 다시 출고하려면 새 피킹지시를, 그만두려면 주문 취소를 하세요."
      text += " 검수 합격은 되돌린 만큼 무효가 됐습니다." if result["cancelled_checks"].any?
      done text
    end

    def order_cancel
      result = Wms::EngineGateway.outbound_cancel(engine_input, principal: principal)
      done "주문을 취소했습니다(수량 #{qty(result['cancelled_qty'])}). 취소한 수량에 걸려 있던 예약과 할당, 피킹지시도 풀렸습니다."
    end

    def task_cancel
      result = Wms::EngineGateway.pick_task_cancel(engine_input, principal: principal)
      done "피킹지시를 취소했습니다(지시 줄 #{result['task_line_id']}, 수량 #{qty(result['cancelled_qty'])}). 할당은 남아 있습니다. 새 피킹지시를 만들거나 할당을 해제하세요."
    end

    def deallocate
      result = Wms::EngineGateway.stock_deallocate(engine_input, principal: principal)
      done "할당을 해제했습니다(예약 번호 #{result['commitment_id']}). 다른 구획에 다시 할당하거나 예약을 해제하세요."
    end

    def unreserve
      result = Wms::EngineGateway.stock_unreserve(engine_input, principal: principal)
      text = "예약을 해제했습니다. 주문은 그대로 남아 있습니다. 다시 예약하거나 주문을 취소하세요."
      cases = result["reopened_case_ids"]
      text += " 해소했던 부족 건 #{cases.join(', ')}번을 다시 열었습니다." if cases
      done text
    end

    DISPOSED = { "PASS" => "정상으로 처분했습니다. 출고 화면에서 출고를 확정할 수 있습니다.", "DAMAGE" => "파손으로 처분했습니다. 파손 재고 구획 %<slice>s로 옮겼습니다.",
                 "WRONG_PICK" => "오피킹으로 처분했습니다. 저장 구획 %<slice>s로 되돌렸습니다." }.freeze

    # 근거 번호는 검수 번호이고 승인자는 처분한 관리자다 (ADR-DEV-030). 분실은 실사와 승인이 필요하므로 여기서 받지 않는다.
    def dispose
      input = engine_input
      raise BusinessEngine::Error, "DISPOSITION" unless DISPOSED.key?(input["disposition"])

      input["evidence_id"] = input["check_id"] if input["check_id"]
      result = Wms::EngineGateway.check_dispose(input, principal: principal)
      done "#{format(DISPOSED.fetch(result["disposition"]), slice: result["slice_id"])}#{refill_note(result)}"
    end

    def loss_register
      id = register_count("MISSING", form_input, "check_id")
      live_count!(id)
      done "분실 실사를 등록했습니다(실사 번호 #{id}). 관리자가 승인하면 분실 처분을 확정할 수 있습니다."
    end

    def loss_confirm
      lost = nil
      result = with_stored_count("MISSING") do |stored|
        lost = Wms::Qty.milli_text(stored[:book_milli] - stored[:counted_milli])
        input = engine_input.merge(stored.slice(:outbound_line_id, :check_id).stringify_keys).merge("disposition" => "MISSING", "dispose_qty" => lost)
        Wms::EngineGateway.check_dispose(input, principal: principal)
      end
      done "분실로 처분했습니다. 보유 재고가 #{qty(lost)} 줄었습니다.#{refill_note(result)}"
    end

    def assign
      input = engine_input
      check_assignee!(input)
      result = Wms::EngineGateway.shortage_assign(input, principal: principal)
      done "부족 건 #{result['case_id']}의 담당자를 #{input['assignee_id']}번으로 정했습니다."
    end

    private

    def qty(value) = Wms::Qty.short(value)

    def done(message)
      flash[:exceptions_notice] = message
      redirect_to ui_exceptions_path(board_filters.merge("line" => @next_line || posted_line).compact), status: :see_other
    end

    # 폼의 칸만 읽는다. 빈 칸은 보내지 않은 것으로 본다. 형식은 엔진과 서비스가 판정한다.
    def form_input
      STEPS.fetch(action_name)[:fields].each_with_object({}) do |field, input|
        value = params[field[:name]].to_s.strip
        next if value.empty?

        input[field[:name]] = INTEGER_FIELDS.include?(field[:name]) && value.match?(/\A\d{1,12}\z/) ? value.to_i : value
      end
    end

    def engine_input = { "request_key" => params[:request_key].to_s }.merge(form_input)

    def evidence_id!
      id = form_input["evidence_id"]
      raise BusinessEngine::Error, "FIELDS" unless id
      raise BusinessEngine::Error, "ID" unless id.is_a?(Integer)

      id
    end

    def refill_note(result)
      " 주문에서 모자란 수량은 부족 건 #{result['case_id']}로 남았습니다. 다시 예약하거나 주문을 취소하세요." if result["case_id"]
    end

    # 실사 전표 하나를 등록한다. target 은 대상 번호의 칸이다. 블록은 등록 전에 [창고, 화주]로 더 확인할 것이 있을 때 쓴다.
    def register_count(purpose, input, target)
      id, counted = input.values_at(target, "counted_qty")
      raise BusinessEngine::Error, "FIELDS" unless input["source_ref"] && id && counted
      raise BusinessEngine::Error, "ID" unless id.is_a?(Integer)
      raise BusinessEngine::Error, "EVIDENCE_REF" unless SOURCE_REF.match?(input["source_ref"])

      pair = Wms::EvidenceScope.target_pair(purpose, input["hold_id"], input["check_id"]) || raise(ActiveRecord::RecordNotFound)
      yield pair if block_given?
      evidence_call("EVIDENCE_REGISTER", pair) do
        Wms::EvidenceService.register(principal, purpose: purpose, issuer: ISSUER, source_ref: input["source_ref"], counted_qty: counted, target.to_sym => id)
      end
    end

    # 저장된 실사로 엔진 명령을 부른다. 엔진은 형식을 권한보다 먼저 본다.
    # 어떤 사유든 역할이 없는 창고·화주의 번호는 없는 번호로 답한다 (OPEN-02).
    def with_stored_count(purpose)
      stored = BusinessEngine::CountEvidenceStore.fetch(evidence_id!)
      raise ActiveRecord::RecordNotFound unless stored && stored[:purpose_code] == purpose

      begin
        yield stored
      rescue BusinessEngine::Error
        raise if Wms::EvidenceScope.any_role?(principal.user_id, stored.values_at(:warehouse_id, :owner_id))

        raise ActiveRecord::RecordNotFound
      end
    end

    # 엔진은 담당자가 실제 사용자인지 보지 않고, 기록은 고칠 수 없다. 그래서 먼저 확인한다.
    # 권한이 없으면 건너뛰어 엔진이 거절하고 감사하게 한다. 이미 처리한 요청의 재전송도 엔진이 답한다.
    def check_assignee!(input)
      assignee, line = input.values_at("assignee_id", "outbound_line_id")
      return unless assignee.is_a?(Integer) && line.is_a?(Integer)

      pair = Wms::HiddenTarget.pair_of(Wms::HiddenTarget::ORDER, line)
      return unless pair && Wms::Grants.open_for(principal.user_id, *pair, "SHORTAGE_ASSIGN").any?
      return if BusinessEngine::CommandReceipt.exists?(source_system: "WMS", request_key: input["request_key"])

      raise BusinessEngine::Error, "ASSIGNEE" unless Wms::EvidenceScope.any_role?(assignee, pair)
    end

    # 등록과 승인의 완료 안내에, 신고한 부족보다 더 모자란 실사임을 알린다 (ADR-DEV-028).
    def excess_note(excess)
      " 신고한 부족보다 #{qty(excess)} 더 모자랍니다." if excess&.positive?
    end

    # 확정할 수 없는 수량(ADR-DEV-028)이 승인까지 가지 않도록 등록할 때 먼저 알린다. 최종 판정은 확정 때 엔진이 한다.
    # 등록 권한이 없으면 건너뛰어 서비스가 거절하고 감사하게 한다. 이미 끝난 보류와 잘못된 형식은 서비스가 거절한다.
    def check_range!(pair, hold_id, counted)
      return unless Wms::Grants.open_for(principal.user_id, *pair, "EVIDENCE_REGISTER").any?

      hold = Wms::ExceptionStatusQuery.shortage_hold(hold_id, warehouse_id: pair[0], owner_id: pair[1])
      return if hold.nil? || !Api::V1::CountEvidencesController::QUANTITY.match?(counted) || BigDecimal(counted).between?(hold[:min], hold[:max])

      @range = hold[:range]
      raise BusinessEngine::Error, "COUNT_VARIANCE"
    end

    # 같은 전표 번호와 내용으로 다시 등록하면 저장소는 상태와 무관하게 처음 번호를 돌려준다.
    # 취소됐거나 그 뒤 재고가 움직인 실사는 확정할 수 없으므로 성공으로 답하지 않는다.
    def live_count!(id)
      stored = BusinessEngine::CountEvidenceStore.fetch(id)
      raise BusinessEngine::Error, "EVIDENCE_STATE" if stored[:status] == "CANCELLED"

      facts = Wms::ExceptionStatusQuery.count_facts([id])[id]
      raise BusinessEngine::Error, "EVIDENCE_STALE" if facts && facts[:moved]

      facts && facts[:excess]
    end

    # 증빙 API 와 같은 규칙 (P09-03 계약 8.1절, Q6-B): 역할이 하나도 없는 창고·화주의 번호는 없는 번호로 답하고,
    # 같은 사람이 같은 처리를 다시 보내면 성공으로 답한다.
    def evidence_call(action, pair, replay: nil, &block)
      Wms::EngineGateway.with_busy_retry(trace: SecureRandom.uuid, action: action, &block)
    rescue BusinessEngine::Error => e
      raise ActiveRecord::RecordNotFound if e.message == "DENIED" && !Wms::EvidenceScope.any_role?(principal.user_id, pair)
      raise unless e.message == "EVIDENCE_STATE" && replay&.call
    end

    def command_failed(error)
      failure = Wms::ErrorMapper.call(error)
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})") if failure.status >= 500
      message = failure.status >= 500 && failure.code != "BUSY" ? "서버 오류로 처리하지 못했습니다. 관리자에게 알려 주세요." : MESSAGES.fetch(failure.code, "업무 규칙에 맞지 않아 거절됐습니다.")
      message = "취소된 실사의 전표 번호입니다. 새 전표 번호로 등록하세요." if %w[count_register loss_register].include?(action_name) && failure.code == "EVIDENCE_STATE"
      message = "찾은 수량은 남은 불합격 수량보다 적어야 합니다. 모두 찾았으면 분실이 아닙니다." if action_name == "loss_register" && failure.code == "EVIDENCE_QTY"
      range = @range || confirm_range if failure.code == "COUNT_VARIANCE"
      message += " 허용 범위는 #{range}입니다." if range
      @step = action_name
      @errors = { @step => { code: failure.code, message: message } }
      @keys = { @step => params[:request_key].to_s } # E3
      load_board
      render :show, status: failure.status
    end

    # 확정 때 범위를 벗어났으면 실사 뒤 장부가 바뀐 것이다. 지금의 범위를 보여 준다 (ADR-DEV-028).
    def confirm_range
      stored = action_name == "count_confirm" && BusinessEngine::CountEvidenceStore.fetch(evidence_id!)
      stored && Wms::ExceptionStatusQuery.shortage_hold(stored[:hold_id], warehouse_id: stored[:warehouse_id], owner_id: stored[:owner_id])&.fetch(:range)
    end

    # --- 목록과 상세 패널 (Ui::Board) ---
    def board_query = Wms::ExceptionBoardQuery
    def board_route(args) = ui_exceptions_path(args)
    def can_post?(definition) = (@granted ||= {}).fetch(definition[:action]) { |action| @granted[action] = Wms::Grants.any_open?(principal.user_id, action) }
    def plain_steps = STEPS.select { |step, definition| @errors.key?(step) || can_post?(definition) } # 재고 조회 권한이 없을 때

    def in_tab?(row, tab)
      return row[:done] if tab == "done"
      return false if row[:done]

      tab == "all" ? row[:kind] != :undo : row[:kind] == tab.to_sym
    end

    def truncated?(rows) = rows.reject { |row| row[:done] }.group_by { |row| row[:line_id][0] }.any? { |_kind, list| list.size >= board_query::LIMIT }
    def line_param = params[:line].to_s[board_query::KEY]
    def step_open?(step) = @detail[:open].include?(step)
    def default_step = (available_steps - ON_REQUEST).first
    def work_view = @view == "work" ? "ui/exceptions/work" : super

    # 실사의 수량과 등록자·승인자는 실사 증빙 화면과 같은 권한이 있을 때만 보인다.
    def counts_readable?
      return @counts_readable if defined?(@counts_readable)

      @counts_readable = COUNT_READ.any? { |action| Wms::Grants.open_for(principal.user_id, *status_scope, action).any? }
    end

    def load_detail
      super
      return unless @detail && @view == "log" && counts_readable?

      @history = @detail[:counts].map do |c|
        people = ["등록 #{c[:counted_by]}번", ("승인 #{c[:approved_by]}번" if c[:approved_by])]
        { verb: "실사 #{c[:evidence_id]} #{COUNT_STATUS.fetch(c[:status])}", qty: c[:counted], note: ["장부 #{Wms::Qty.short(c[:book])}", "감모 #{Wms::Qty.short(c[:loss])}", *people].compact.join(", ") }
      end + @history
    end

    def panel_title
      { count: "위치 #{place(@detail[:location_id])} 부족 실사", short: "#{@detail[:order_no]} #{@detail[:kind_name]}", fail: "#{@detail[:order_no]} 검수 불합격", undo: @detail[:order_no] }.fetch(@detail[:kind])
    end

    def panel_subtitle
      own = { "c" => ["부족 건 #{@detail[:case_id]}", ("위치 #{place(@detail[:location_id])}" if @detail[:location_id]), ("구획 #{@detail[:slice_id]}" if @detail[:slice_id])],
              "f" => ["검수 #{@detail[:check_id]}"], "o" => [@detail[:party]] }.fetch(@detail[:line_id][0])
      [*own, ("주문 #{@detail[:order_no]}" if @detail[:kind] == :count), "출고 줄 #{@detail[:outbound_line_id]}"].compact.join(" · ")
    end

    def panel_facts
      case @detail[:line_id][0]
      when "c" then [["장부", shown(@detail[:book], @detail[:count])], ["신고한 부족", @detail[:short]], ["센 수량", counted]]
      when "f" then [["피킹", @detail[:picked]], ["합격", @detail[:passed]], ["남은 불합격", @detail[:failed]]]
      else [["지시", @detail[:goal]], ["출고", @detail[:issued]], ["피킹 완료", @detail[:picked_left]]]
      end
    end

    def shown(value, count) = count.nil? || counts_readable? ? value : nil
    def counted(row = @detail) = shown(row.dig(:count, :counted), row[:count])

    def board_columns
      goods = [{ field: :code, header: "상품 코드", type: "text", width: 92, fold: true }, { field: :name, header: "상품", type: "flex" }]
      if @tab == "undo"
        return [{ field: :order, header: "출고 지시", type: "text", width: 110, pinned: true }, { field: :party, header: "납품처", type: "text", width: 96, narrow: true }, *goods,
                { field: :status, header: "상태", type: "status", width: 124 },
                *[[:unreserve, "예약", 66], [:deallocate, "지시 전 할당", 100], [:task_cancel, "남은 피킹지시", 108], [:pick_return, "피킹 완료", 84], [:order_cancel, "취소 가능", 84]].map do |field, header, width|
                  { field: field, header: header, type: "qty", width: width, fold: field != :order_cancel }
                end]
      end

      [{ field: :kind, header: "구분", type: "text", width: 104, pinned: true }, { field: :ref, header: "대상", type: "text", width: 88 }, { field: :order, header: "출고 지시", type: "text", width: 96, fold: true }, *goods,
       { field: :status, header: "상태", type: "status", width: 124 }, { field: :book, header: "장부", type: "count", width: 70, fold: true }, { field: :short, header: "부족·불합격", type: "qty", width: 100 },
       { field: :counted, header: "센 수량", type: "count", width: 82, fold: true }, { field: :loss, header: "감모", type: "count", width: 70, fold: true }, { field: :by, header: "등록자", type: "text", width: 76, fold: true }]
    end

    def board_row(row)
      goods = { order: row[:order_no], code: row[:product_code], name: row[:product_name], status: row[:status][:text] }
      return goods.merge(party: row[:party], **row[:undo].symbolize_keys) if row[:kind] == :undo

      count = row[:count] if counts_readable?
      goods.merge(kind: row[:kind_name], ref: row[:kind] == :count ? "위치 #{place(row[:location_id])}" : row[:ref], book: shown(row[:book], row[:count]), short: row[:short], counted: counted(row), loss: count && count[:loss], by: (count && "#{count[:counted_by]}번"))
    end

    # 패널의 작업 단계. { name:, text:, state: :done|:now|nil, steps: 그 자리의 폼, note:, wait: 할 수 있는 사람이 아닐 때의 안내 }
    def work_items
      case @detail[:line_id][0]
      when "c" then case_items
      when "f" then check_items
      else undo_items
      end
    end

    def item(name, text, state, steps: [], note: nil, wait: nil, link: nil) = { name: name, text: text, state: state, steps: steps, note: note, wait: wait, link: link }
    def number(value) = value && Wms::Qty.short(value)

    def case_items
      d = @detail
      items = [item(d[:reason], number(d[:short]), :done)]
      items += count_items("실사", "count_register", "count_confirm") if d[:hold_id]
      rest = d[:unresolved].positive?
      items << item("부족 해소", rest ? "미해결 #{number(d[:unresolved])}" : "해소됨", rest ? :now : :done, link: (["출고", ui_outbound_path(line: d[:outbound_line_id])] if rest),
                    note: ("출고 화면에서 다시 예약하거나 주문을 취소합니다." if rest))
      items << item("담당자", d[:assignee_id] ? [d[:assignee_name], "(#{d[:assignee_id]})"].compact.join(" ") : "없음", d[:assignee_id] ? :done : nil, steps: ["assign"])
    end

    def check_items
      d = @detail
      items = [item("불합격", number(d[:fail_total]), :done), item("처분", d[:failed].positive? ? "남은 #{number(d[:failed])}" : "처분됨", d[:failed].positive? ? :now : :done, steps: %w[dispose loss_register],
                    wait: "관리자가 처분합니다. 실물이 없으면 작업자가 분실 실사를 등록합니다.")]
      d[:count] ? items + count_items("분실", nil, "loss_confirm") : items
    end

    # 등록, 승인, 확정. 등록한 실사가 여러 건이면 폼 위에서 고른다.
    def count_items(name, register, confirm)
      count = @detail[:count]
      finished = count && !count[:live]
      ended = finished || (register && @detail[:kind] != :count)
      fresh = count && count[:live] && !count[:moved]
      approved = fresh && count[:status] == "APPROVED"
      done = ->(flag, now) { ended || flag ? :done : (:now if now) }
      list = []
      if register
        list << item("#{name} 등록", number(counted), done.(fresh, true), steps: [register], wait: ("작업자가 구획을 세고 등록합니다." unless fresh),
                     note: ("등록 뒤 이 구획의 재고가 움직였습니다. 다시 세어 새 전표 번호로 등록하세요." if count && count[:moved]))
      end
      moved_loss = !register && count && count[:moved]
      list << item("#{name} 승인", nil, done.(approved, fresh || moved_loss), steps: %w[count_approve count_cancel], wait: ("등록한 사람과 다른 관리자가 승인합니다." if fresh && !approved),
                   note: moved_loss ? "등록 뒤 재고나 남은 불합격이 바뀌었습니다. 다시 세어 새 전표 번호로 등록하세요." : (approval_note(chosen_candidate("count_approve")[:count] || count) if fresh && counts_readable?))
      list << item("#{name} 확정", (number(count[:loss]).then { |loss| "감모 #{loss}" } if finished && counts_readable?), done.(false, approved), steps: [confirm], wait: ("작업자가 확정합니다." if approved))
    end

    # 승인하기 전에 무엇을 승인하는지 보여 준다 (ADR-DEV-028).
    def approval_note(count)
      text = "#{count[:check_id] ? '불합격' : '장부'} #{number(count[:book])}, 센 수량 #{number(count[:counted])}. 승인하면 재고를 최대 #{number(count[:loss])}만큼 줄일 수 있습니다."
      count[:excess].positive? ? "#{text} 신고한 부족보다 #{number(count[:excess])} 더 모자랍니다." : text
    end

    def undo_items
      undo, failed = @detail.values_at(:undo, :failed)
      [["예약", "unreserve", %w[unreserve]], ["할당(지시 전)", "deallocate", %w[deallocate]], ["남은 피킹지시", "shortage", %w[shortage task_cancel]], ["피킹 완료", "pick_return", %w[pick_return]],
       ["주문 취소 가능", "order_cancel", %w[order_cancel]]].map do |name, key, steps|
        qty = undo[key]
        blocked = key == "pick_return" && failed.positive?
        note = if blocked then "불합격 #{number(failed)}은 처분한 뒤에 되돌릴 수 있습니다."
               elsif key == "pick_return" && qty.positive? && @detail[:returns].empty? then "되돌릴 수 있는 저장 구획이 없습니다. 실사 중인 구획은 실사를 확정한 뒤에 쓸 수 있습니다."
               end
        item(name, number(qty), (:now if qty.positive?), steps: steps, note: note, link: (["불합격", ui_exceptions_path(tab: "fail")] if blocked))
      end
    end

    def work_forms(item) = item[:steps] & available_steps
    def work_note = ("이 줄에서 할 일이 없습니다." if @detail[:open].empty?)

    def candidates(step)
      case step
      when "count_approve", "count_confirm", "loss_confirm"
        wanted = step == "count_approve" ? "PENDING" : "APPROVED"
        count_candidates { |c| !c[:moved] && c[:status] == wanted }
      when "count_cancel" then count_candidates { true }
      when "shortage", "task_cancel" then @detail[:tasks].map { |t| t.merge(pick: t[:task_line_id], label: t[:task_no]) }
      when "deallocate"
        claims("ALLOCATED").map { |c| c.merge(pick: c[:commitment_id], label: "위치 #{place(c[:location_id])} 구획 #{c[:slice_id]}", open_qty: c[:open_qty] - c[:tasked]) }.select { |c| c[:open_qty].positive? }
      when "pick_return" then claims("PICKED").map { |c| c.merge(pick: c[:commitment_id], label: "피킹 #{c[:commitment_id]}", open_qty: c[:open_qty] - c[:failed]) }.select { |c| c[:open_qty].positive? }
      else []
      end
    end

    def claims(stage) = Array(@detail[:claims]).select { |c| c[:stage] == stage }

    def count_candidates
      @detail[:counts].select { |c| c[:live] && yield(c) }.map { |c| { pick: c[:evidence_id], evidence_id: c[:evidence_id], label: "실사 #{c[:evidence_id]}", count: c } }
    end

    # 거절된 뒤에는 보낸 번호가 가리키는 대상을 그대로 고른다.
    def chosen_candidate(step)
      posted = params[CANDIDATE_FIELDS[step]] if CANDIDATE_FIELDS[step] && @step == step
      wanted = (posted || params[:pick]).to_s
      list = candidates(step)
      list.find { |c| c[:pick].to_s == wanted } || (posted ? {} : list.first) || {}
    end

    def panel_values(step, chosen)
      d = @detail
      common = { "effective_date" => Wms::BusinessDay.current, "outbound_line_id" => d[:outbound_line_id] }
      case step
      when "shortage" then common.merge("task_line_id" => chosen[:task_line_id], "short_qty" => plain(chosen[:open_qty]))
      when "task_cancel" then common.merge("task_line_id" => chosen[:task_line_id], "cancel_qty" => plain(chosen[:open_qty]))
      when "deallocate" then common.merge("commitment_id" => chosen[:commitment_id], "release_qty" => plain(chosen[:open_qty]))
      when "unreserve" then common.merge("release_qty" => plain(d.dig(:undo, "unreserve")))
      when "pick_return" then common.merge("commitment_id" => chosen[:commitment_id], "slice_id" => return_slices(chosen).first&.fetch(:slice_id), "return_qty" => plain(chosen[:open_qty]))
      when "order_cancel" then common.merge("cancel_qty" => plain(d.dig(:undo, "order_cancel")))
      when "count_register" then { "hold_id" => d[:hold_id] }
      when "loss_register" then { "check_id" => d[:check_id] }
      when "dispose" then common.merge("check_id" => d[:check_id], "dispose_qty" => plain(d[:failed]))
      when "assign" then common.merge("case_id" => d[:case_id])
      else common.merge("evidence_id" => chosen[:evidence_id], "reason" => "RECOUNT")
      end
    end

    def return_slices(chosen) = @detail[:returns].to_h.fetch(chosen[:commitment_id], [])

    def field_options(field, value)
      options = if field[:name] == "assignee_id" then can_post?(STEPS["assign"]) ? assignees.map { |user| ["#{user[:subject]} (#{user[:user_id]})", user[:user_id].to_s] } : []
                else return_slices(chosen_candidate("pick_return")).map { |s| ["위치 #{place(s[:location_id])} · 구획 #{s[:slice_id]}", s[:slice_id].to_s] }
                end
      value.present? && options.none? { |_label, id| id == value.to_s } ? options + [[value.to_s, value.to_s]] : options
    end

    def assignees = @assignees ||= Wms::ExceptionStatusQuery.assignees(**pair)
    def hidden_field?(field, value) = super && value.present?
    def step_fields(definition) = definition[:fields]
    def hint_for(field) = field[:name] == "counted_qty" && @detail&.dig(:range) ? "#{field[:hint]}. #{number(@detail[:range][:min])}부터 #{number(@detail[:range][:max])}까지" : field[:hint]

    def panel_form(step)
      form = super
      form[:fields].each do |field| # 고정 목록. 거절된 폼의 다른 값도 남긴다
        list = STEPS[step][:fields].find { |f| f[:name] == field[:name] }[:options] or next
        field[:options] = field[:value].present? && list.none? { |_label, code| code == field[:value] } ? list + [[field[:value]] * 2] : list
      end
      loss = chosen_candidate(step).dig(:count, :loss) if step == "count_approve" && counts_readable?
      form.merge(title: STEPS[step][:title], submit: loss&.positive? ? "감모 #{number(loss)} 승인" : STEPS[step][:submit], danger: DANGER.include?(step))
    end

    # 명령에 쓴 번호가 가리키는 줄. 이 창고·화주의 것인지는 상세를 읽을 때 확인한다.
    def posted_line
      id = ->(name) { params[name].to_s.strip[/\A\d{1,12}\z/]&.to_i }
      case action_name
      when "count_register" then id.("hold_id") && case_key(id.("hold_id"))
      when "dispose", "loss_register" then id.("check_id") && "f#{id.("check_id")}"
      when "assign" then id.("case_id") && "c#{id.("case_id")}"
      when "count_approve", "count_cancel", "count_confirm", "loss_confirm"
        stored = id.("evidence_id") && BusinessEngine::CountEvidenceStore.fetch(id.("evidence_id"))
        stored && (stored[:check_id] ? "f#{stored[:check_id]}" : case_key(stored[:hold_id]))
      else id.("outbound_line_id") && "o#{id.("outbound_line_id")}"
      end
    end

    def case_key(hold_id) = Wms::ExceptionBoardQuery.case_of_hold(hold_id)&.then { |id| "c#{id}" }

    # 재고 조회 권한이 없거나 줄을 찾지 못한 거절에서 번호를 직접 입력하는 폼.
    def form_for_step(step)
      definition = STEPS.fetch(step)
      failed = @errors.key?(step)
      fields = definition[:fields].map do |f|
        default = f[:name] == "effective_date" ? Wms::BusinessDay.current : f[:default]
        { name: f[:name], label: f[:label], options: f[:options], hint: f[:hint], value: failed ? params[f[:name]] : default }
      end
      { id: "exceptions_#{step}", title: definition[:title], action: public_send("ui_exceptions_#{step}_path"), submit: definition[:submit],
        request_key: @keys[step] || SecureRandom.uuid, fields: fields, error: @errors[step] }
    end
  end
end
