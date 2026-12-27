module Ui
  # MVP S3 (ADR-DEV-024): outbound screen, EX-007 STEP 09~15 and 17~19. Seven forms, each posting to its own fixed path that
  # names one engine command (no route or parameter picks the command). Same method as the inbound and putaway screens: the
  # screen calls Wms::EngineGateway directly with the dev login principal (channel UI), so the same ExecutionPolicy, audit
  # rows and engine checks apply as on the API.
  #
  # E1: only the fields listed below are read from the form; authorize, business_day and approval come from the server.
  #     A failed quantity of the check form is settled on the exception screen (ADR-DEV-030).
  # E2: no transaction here; the gateway runs the engine outside any.
  # E3: request_key is issued with the form, kept on a failed submit and renewed after a success.
  # E4: failures are turned into a code and a message through Wms::ErrorMapper.
  class OutboundController < BaseController
    include Board

    SCOPE_FIELDS = [{ name: "warehouse_id", label: "창고" }, { name: "owner_id", label: "화주" }].freeze
    # fill: name of the remembered result that fills the field. A step lists its fields in the order of the form.
    STEPS = {
      "order" => {
        title: "1. 출고 지시", gateway: :outbound_register, scope: true,
        header: [{ name: "ship_to_party_id", label: "납품처 번호" }, { name: "ext_order_no", label: "출고 지시 번호" },
                 { name: "split_no", label: "분할 번호", default: "1" }],
        line: [{ name: "product_id", label: "상품" }, { name: "request_qty", label: "지시 수량" }],
        labels: { "line_ids" => "출고 줄 번호", "outbound_id" => "출고 지시" }
      },
      "reserve" => {
        title: "2. 재고 예약", gateway: :stock_reserve, scope: false, flat: true,
        header: [{ name: "source_id", label: "예약 전표 번호" }, { name: "effective_date", label: "적용일", day: true }],
        line: [{ name: "outbound_line_id", label: "출고 줄 번호", fill: "outbound_line_id" }, { name: "reserve_qty", label: "예약 수량" }],
        labels: { "commitment_id" => "예약 번호" }
      },
      "allocate" => {
        title: "3. 구획 할당", gateway: :stock_allocate, scope: false, flat: true,
        header: [{ name: "source_id", label: "할당 전표 번호" }, { name: "effective_date", label: "적용일", day: true }],
        line: [{ name: "outbound_line_id", label: "출고 줄 번호", fill: "outbound_line_id" }, { name: "slice_id", label: "할당 구획 번호", slice: true },
               { name: "allocate_qty", label: "할당 수량" }],
        labels: { "commitment_id" => "할당 번호" }
      },
      "pick_task" => {
        title: "4. 피킹지시 만들기", gateway: :pick_task_create, scope: true,
        header: [{ name: "task_no", label: "피킹지시 번호" }, { name: "assigned_user_id", label: "담당자 번호" }],
        line: [{ name: "commitment_id", label: "할당 번호", fill: "allocated_commitment_id" },
               { name: "from_slice_id", label: "출발 구획 번호", fill: "allocated_slice_id" },
               { name: "to_location_id", label: "도착 위치", default: "3" }, { name: "request_qty", label: "지시 수량" }],
        labels: { "line_ids" => "피킹지시 줄 번호", "task_id" => "피킹지시" }
      },
      "pick_execute" => {
        title: "5. 피킹 실행", gateway: :pick_execute, scope: false, flat: true,
        header: [{ name: "source_id", label: "피킹 전표 번호" }, { name: "effective_date", label: "적용일", day: true }],
        line: [{ name: "task_line_id", label: "피킹지시 줄 번호", fill: "task_line_id" }, { name: "pick_qty", label: "피킹 수량" }],
        labels: { "commitment_id" => "피킹 완료 번호" }
      },
      "check" => {
        title: "6. 출고 검수", gateway: :outbound_check, scope: true, header: [],
        line: [{ name: "commitment_id", label: "피킹 완료 번호", fill: "picked_commitment_id" }, { name: "pass_qty", label: "합격 수량" },
               { name: "fail_qty", label: "불합격 수량", default: "0", hint: "불합격은 예외 처리 화면에서 처분합니다" }],
        labels: { "line_ids" => "검수 번호" }
      },
      "ship" => {
        title: "7. 출고 확정", gateway: :ship_confirm, scope: false, flat: true,
        header: [{ name: "source_id", label: "출고 전표 번호" }, { name: "effective_date", label: "적용일", day: true }],
        line: [{ name: "outbound_line_id", label: "출고 줄 번호", fill: "outbound_line_id" },
               { name: "commitment_id", label: "피킹 완료 번호", fill: "picked_commitment_id" }, { name: "ship_qty", label: "출고 수량" }],
        labels: { "shipment_id" => "출고 전표" }
      }
    }.freeze
    INTEGER_FIELDS = %w[warehouse_id owner_id ship_to_party_id split_no product_id outbound_line_id slice_id assigned_user_id
                        commitment_id from_slice_id to_location_id task_line_id].freeze
    # After a success, a value of the result fills the matching field of the next forms: step => [[result key, remembered name, first of a list?]].
    PREFILL = {
      "order" => [["line_ids", "outbound_line_id", true]],
      "allocate" => [["commitment_id", "allocated_commitment_id", false]],
      "pick_task" => [["line_ids", "task_line_id", true]],
      "pick_execute" => [["commitment_id", "picked_commitment_id", false]]
    }.freeze
    # The slice typed on a successful allocation is the pick source of the next form.
    PREFILL_PARAMS = { "allocate" => { "slice_id" => "allocated_slice_id" } }.freeze
    SESSION_KEY = "mvp_outbound_prefill".freeze

    MESSAGES = Ui::InboundController::MESSAGES.merge(
      "ORDER_NO" => "출고 지시 번호는 영문·숫자·_·-로 40자까지 입력합니다.", "SPLIT" => "분할 번호가 범위를 벗어났습니다.",
      "RANGE" => "번호가 범위를 벗어났습니다.", "LINES" => "줄 수가 올바르지 않습니다.",
      "ORDER" => "출고 줄이 맞지 않습니다.",
      "ORDER_LIMIT" => "출고 지시 수량을 넘게 예약할 수 없습니다(이미 예약·출고한 수량 포함).",
      "AVAILABLE" => "가용 재고가 부족합니다.", "POOL" => "예약해 둔 수량이 부족합니다. 먼저 예약하세요.",
      "FREE_QTY" => "이 구획의 빈 수량이 부족합니다(보유 - 할당 - 보류).",
      "NOT_STORAGE" => "저장 위치의 사용 가능 구획이 아닙니다.", "STAGE" => "이미 피킹된 구획입니다.",
      "COUNT_REQUIRED" => "실사가 끝날 때까지 쓸 수 없는 구획입니다(예외 처리 화면).",
      "SOURCE" => "출발 구획이 저장 위치의 사용 가능 구획이 아닙니다.", "DESTINATION" => "도착 위치는 출고 준비 위치여야 합니다.",
      "TASK_NO" => "지시 번호가 올바르지 않습니다.",
      "PICK_BASIS" => "할당 번호와 출발 구획이 맞지 않거나 할당된 상태가 아닙니다.",
      "ASSIGNED_LIMIT" => "할당한 수량보다 많이 지시할 수 없습니다(이미 지시한 수량 포함).",
      "TASK_LIMIT" => "지시한 수량보다 많이 피킹할 수 없습니다.", "TASK_STATUS" => "이미 끝났거나 이 창고·화주의 지시가 아닙니다.",
      "CLAIM_LIMIT" => "할당 수량보다 많이 피킹할 수 없습니다.", "PICK_STAGE" => "이 할당은 피킹할 수 없는 상태입니다.",
      "IDENTITY" => "출발·도착 구획이 같거나 로트가 다릅니다.",
      "NOT_PICKED" => "피킹이 끝난 번호가 아니거나 출고 준비 위치에 있지 않습니다.",
      "CHECK_LIMIT" => "피킹한 수량보다 많이 검수할 수 없습니다(이미 검수한 수량 포함).",
      "PASS_SHORTAGE" => "검수에 합격한 수량이 부족합니다. 먼저 검수하세요.",
      "CHECK_DRIFT" => "검수 수량이 맞지 않습니다.",
      "ORDER_CLOSED" => "이미 끝났거나 취소된 출고 지시입니다.", "ORDER_REQUIRED" => "출고 지시가 없는 줄입니다.",
      "PICKED_LIMIT" => "피킹한 수량보다 많이 출고할 수 없습니다.", "SHIP_BASIS" => "출고 줄과 피킹 완료 번호가 맞지 않습니다."
    ).freeze
    LABELS = { "business_day" => "업무일", "outbound_id" => "출고 지시", "line_ids" => "줄 번호", "event_id" => "사건",
               "commitment_id" => "번호", "task_id" => "지시", "shipment_id" => "출고 전표",
               "reserved_qty" => "예약 수량", "short_qty" => "부족 수량" }.freeze
    QUANTITY_KEYS = %w[reserved_qty short_qty].freeze

    # UI-DESIGN-03: list tabs (the key of a step tab is the step) and the forms of the detail panel, in step order.
    TABS = { "all" => "전체", "reserve" => "예약 대기", "allocate" => "할당 대기", "pick_task" => "피킹지시 대기", "pick_execute" => "피킹 대기",
             "check" => "검수 대기", "ship" => "출고 확정 대기", "done" => "완료" }.freeze
    VERBS = { "reserve" => "예약", "allocate" => "할당", "pick_task" => "피킹지시", "pick_execute" => "피킹 실행", "check" => "검수 등록", "ship" => "출고 확정" }.freeze
    NEW_STEPS = %w[order].freeze
    FILTERS = [{ name: "doc", label: "주문번호" }, { name: "party", label: "납품처" }, { name: "product", label: "상품" }].freeze
    # Values the panel takes from the selected line; the user does not type them.
    HIDDEN_FIELDS = %w[warehouse_id owner_id outbound_line_id commitment_id from_slice_id task_line_id].freeze

    rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, Wms::ServiceError, with: :command_failed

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
      line = NEW_STEPS.include?(step) ? nil : posted_line # before the command: the numbers posted still name the line
      result = execute(definition)
      line ||= Array(result.to_h.stringify_keys["line_ids"]).first if NEW_STEPS.include?(step)
      remember_prefill(step, result)
      flash[:outbound_notice] = notice_for(definition, result)
      redirect_to ui_outbound_path(board_filters.merge("line" => line).compact), status: :see_other
    end

    def execute(definition) = Wms::EngineGateway.public_send(definition[:gateway], command_input(definition), principal: principal)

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
      data = result.is_a?(Hash) ? result.stringify_keys : {}
      found = {}
      PREFILL.fetch(step, []).each do |key, name, first|
        value = first ? Array(data[key]).first : data[key]
        found[name] = value.to_s if value
      end
      PREFILL_PARAMS.fetch(step, {}).each { |param, name| found[name] = params[param].to_s.strip if params[param].to_s.strip.match?(/\A\d{1,12}\z/) }
      session[SESSION_KEY] = (session[SESSION_KEY] || {}).merge(found) unless found.empty?
    end

    def notice_for(definition, result)
      labels = LABELS.merge(definition.fetch(:labels, {}))
      parts = result.to_h.stringify_keys.except("scenario", "version", "lines").map do |key, value|
        value = Wms::Qty.text(value) if QUANTITY_KEYS.include?(key)
        "#{labels.fetch(key, key)} #{Array(value).join(', ')}"
      end
      "#{definition[:title]} 완료 · #{parts.join(' · ')}"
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
    HINT_KIND = { "warehouse_id" => :warehouse, "owner_id" => :party, "ship_to_party_id" => :party, "product_id" => :product,
                  "to_location_id" => :location }.freeze
    # Form field => line lookup, to reopen the line a command was about.
    LINE_LOOKUPS = {
      "commitment_id" => "SELECT outbound_line_id FROM stock_commitment WHERE commitment_id=?",
      "task_line_id" => "SELECT k.outbound_line_id FROM warehouse_task_line t JOIN stock_commitment k ON k.commitment_id=t.commitment_id WHERE t.task_line_id=?"
    }.freeze

    def board_query = Wms::OutboundBoardQuery
    def board_route(args) = ui_outbound_path(args)

    def posted_line
      number = ->(name) { params[name].to_s.strip[/\A\d{1,12}\z/] }
      return number.("outbound_line_id") if number.("outbound_line_id")

      name = LINE_LOOKUPS.keys.find { |field| number.(field) }
      name && Wms::Sql.value(LINE_LOOKUPS[name], number.(name).to_i)
    end

    def panel_title = @detail[:split_no].to_i > 1 ? "#{@detail[:order_no]}-#{@detail[:split_no]}" : @detail[:order_no]
    def panel_subtitle = [@detail[:party] || "납품처 미지정", "출고 줄 #{@detail[:line_id]}"].join(" · ")
    def panel_facts = [["지시", @detail[:goal]], ["출고", @detail[:issued]], ["상품 가용", @detail[:available]]]

    def board_columns
      [{ field: :doc, header: "출고 지시", type: "text", width: 110, pinned: true }, { field: :party, header: "납품처", type: "text", width: 96, narrow: true },
       { field: :code, header: "상품 코드", type: "text", width: 96, fold: true }, { field: :name, header: "상품", type: "flex" },
       { field: :status, header: "상태", type: "status", width: 132 },
       *[[:goal, "지시"], [:reserved, "예약", true], [:allocated, "할당", true], [:picked, "피킹", true], [:checked, "검수 합격"], [:issued, "출고"]].map do |field, header, fold|
         { field: field, header: header, type: "qty", width: field == :checked ? 84 : 66, fold: fold == true }
       end,
       { field: :rate, header: "진행", type: "rate", width: 116, fold: true, grow: true }]
    end

    def board_row(row)
      { doc: row[:split_no].to_i > 1 ? "#{row[:order_no]}-#{row[:split_no]}" : row[:order_no], party: row[:party], code: row[:product_code], name: row[:product_name],
        status: row[:status][:text], goal: row[:goal], reserved: row[:reserved_total], allocated: row[:allocated_total], picked: row[:picked_total],
        checked: row[:checked_total], issued: row[:issued], rate: row[:rate] }
    end

    def step_open?(step) = @detail[:open].include?(step)

    def work_steps
      d = @detail
      failed = d[:failed].positive?
      exceptions = ["예외 처리", ui_exceptions_path(tab: "fail")]
      [{ key: "order", name: "지시", done: d[:goal], goal: d[:goal], full: true }, { key: "reserve", name: "예약", done: d[:reserved_total], goal: d[:goal] },
       { key: "allocate", name: "할당", done: d[:allocated_total], goal: d[:reserved_total] },
       { key: "pick_task", name: "피킹지시", done: d[:tasked_total], goal: d[:allocated_total] },
       { key: "pick_execute", name: "피킹", done: d[:picked_total], goal: d[:tasked_total] },
       { key: "check", name: "검수", done: d[:checked_total] + d[:failed], goal: d[:picked_total],
         note: ("불합격 #{Wms::Qty.short(d[:failed])} · 예외 처리 화면에서 처분합니다" if failed), elsewhere: exceptions },
       { key: "ship", name: "출고 확정", done: d[:issued], goal: d[:checked_total] }]
    end

    # Taking a step back, the shortage report and the cancellation are on the exception screen (UI-DESIGN-08).
    def work_link = (["되돌리기·취소", ui_exceptions_path(tab: "undo", line: "o#{@detail[:line_id]}")] unless @detail[:done])

    def work_open?(key) = @detail[:open].include?(key) || (key == "check" && @detail[:failed].positive? && !available_steps.include?(key))

    # What a step can work on: claims of the line, its pick task lines or the storage slices to allocate from.
    def candidates(step)
      claims = @detail[:claims]
      case step
      when "pick_task"
        claims.select { |c| c[:stage] == "ALLOCATED" && (c[:open_qty] - c[:tasked]).round(3).positive? }
              .map { |c| c.merge(pick: c[:commitment_id], label: "위치 #{c[:location_id]} 구획 #{c[:slice_id]}", open_qty: c[:open_qty] - c[:tasked]) }
      when "pick_execute" then @detail[:tasks].map { |t| t.merge(pick: t[:task_line_id], label: t[:task_no]) }
      when "check"
        claims.select { |c| c[:stage] == "PICKED" && (c[:open_qty] - c[:passed] - c[:failed]).round(3).positive? }
              .map { |c| c.merge(pick: c[:commitment_id], label: "피킹 #{c[:commitment_id]}", open_qty: c[:open_qty] - c[:passed] - c[:failed]) }
      when "ship" then claims.select { |c| c[:stage] == "PICKED" && c[:passed].positive? }.map { |c| c.merge(pick: c[:commitment_id], label: "피킹 #{c[:commitment_id]}", open_qty: c[:passed]) }
      else []
      end
    end

    def new_values(_step) = { "split_no" => "1" }

    # Default values of a panel form, taken from the selected line.
    def panel_values(step, chosen)
      line = @detail[:line_id]
      day = Wms::BusinessDay.current
      case step
      when "reserve" then { "outbound_line_id" => line, "reserve_qty" => plain(@detail[:waits]["reserve"]), "effective_date" => day }
      when "allocate"
        slice = @detail[:slices].first
        { "outbound_line_id" => line, "slice_id" => slice&.fetch(:slice_id), "allocate_qty" => plain(slice ? [@detail[:waits]["allocate"], slice[:free]].min : @detail[:waits]["allocate"]), "effective_date" => day }
      when "pick_task"
        { "commitment_id" => chosen[:commitment_id], "from_slice_id" => chosen[:slice_id], "to_location_id" => "3", "request_qty" => plain(chosen[:open_qty]), "assigned_user_id" => principal.user_id }
      when "pick_execute" then { "task_line_id" => chosen[:task_line_id], "pick_qty" => plain(chosen[:open_qty]), "effective_date" => day }
      when "check" then { "commitment_id" => chosen[:commitment_id], "pass_qty" => plain(chosen[:open_qty]), "fail_qty" => "0" }
      when "ship" then { "outbound_line_id" => line, "commitment_id" => chosen[:commitment_id], "ship_qty" => plain(chosen[:open_qty]), "effective_date" => day }
      end
    end

    # The slice is chosen from the line's storage slices; a posted number that is not among them stays selectable.
    def field_options(_field, value)
      options = @detail ? @detail[:slices].map { |s| ["위치 #{s[:location_id]} · 구획 #{s[:slice_id]} · 빈 #{Wms::Qty.short(s[:free])}", s[:slice_id].to_s] } : []
      value.present? && options.none? { |_label, id| id == value.to_s } ? options + [["구획 #{value}", value.to_s]] : options
    end

    def hint_for(field)
      kind = HINT_KIND[field[:name]]
      text = kind && @hints[kind].presence
      [field[:hint], text && "있는 번호: #{text}"].compact.join(" / ").presence
    end

    def default_for(field, prefill)
      return Wms::BusinessDay.current if field[:day]
      return principal.user_id.to_s if field[:name] == "assigned_user_id"

      remembered = field[:fill] && prefill[field[:fill]]
      return remembered if remembered

      field[:default]
    end

    def form_for_step(step)
      definition = STEPS.fetch(step)
      failed = @errors.key?(step)
      prefill = session[SESSION_KEY] || {}
      fields = ((definition[:scope] ? SCOPE_FIELDS.map { |f| f.merge(default: "1") } : []) + definition[:header] + definition[:line]).map do |f|
        { name: f[:name], label: f[:label], required: f.fetch(:required, true), hint: hint_for(f),
          value: failed ? params[f[:name]] : default_for(f, prefill) }
      end
      { id: "outbound_#{step}", title: definition[:title], action: public_send("ui_outbound_#{step}_path"),
        request_key: @keys[step] || SecureRandom.uuid, fields: fields, error: @errors[step] }
    end
  end
end
