module Ui
  # MVP S2 (ADR-DEV-024): putaway screen, EX-007 STEP 06~08. Two forms, each posting to its own fixed path that names one
  # engine command (no route or parameter picks the command). Same method as the inbound screen (S1): the screen calls
  # Wms::EngineGateway directly with the dev login principal (channel UI), so the same ExecutionPolicy, audit rows and
  # engine checks apply as on the API.
  #
  # E1: only the fields listed below are read from the form; authorize, business_day and approval come from the server.
  # E2: no transaction here; the gateway runs the engine outside any.
  # E3: request_key is issued with the form, kept on a failed submit and renewed after a success.
  # E4: failures are turned into a code and a message through Wms::ErrorMapper.
  class PutawayController < BaseController
    include Board
    include InboundLinePanel

    SCOPE_FIELDS = [{ name: "warehouse_id", label: "창고" }, { name: "owner_id", label: "화주" }].freeze
    STEPS = {
      "task" => {
        title: "1. 적치지시 만들기", gateway: :putaway_task_create, scope: true,
        header: [{ name: "task_no", label: "지시 문서 번호" }, { name: "assigned_user_id", label: "담당자 번호" }],
        line: [{ name: "receipt_line_id", label: "반입 줄 번호" }, { name: "from_slice_id", label: "출발 구획 번호" },
               { name: "to_location_id", label: "도착 위치", default: "2" }, { name: "request_qty", label: "지시 수량" }]
      },
      "execute" => {
        title: "2. 적치 실행", gateway: :putaway_execute, scope: false, flat: true,
        header: [{ name: "source_id", label: "적치 전표 번호" }, { name: "effective_date", label: "적용일", day: true }],
        line: [{ name: "task_line_id", label: "지시 줄 번호" }, { name: "move_qty", label: "적치 수량" }]
      }
    }.freeze
    INTEGER_FIELDS = %w[warehouse_id owner_id assigned_user_id receipt_line_id from_slice_id to_location_id task_line_id].freeze
    # After a success, the task line id of the result fills the execute form.
    PREFILL = { "task" => "task_line_id" }.freeze
    SESSION_KEY = "mvp_putaway_prefill".freeze

    MESSAGES = Ui::InboundController::MESSAGES.merge(
      "RECEIPT_LIMIT" => "반입 확정 수량보다 많이 지시할 수 없습니다(이미 지시한 수량 포함).",
      "TASK_LIMIT" => "지시한 수량보다 많이 적치할 수 없습니다.",
      "TASK_STATUS" => "이미 끝났거나 이 창고·화주의 지시가 아닙니다.",
      "TASK_NO" => "지시 문서 번호가 올바르지 않습니다.",
      "SOURCE" => "출발 구획이 입고 대기 구획이 아니거나 사용할 수 없는 구획입니다.",
      "DESTINATION" => "도착 위치는 저장 위치여야 합니다.",
      "RANGE" => "번호가 범위를 벗어났습니다.", "LINES" => "줄 수가 올바르지 않습니다."
    ).freeze
    LABELS = { "business_day" => "업무일", "task_id" => "지시 번호", "line_ids" => "지시 줄 번호", "event_id" => "사건" }.freeze

    rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, Wms::ServiceError, with: :command_failed

    # UI-DESIGN-04: list tabs and the forms of the panel. The screen registers nothing, so there is no register dialog.
    TABS = { "all" => "전체", "task" => "적치지시 대기", "execute" => "적치 대기", "done" => "완료" }.freeze
    VERBS = { "task" => "적치지시", "execute" => "적치" }.freeze
    NEW_STEPS = [].freeze
    FILTERS = [{ name: "doc", label: "예정 문서" }, { name: "party", label: "공급처" }, { name: "product", label: "상품" }].freeze
    # Values the panel takes from the selected line; the user does not type them.
    HIDDEN_FIELDS = %w[warehouse_id owner_id receipt_line_id from_slice_id task_line_id].freeze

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
      flash[:putaway_notice] = notice_for(definition[:title], result)
      redirect_to ui_putaway_path(board_filters.merge("line" => posted_line).compact), status: :see_other
    end

    def command_input(definition)
      input = { "request_key" => params[:request_key].to_s }
      (definition[:scope] ? SCOPE_FIELDS : []).each { |f| put(input, f[:name]) }
      definition[:header].each { |f| put(input, f[:name]) }
      if definition[:flat]
        definition[:line].each { |f| put(input, f[:name]) }
      else
        line = {}
        definition[:line].each { |f| put(line, f[:name]) }
        input["lines"] = [line]
      end
      input
    end

    # Blank means "not given"; the engine decides whether the field is required.
    def put(target, name)
      value = params[name].to_s.strip
      return if value.empty?

      target[name] = INTEGER_FIELDS.include?(name) && value.match?(/\A\d{1,12}\z/) ? value.to_i : value
    end

    def remember_prefill(step, result)
      field = PREFILL[step]
      ids = result.is_a?(Hash) ? (result["line_ids"] || result[:line_ids]) : nil
      return unless field && ids.is_a?(Array) && ids.first

      session[SESSION_KEY] = (session[SESSION_KEY] || {}).merge(field => ids.first.to_s)
    end

    def notice_for(title, result)
      parts = result.to_h.stringify_keys.except("scenario", "version", "lines").map { |key, value| "#{LABELS.fetch(key.to_s, key.to_s)} #{Array(value).join(', ')}" }
      "#{title} 완료 · #{parts.join(' · ')}"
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

    # MVP scope (ADR-DEV-024): the list and the panel are in Ui::Board.
    HINT_KIND = { "warehouse_id" => :warehouse, "owner_id" => :party, "to_location_id" => :location }.freeze

    def board_query = Wms::PutawayBoardQuery
    def board_route(args) = ui_putaway_path(args)

    # The plan line the command was about, so the screen opens it again.
    def posted_line
      receipt = params[:receipt_line_id].to_s.strip[/\A\d{1,12}\z/]
      return Wms::PutawayBoardQuery.line_of_receipt(receipt.to_i) if receipt

      task = params[:task_line_id].to_s.strip[/\A\d{1,12}\z/]
      task && Wms::PutawayBoardQuery.line_of_task(task.to_i)
    end

    def board_columns
      [{ field: :doc, header: "예정 문서", type: "text", width: 110, pinned: true }, { field: :code, header: "상품 코드", type: "text", width: 96, fold: true },
       { field: :name, header: "상품", type: "flex" }, { field: :status, header: "상태", type: "status", width: 132 },
       { field: :to, header: "도착 위치", type: "text", width: 84, narrow: true }, { field: :confirmed, header: "반입 확정", type: "qty", width: 80 },
       { field: :tasked, header: "지시", type: "qty", width: 66, fold: true }, { field: :stored, header: "적치", type: "qty", width: 66 },
       { field: :left, header: "입고장 잔량", type: "qty", width: 90, fold: true }, { field: :rate, header: "진행", type: "rate", width: 116, fold: true, grow: true }]
    end

    def board_row(row)
      row.slice(:confirmed, :tasked, :stored, :left, :rate)
         .merge(doc: row[:doc_no], code: row[:product_code], name: row[:product_name], status: row[:status][:text], to: row[:to_location_id]&.to_s)
    end

    def step_open?(step) = @detail[:open].include?(step)

    def work_steps
      inbound = ["반입 화면", ui_inbound_path(line: @detail[:inbound_line_id])]
      line_steps.map { |step| VERBS.key?(step[:key]) || step[:key] == "revise" ? step : step.merge(elsewhere: inbound) }
    end

    # The receipt lines or task lines a step can work on; one is shown in the form, the others are links.
    def candidates(step)
      case step
      when "task" then @detail[:receipts].select { |r| r[:open_qty].positive? }.map { |r| r.merge(pick: r[:receipt_line_id], label: "반입 #{r[:receipt_id]}") }
      when "execute" then @detail[:tasks].select { |t| t[:open_qty].positive? }.map { |t| t.merge(pick: t[:task_line_id], label: t[:task_no]) }
      else []
      end
    end

    # Default values of a panel form, taken from the selected line.
    def panel_values(step, chosen)
      case step
      when "task" then { "assigned_user_id" => principal.user_id, "receipt_line_id" => chosen[:receipt_line_id], "from_slice_id" => chosen[:slice_id],
                         "to_location_id" => "2", "request_qty" => plain(chosen[:open_qty]) }
      when "execute" then { "effective_date" => Wms::BusinessDay.current, "task_line_id" => chosen[:task_line_id], "move_qty" => plain(chosen[:open_qty]) }
      end
    end

    def hint_for(field)
      kind = HINT_KIND[field[:name]]
      text = kind && @hints[kind].presence
      [field[:hint], text && "있는 번호: #{text}"].compact.join(" / ").presence
    end

    # The plain forms of a user without STOCK_READ: nothing of the stock is read, so only the fixed defaults and the
    # task line of the last task made in this session are filled.
    def default_for(step, field, prefill)
      return Wms::BusinessDay.current if field[:day]
      return principal.user_id.to_s if field[:name] == "assigned_user_id"

      (step == "execute" && prefill[field[:name]]) || field[:default]
    end

    def form_for_step(step)
      definition = STEPS.fetch(step)
      failed = @errors.key?(step)
      prefill = session[SESSION_KEY] || {}
      fields = ((definition[:scope] ? SCOPE_FIELDS.map { |f| f.merge(default: "1") } : []) + definition[:header] + definition[:line]).map do |f|
        { name: f[:name], label: f[:label], required: f.fetch(:required, true), hint: hint_for(f),
          value: failed ? params[f[:name]] : default_for(step, f, prefill) }
      end
      { id: "putaway_#{step}", title: definition[:title], action: public_send("ui_putaway_#{step}_path"),
        request_key: @keys[step] || SecureRandom.uuid, fields: fields, error: @errors[step] }
    end
  end
end
