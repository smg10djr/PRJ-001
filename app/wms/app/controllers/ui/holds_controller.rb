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
  # The hold reason is chosen by name (U-06, Wms::HoldReasons); the engine keeps the code. The engine refuses
  # PICK_SHORTAGE (RESERVED_REASON) and a malformed reason (HOLD_REASON).
  class HoldsController < BaseController
    include Board

    STEPS = {
      "hold" => {
        title: "1. 재고 보류", gateway: :stock_hold,
        fields: [{ name: "source_id", label: "보류 전표 번호" }, { name: "effective_date", label: "적용일", day: true },
                 { name: "slice_id", label: "보류할 구획 번호", slice: true }, { name: "hold_qty", label: "보류 수량" },
                 { name: "hold_reason", label: "보류 사유", listed: true }],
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
    LABELS = { "business_day" => "업무일" }.freeze

    rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, Wms::ServiceError, with: :command_failed

    # UI-DESIGN-06: the list has the open holds only, so there is one tab. A hold is made in the register dialog and
    # released in the panel of its line.
    TABS = { "all" => "전체" }.freeze
    VERBS = { "release" => "보류 해제" }.freeze
    NEW_STEPS = %w[hold].freeze
    SEARCH = "보류 전표, 위치, 상품".freeze # what the search box looks in
    FILTERS = [{ name: "doc", label: "보류 전표" }, { name: "location", label: "위치" }, { name: "product", label: "상품", lookup: :products }].freeze
    # Values the panel takes from the selected line; the user does not type them.
    HIDDEN_FIELDS = %w[hold_id].freeze
    SLICE_LIMIT = 200

    def show
      @errors = {}
      @keys = {}
      load_board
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
      flash[:holds_notice] = notice_for(step, result)
      redirect_to ui_holds_path(board_filters.merge("line" => line_after(result)).compact), status: :see_other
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

    def command_failed(error)
      failure = Wms::ErrorMapper.call(error)
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})") if failure.status >= 500
      message = failure.status >= 500 && failure.code != "BUSY" ? "서버 오류로 처리하지 못했습니다. 관리자에게 알려 주세요." : MESSAGES.fetch(failure.code, "업무 규칙에 맞지 않아 거절됐습니다.")
      @errors = { @step => { code: failure.code, message: message } }
      @keys = { @step => params[:request_key].to_s } # E3: the same key on the next try
      load_board
      render :show, status: failure.status
    end

    # The hold the command was about, so the screen opens it: the new one after a hold, the posted one after a release.
    def line_after(result) = result.to_h.stringify_keys["hold_id"] || posted_line

    def posted_line = params[:hold_id].to_s.strip[/\A\d{1,12}\z/]

    # MVP scope (ADR-DEV-024): the list and the panel are in Ui::Board.
    def filter_fields = @filter_fields ||= FILTERS + [{ name: "reason", label: "사유", options: reasons.merge(Wms::HoldReasons::SYSTEM) }]
    def reasons = @reasons ||= Wms::HoldReasons.all
    def reason_name(code) = Wms::HoldReasons.name(code, reasons)
    def board_query = Wms::HoldBoardQuery
    def board_route(args) = ui_holds_path(args)
    def panel_title = @detail[:doc]
    def panel_subtitle = ["위치 #{place(@detail[:location_id])}", "구획 #{@detail[:slice_id]}", "사유 #{reason_name(@detail[:reason])}"].join(" · ")
    def panel_facts = [["보류", @detail[:qty]], ["구획 보유", @detail[:on_hand]]]

    def board_columns
      [{ field: :doc, header: "보류 전표", type: "text", width: 130, pinned: true }, { field: :location, header: "위치", type: "text", width: 80, fold: true },
       { field: :code, header: "상품 코드", type: "text", width: 96, fold: true }, { field: :name, header: "상품", type: "flex" },
       { field: :status, header: "상태", type: "status", width: 100 }, { field: :qty, header: "보류 수량", type: "qty", width: 96 },
       { field: :reason, header: "사유", type: "text", width: 170, narrow: true, grow: true }, { field: :date, header: "적용일", type: "text", width: 108, fold: true }]
    end

    def board_row(row)
      { doc: row[:doc], location: place(row[:location_id]), code: row[:product_code], name: row[:product_name], status: row[:status][:text],
        qty: row[:qty], reason: reason_name(row[:reason]), date: row[:date]&.to_s }
    end

    def step_fields(definition) = definition[:fields]
    def step_open?(step) = @detail[:open].include?(step)

    def work_steps
      released = @detail[:done] ? @detail[:qty] : BigDecimal(0)
      [{ key: "hold", name: "보류", done: @detail[:qty], goal: @detail[:qty], full: true },
       { key: "release", name: "해제", done: released, goal: @detail[:qty] }]
    end

    def candidates(_step) = []
    def panel_values(_step, _chosen) = { "effective_date" => Wms::BusinessDay.current, "hold_id" => @detail[:line_id] }

    def new_values(_step)
      { "effective_date" => Wms::BusinessDay.current, "slice_id" => params[:slice_id].presence || slices.first&.fetch(:slice_id), "hold_reason" => reasons.keys.first }
    end

    # The slices a hold can be made on; read only when the register dialog is shown (STOCK_READ is checked by load_board).
    def slices = @slices ||= Wms::HoldStatusQuery.slices(warehouse_id: status_scope[0], owner_id: status_scope[1], limit: SLICE_LIMIT)

    def field_options(field, value)
      return Wms::HoldReasons.options(value) if field[:name] == "hold_reason"

      options = slices.map { |s| ["위치 #{place(s[:location_id])} · 구획 #{s[:slice_id]} · 빈 #{Wms::Qty.short(BigDecimal(s[:free_qty]))}", s[:slice_id].to_s] }
      value.present? && options.none? { |_label, id| id == value.to_s } ? options + [["구획 #{value}", value.to_s]] : options
    end

    # The plain forms of a user without STOCK_READ: nothing of the stock is read, so only the fixed defaults and the
    # hold number of the last hold made in this session are filled.
    def form_for_step(step)
      definition = STEPS.fetch(step)
      failed = @errors.key?(step)
      prefill = session[SESSION_KEY] || {}
      fields = definition[:fields].map do |f|
        default = f[:day] ? Wms::BusinessDay.current : f[:listed] ? reasons.keys.first : f[:fill] && prefill[f[:fill]]
        value = failed ? params[f[:name]] : default
        { name: f[:name], label: f[:label], required: true, value: value, options: (Wms::HoldReasons.options(value) if f[:name] == "hold_reason") }
      end
      { id: "holds_#{step}", title: definition[:title], action: public_send("ui_holds_#{step}_path"),
        request_key: @keys[step] || SecureRandom.uuid, fields: fields, error: @errors[step] }
    end
  end
end
