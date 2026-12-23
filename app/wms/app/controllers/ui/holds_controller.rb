module Ui
  # MVP S4 (ADR-DEV-024): hold screen, EX-007 STEP 16 and 20. Two forms, each posting to its own fixed path that names one
  # engine command (no route or parameter picks the command). Same method as the outbound screen: the screen calls
  # Wms::EngineGateway directly with the dev login principal (channel UI), so the same ExecutionPolicy, audit rows and
  # engine checks apply as on the API.
  #
  # E1: only the fields listed below are read from the form; authorize, business_day and approval come from the server.
  # E2: no transaction here; the gateway runs the engine outside any.
  # E3: request_key is issued with the form, kept on a failed submit and renewed after a success.
  # E4: failures are turned into a code and a message through Wms::ErrorMapper.
  # The hold reason is typed by the user (default RECALL_REVIEW). The screen keeps no list of reasons: the engine refuses
  # PICK_SHORTAGE (RESERVED_REASON) and a malformed reason (HOLD_REASON).
  class HoldsController < BaseController
    STEPS = {
      "hold" => {
        title: "1. 재고 보류", gateway: :stock_hold,
        fields: [{ name: "source_id", label: "보류 전표 번호" }, { name: "effective_date", label: "적용일", day: true },
                 { name: "slice_id", label: "보류할 구획 번호", slice: true }, { name: "hold_qty", label: "보류 수량" },
                 { name: "hold_reason", label: "보류 사유", default: "RECALL_REVIEW" }],
        labels: { "hold_id" => "보류 번호" }
      },
      "release" => {
        title: "2. 보류 해제", gateway: :release_hold,
        fields: [{ name: "source_id", label: "해제 전표 번호" }, { name: "effective_date", label: "적용일", day: true },
                 { name: "hold_id", label: "해제할 보류 번호", fill: "hold_id" }],
        labels: { "hold_id" => "해제한 보류 번호" }
      }
    }.freeze
    INTEGER_FIELDS = %w[slice_id hold_id].freeze
    # After a success, a value of the result fills the matching field of the next form: step => [[result key, remembered name]].
    PREFILL = { "hold" => [["hold_id", "hold_id"]] }.freeze
    SESSION_KEY = "mvp_holds_prefill".freeze

    MESSAGES = Ui::InboundController::MESSAGES.merge(
      "HOLD_REASON" => "보류 사유는 영문 대문자로 시작하고 영문 대문자·숫자·_ 만 쓸 수 있습니다(40자까지).",
      "RESERVED_REASON" => "이 사유(PICK_SHORTAGE)는 시스템 전용이라 직접 보류할 수 없습니다.",
      "AVAILABLE" => "가용 재고가 부족합니다.", "FREE_QTY" => "이 구획의 빈 수량이 부족합니다(보유 - 할당 - 보류).",
      "COUNT_REQUIRED" => "실사가 끝날 때까지 쓸 수 없는 구획이거나 실사로만 해제할 수 있는 보류입니다(예외 처리 화면).",
      "ALREADY_RELEASED" => "이미 해제된 보류입니다.", "RELEASE_DATE" => "해제 적용일이 보류 적용일보다 빠릅니다.",
      "HOLD_LOCATION" => "저장 위치의 사용 가능 구획만 보류할 수 있습니다.", "RANGE" => "번호가 범위를 벗어났습니다."
    ).freeze
    LABELS = { "business_day" => "업무일", "event_id" => "사건" }.freeze

    rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, Wms::ServiceError, with: :command_failed

    def show
      @errors = {}
      @keys = {}
      load_page
    end

    STEPS.each_key do |step|
      define_method(step) { run(step) }
    end

    private

    def run(step)
      @step = step
      definition = STEPS.fetch(step)
      result = Wms::EngineGateway.public_send(definition[:gateway], command_input(definition), principal: principal)
      remember_prefill(step, result)
      flash[:holds_notice] = notice_for(definition, result)
      redirect_to ui_holds_path, status: :see_other
    end

    def command_input(definition)
      input = { "request_key" => params[:request_key].to_s }
      definition[:fields].each { |f| put(input, f[:name]) }
      input
    end

    # Blank means "not given"; the engine decides whether the field is required.
    def put(target, name)
      value = params[name].to_s.strip
      return if value.empty?

      target[name] = INTEGER_FIELDS.include?(name) && value.match?(/\A\d{1,12}\z/) ? value.to_i : value
    end

    def remember_prefill(step, result)
      data = result.is_a?(Hash) ? result.stringify_keys : {}
      found = {}
      PREFILL.fetch(step, []).each { |key, name| found[name] = data[key].to_s if data[key] }
      session[SESSION_KEY] = (session[SESSION_KEY] || {}).merge(found) unless found.empty?
    end

    def notice_for(definition, result)
      labels = LABELS.merge(definition.fetch(:labels, {}))
      parts = result.to_h.stringify_keys.except("scenario", "version", "lines").map { |key, value| "#{labels.fetch(key.to_s, key.to_s)} #{Array(value).join(', ')}" }
      "#{definition[:title]} 완료 · #{parts.join(' · ')}"
    end

    def command_failed(error)
      failure = Wms::ErrorMapper.call(error)
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})") if failure.status >= 500
      message = failure.status >= 500 && failure.code != "BUSY" ? "서버 오류로 처리하지 못했습니다. 관리자에게 알려 주세요." : MESSAGES.fetch(failure.code, "업무 규칙에 맞지 않아 거절됐습니다.")
      @errors = { @step => { code: failure.code, message: message } }
      @keys = { @step => params[:request_key].to_s } # E3: the same key on the next try
      load_page
      render :show, status: failure.status
    end

    helper_method :form_for_step, :slice_rows, :hold_rows, :status_scope

    # MVP scope (ADR-DEV-024): warehouse 1, owner 1. The tables need STOCK_READ on that pair; without it nothing is
    # read (nothing to refuse, so no audit row) and nothing is prefilled from stock.
    STATUS_SCOPE = [1, 1].freeze

    attr_reader :slice_rows, :hold_rows

    def status_scope = STATUS_SCOPE

    def load_page
      wh, owner = STATUS_SCOPE
      return unless Wms::Grants.open_for(principal.user_id, wh, owner, "STOCK_READ").any?

      @slice_rows = Wms::HoldStatusQuery.slices(warehouse_id: wh, owner_id: owner)
      @hold_rows = Wms::HoldStatusQuery.open_holds(warehouse_id: wh, owner_id: owner)
    end

    def hint_for(field)
      return unless field[:slice] && slice_rows&.any?

      "저장 구획: #{slice_rows.map { |r| r[:slice_id] }.join(', ')}"
    end

    def default_for(field, prefill)
      return Wms::BusinessDay.current if field[:day]

      remembered = field[:fill] && prefill[field[:fill]]
      return remembered if remembered

      stocked = field[:slice] ? slice_rows&.first&.fetch(:slice_id)&.to_s : nil
      stocked || field[:default]
    end

    def form_for_step(step)
      definition = STEPS.fetch(step)
      failed = @errors.key?(step)
      prefill = session[SESSION_KEY] || {}
      fields = definition[:fields].map do |f|
        { name: f[:name], label: f[:label], required: true, hint: hint_for(f), value: failed ? params[f[:name]] : default_for(f, prefill) }
      end
      { id: "holds_#{step}", title: definition[:title], action: public_send("ui_holds_#{step}_path"),
        request_key: @keys[step] || SecureRandom.uuid, fields: fields, error: @errors[step] }
    end
  end
end
