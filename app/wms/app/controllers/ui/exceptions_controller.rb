module Ui
  # 예외 처리 화면 (ADR-DEV-027): 피킹 부족 신고, 실사 등록·승인·취소·확정, 피킹 되돌림, 주문 취소.
  # 폼마다 고정 경로 하나가 명령 하나를 부른다. 재고 명령은 Wms::EngineGateway, 실사 증빙은 Wms::EvidenceService 를 쓰므로
  # API 와 같은 권한 정책, 감사, 엔진 검사를 거친다.
  #
  # E1: 아래 fields 만 폼에서 읽는다. 실사자·승인자·업무일은 서버가 정하고, 실사 확정의 보류 번호와 수량은 저장된 실사에서 읽는다.
  # E2: 여기서 트랜잭션을 열지 않는다. E3: request_key 는 폼과 함께 발급하고 거절되면 유지한다. E4: 오류는 ErrorMapper 로 바꾼다.
  # 되돌릴 수 없는 일이 섞여 있어, 다른 화면과 달리 번호를 미리 채우지 않는다. 표에서 번호를 누른 줄만 채운다.
  class ExceptionsController < BaseController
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
        fields: [{ name: "evidence_id", label: "실사 번호", hint: "승인하면 표의 감모 수량까지 재고를 줄일 수 있습니다. 감모와 신고 초과를 먼저 확인하세요." }]
      },
      "count_cancel" => {
        title: "실사 취소", action: "EVIDENCE_CANCEL", submit: "실사 취소",
        fields: [{ name: "evidence_id", label: "실사 번호" }, { name: "reason", label: "취소 사유", default: "RECOUNT", hint: "영문 대문자·숫자·_" }]
      },
      "count_confirm" => {
        title: "실사 확정", action: "SHORTAGE_COUNT", submit: "실사 확정",
        fields: [{ name: "source_id", label: "확정 전표 번호" }, DATE,
                 { name: "evidence_id", label: "승인된 실사 번호", hint: "센 수량으로 재고를 맞추고 부족 보류를 끝냅니다." }]
      },
      "pick_return" => {
        title: "피킹 되돌림", action: "PICK_RETURN", submit: "되돌리기",
        fields: [{ name: "source_id", label: "되돌림 전표 번호" }, DATE, { name: "commitment_id", label: "피킹 완료 번호" },
                 { name: "outbound_line_id", label: "출고 줄 번호" }, { name: "slice_id", label: "되돌릴 저장 구획" }, { name: "return_qty", label: "되돌릴 수량" }]
      },
      "order_cancel" => {
        title: "주문 취소", action: "OUTBOUND_CANCEL", submit: "주문 취소",
        fields: [{ name: "source_id", label: "취소 전표 번호" }, DATE, { name: "outbound_line_id", label: "출고 줄 번호" },
                 { name: "cancel_qty", label: "취소 수량", hint: "취소는 되돌릴 수 없습니다. 피킹한 수량은 먼저 되돌려야 합니다." }]
      }
    }.freeze
    INTEGER_FIELDS = %w[outbound_line_id task_line_id hold_id evidence_id commitment_id slice_id].freeze
    # 표의 번호를 누르면 그 줄의 값으로 채우는 칸: 폼 => [표, 줄을 고르는 열, { 칸 => 열 }].
    PICK = {
      "shortage" => [:pick_rows, :task_line_id, { "task_line_id" => :task_line_id, "outbound_line_id" => :outbound_line_id, "short_qty" => :open_qty }],
      "count_register" => [:hold_rows, :hold_id, { "hold_id" => :hold_id }],
      "count_approve" => [:count_rows, :evidence_id, { "evidence_id" => :evidence_id }],
      "count_cancel" => [:count_rows, :evidence_id, { "evidence_id" => :evidence_id }],
      "count_confirm" => [:count_rows, :evidence_id, { "evidence_id" => :evidence_id }],
      "pick_return" => [:picked_rows, :commitment_id, { "commitment_id" => :commitment_id, "outbound_line_id" => :outbound_line_id, "slice_id" => :return_slice_id, "return_qty" => :open_qty }],
      "order_cancel" => [:order_rows, :outbound_line_id, { "outbound_line_id" => :outbound_line_id, "cancel_qty" => :cancellable_qty }]
    }.freeze
    ISSUER = "WMS-UI".freeze # 이 화면에서 등록한 실사 전표의 발행처. 전표 번호는 창고·화주와 무관하게 한 번만 쓴다 (ADR-DEV-016)
    SOURCE_REF = Api::V1::CountEvidencesController::SOURCE_REF
    COUNT_STATUS = { "PENDING" => "승인 대기", "APPROVED" => "승인됨", "CANCELLED" => "취소됨", "CONSUMED" => "확정됨" }.freeze
    COUNT_READ = %w[EVIDENCE_REGISTER EVIDENCE_APPROVE EVIDENCE_CANCEL AUDIT_READ].freeze # 실사 증빙 화면과 같은 조회 권한

    MESSAGES = Ui::InboundController::MESSAGES.merge(
      "ORDER_CLOSED" => "이미 끝났거나 취소된 출고 지시입니다.",
      "COUNT_REQUIRED" => "실사를 기다리는 구획입니다. 실사를 확정한 뒤 다시 하세요.",
      "SHORT_BASIS" => "출고 줄과 피킹지시 줄이 맞지 않거나, 부족 수량이 지시 줄의 남은 수량과 다릅니다. 찾은 만큼 먼저 피킹하고 나머지 전부를 신고하세요.",
      "CLAIM_LIMIT" => "출고 줄과 피킹지시 줄이 맞지 않거나 할당 수량을 넘습니다.", "TASK_STATUS" => "이미 끝난 피킹지시입니다.",
      "NOT_OPEN_SHORTAGE" => "실사를 기다리는 부족 보류가 아닙니다.", "COUNT_VARIANCE" => "허용 범위를 벗어난 수량입니다. 장부보다 많거나, 이 구획에 남은 할당(같은 주문 포함)과 다른 보류보다 적습니다. 다시 세어도 적으면 주문을 취소해 할당을 줄이거나 보류를 푼 뒤 등록하세요.",
      "EVIDENCE_REF" => "실사 전표 번호는 영문·숫자·_.:- 로 100자까지 입력합니다.",
      "EVIDENCE_SOURCE_CONFLICT" => "이 실사 전표 번호는 다른 내용으로 이미 쓰였습니다. 새 번호로 등록하세요.",
      "EVIDENCE_NO_BASIS" => "재고 기록이 없는 구획입니다.", "EVIDENCE_QTY" => "실사 수량이 장부와 맞지 않습니다. 새 전표 번호로 다시 등록하세요.",
      "EVIDENCE_STATE" => "이 단계에서 처리할 수 없는 실사입니다. 표의 상태를 확인하세요.", "EVIDENCE_USED" => "이미 확정에 쓰인 실사입니다.",
      "EVIDENCE_STALE" => "실사 등록 뒤 이 구획의 재고가 움직였습니다. 다시 세어 새 전표 번호로 등록하세요.",
      "EVIDENCE_SCOPE" => "실사 대상과 재고가 맞지 않습니다.", "SELF_APPROVAL" => "본인이 등록한 실사는 승인할 수 없습니다.",
      "MANAGER_REQUIRED" => "승인이 유효하지 않습니다. 승인한 사람은 확정할 수 없고, 승인자의 권한이 회수됐으면 다시 승인받아야 합니다.",
      "REASON" => "취소 사유는 영문 대문자로 시작하고 영문 대문자·숫자·_ 만 쓸 수 있습니다(40자까지).",
      "RETURN_LIMIT" => "피킹 완료 번호가 맞지 않거나 남은 피킹 수량을 넘습니다.",
      "RETURN_DESTINATION" => "되돌릴 곳은 같은 상품·로트의 사용 가능한 저장 구획이어야 합니다.",
      "FAIL_QUARANTINE" => "검수에서 불합격한 수량은 되돌릴 수 없습니다.",
      "CANCEL_LIMIT" => "아직 출고하지 않은 수량보다 많이 취소할 수 없습니다.",
      "RETURN_REQUIRED" => "이미 피킹한 수량이 들어 있습니다. 피킹 되돌림을 먼저 하세요."
    ).freeze

    rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, Wms::ServiceError, with: :command_failed

    def show
      @errors = {}
      load_page
    end

    def shortage
      result = Wms::EngineGateway.pick_shortage(engine_input, principal: principal)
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
      hold_id, counted = input.values_at("hold_id", "counted_qty")
      raise BusinessEngine::Error, "FIELDS" unless input["source_ref"] && hold_id && counted
      raise BusinessEngine::Error, "ID" unless hold_id.is_a?(Integer)
      raise BusinessEngine::Error, "EVIDENCE_REF" unless SOURCE_REF.match?(input["source_ref"])

      pair = Wms::EvidenceScope.target_pair("SHORTAGE_COUNT", hold_id, nil) || raise(ActiveRecord::RecordNotFound)
      check_range!(pair, hold_id, counted)
      id = evidence_call("EVIDENCE_REGISTER", pair) do
        Wms::EvidenceService.register(principal, purpose: "SHORTAGE_COUNT", issuer: ISSUER, source_ref: input["source_ref"], counted_qty: counted, hold_id: hold_id)
      end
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
      done "실사 번호 #{id} 취소를 마쳤습니다. 부족 보류는 그대로 남습니다."
    end

    # 수량과 보류는 승인받은 실사에서 읽는다. 사용자가 다시 입력하면 승인 내용과 어긋날 수 있을 뿐이다.
    def count_confirm
      stored = BusinessEngine::CountEvidenceStore.fetch(evidence_id!)
      raise ActiveRecord::RecordNotFound unless stored && stored[:purpose_code] == "SHORTAGE_COUNT"

      input = engine_input.merge("hold_id" => stored[:hold_id], "counted_qty" => Wms::Qty.milli_text(stored[:counted_milli]))
      result = begin
        Wms::EngineGateway.shortage_count(input, principal: principal)
      rescue BusinessEngine::Error
        # 엔진은 형식을 권한보다 먼저 본다. 어떤 사유든 역할이 없는 창고·화주의 번호는 없는 번호로 답한다 (OPEN-02).
        raise if Wms::EvidenceScope.any_role?(principal.user_id, stored.values_at(:warehouse_id, :owner_id))

        raise ActiveRecord::RecordNotFound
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

    private

    # MVP 범위 (ADR-DEV-024): 창고 1, 화주 1. 표는 STOCK_READ 가 있을 때만 읽는다.
    STATUS_SCOPE = [1, 1].freeze

    def qty(value) = Wms::Qty.text(value)

    def done(message)
      flash[:exceptions_notice] = message
      redirect_to ui_exceptions_path, status: :see_other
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
      message = "취소된 실사의 전표 번호입니다. 새 전표 번호로 등록하세요." if action_name == "count_register" && failure.code == "EVIDENCE_STATE"
      range = @range || confirm_range if failure.code == "COUNT_VARIANCE"
      message += " 허용 범위는 #{range}입니다." if range
      @errors = { action_name => { code: failure.code, message: message } }
      load_page
      render :show, status: failure.status
    end

    # 확정 때 범위를 벗어났으면 실사 뒤 장부가 바뀐 것이다. 지금의 범위를 보여 준다 (ADR-DEV-028).
    def confirm_range
      stored = action_name == "count_confirm" && BusinessEngine::CountEvidenceStore.fetch(evidence_id!)
      stored && Wms::ExceptionStatusQuery.shortage_hold(stored[:hold_id], warehouse_id: stored[:warehouse_id], owner_id: stored[:owner_id])&.fetch(:range)
    end

    def load_page
      @steps = STEPS.keys.select { |step| @errors.key?(step) || Wms::Grants.any_open?(principal.user_id, STEPS[step][:action]) }
      wh, owner = STATUS_SCOPE
      return unless Wms::Grants.open_for(principal.user_id, wh, owner, "STOCK_READ").any?

      scope = { warehouse_id: wh, owner_id: owner }
      @pick_rows = linked(Wms::ExceptionStatusQuery.pick_lines(**scope), :task_line_id, "shortage")
      @hold_rows = linked(Wms::ExceptionStatusQuery.shortage_holds(**scope), :hold_id, "holds")
      @picked_rows = linked(Wms::ExceptionStatusQuery.picked(**scope), :commitment_id, "return")
      @order_rows = linked(Wms::ExceptionStatusQuery.orders(**scope), :outbound_line_id, "orders")
      return unless COUNT_READ.any? { |action| Wms::Grants.open_for(principal.user_id, wh, owner, action).any? }

      rows = Wms::EvidenceListQuery.call(**scope, purpose_code: "SHORTAGE_COUNT", limit: Wms::ExceptionStatusQuery::DEFAULT_LIMIT)[:evidences]
      facts = Wms::ExceptionStatusQuery.count_facts(rows.map { |row| row[:evidence_id] })
      live, ended = rows.map { |row| row.merge(excess_qty: qty(facts.dig(row[:evidence_id], :excess) || 0), loss_qty: qty(BigDecimal(row[:book_qty]) - BigDecimal(row[:counted_qty])), status_name: COUNT_STATUS.fetch(row[:status])) }
                        .partition { |row| %w[PENDING APPROVED].include?(row[:status]) }
      live = live.map { |row| facts.dig(row[:evidence_id], :moved) ? row.merge(status_name: "다시 세기 필요") : row }
      @count_rows = (linked(live, :evidence_id, "counts") + ended).sort_by { |row| -row[:evidence_id] }
    end

    # 표의 번호를 누르면 같은 화면이 그 번호를 고른 채로 열린다. 읽기만 하며, 그 번호를 쓰는 폼이 없는 사용자에게는 링크를 주지 않는다.
    def linked(rows, key, section)
      return rows unless PICK.any? { |step, (_table, column, _fields)| column == key && @steps.include?(step) }

      rows.map { |row| row.merge(pick_path: ui_exceptions_path(key => row[key], anchor: "exceptions_#{section}_section")) }
    end

    def picked_row(step)
      table, key, = PICK.fetch(step)
      return unless request.get? && params[key].present?

      instance_variable_get("@#{table}")&.find { |r| r[:pick_path] && r[key].to_s == params[key].to_s }
    end

    # 승인하기 전에 무엇을 승인하는지 칸 옆에 보여 준다 (ADR-DEV-028).
    def approval_hint(row)
      hint = "장부 #{row[:book_qty]}, 센 수량 #{row[:counted_qty]}. 승인하면 재고를 #{row[:loss_qty]}까지 줄일 수 있습니다."
      row[:excess_qty] == "0.000" ? hint : "#{hint} 신고한 부족보다 #{row[:excess_qty]} 더 모자랍니다."
    end

    def picked_values(step)
      row = picked_row(step)
      fields = PICK.fetch(step).last
      row ? fields.transform_values { |column| row[column].to_s unless row[column].to_s == "0.000" } : {} # 0은 처리할 수량이 없다는 뜻이다
    end

    helper_method :form_for_step

    def form_for_step(step)
      definition = STEPS.fetch(step)
      failed = @errors.key?(step)
      values = failed ? {} : picked_values(step)
      approving = step == "count_approve" && !failed && picked_row(step)
      fields = definition[:fields].map do |f|
        default = f[:name] == "effective_date" ? Wms::BusinessDay.current : f[:default]
        { name: f[:name], label: f[:label], hint: approving ? approval_hint(approving) : f[:hint], value: failed ? params[f[:name]] : values[f[:name]] || default }
      end
      { id: "exceptions_#{step}", title: definition[:title], action: public_send("ui_exceptions_#{step}_path"), submit: definition[:submit],
        request_key: failed ? params[:request_key].to_s : SecureRandom.uuid, fields: fields, error: @errors[step] }
    end
  end
end
