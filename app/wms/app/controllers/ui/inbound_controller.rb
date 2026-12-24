module Ui
  # MVP S1 (ADR-DEV-024 M2): inbound command screen. Seven forms, each posting to its own fixed path that names one
  # engine command (no route or parameter picks the command). The screen calls Wms::EngineGateway directly with the dev
  # login principal (channel UI), so the same ExecutionPolicy, audit rows and engine checks apply as on the API.
  #
  # E1: only the fields listed below are read from the form; authorize, business_day and approval come from the server.
  # E2: no transaction here; the gateway runs the engine outside any.
  # E3: request_key is issued with the form, kept on a failed submit and renewed after a success.
  # E4: failures are turned into a code and a message through Wms::ErrorMapper.
  class InboundController < BaseController
    SCOPE_FIELDS = [{ name: "warehouse_id", label: "창고" }, { name: "owner_id", label: "화주" }].freeze
    STEPS = {
      "plan" => {
        title: "1. 반입예정 등록", gateway: :inbound_register, scope: true,
        header: [{ name: "doc_no", label: "예정 문서 번호" },
                 { name: "source_party_id", label: "공급처", required: false, hint: "모르면 비워 둡니다" }],
        line: [{ name: "product_id", label: "상품" }, { name: "plan_base_qty", label: "예정 수량" }]
      },
      "arrival" => {
        title: "2. 상품도착 등록", gateway: :arrival_register, scope: true,
        header: [{ name: "doc_no", label: "도착 문서 번호" }, { name: "dock_location_id", label: "도크 위치", default: "1" }],
        line: [{ name: "inbound_line_id", label: "예정 줄 번호" }, { name: "actual_product_id", label: "도착 상품" },
               { name: "lot_id", label: "로트", required: false, hint: "없으면 비워 둡니다" },
               { name: "arrived_base_qty", label: "도착 수량" }]
      },
      "inspection" => {
        title: "3. 반입검수 등록", gateway: :inspection_register, scope: true, header: [],
        line: [{ name: "arrival_line_id", label: "도착 줄 번호" }, { name: "portion_no", label: "검수 회차", default: "1" },
               { name: "pass_qty", label: "합격 수량" }, { name: "fail_qty", label: "불합격 수량" }]
      },
      "receipt" => {
        title: "4. 반입확정", gateway: :receipt_confirm, scope: false,
        header: [{ name: "source_id", label: "반입 전표 번호" }, { name: "effective_date", label: "적용일", day: true }],
        line: [{ name: "arrival_line_id", label: "도착 줄 번호" }, { name: "inspection_id", label: "검수 번호" },
               { name: "confirmed_qty", label: "확정 수량" }]
      },
      "custody_return" => {
        title: "5. 미인수 반송", gateway: :custody_return, scope: true, header: [],
        line: [{ name: "arrival_line_id", label: "도착 줄 번호" }, { name: "return_qty", label: "반송 수량" }]
      },
      # ADR-DEV-030: outside the numbered order. The revision is the one the user saw, so a change in between is refused.
      "transfer_plan" => {
        title: "이동 반입예정 등록", gateway: :transfer_plan_register, scope: true,
        header: [{ name: "doc_no", label: "예정 문서 번호", hint: "다른 창고에서 옮겨 올 때 씁니다. 도착부터는 위의 2번과 같습니다" }],
        line: [{ name: "product_id", label: "상품" }, { name: "plan_base_qty", label: "예정 수량" }]
      },
      "revise" => {
        title: "반입예정 수정", gateway: :inbound_revise, scope: true, header: [],
        line: [{ name: "inbound_line_id", label: "예정 줄 번호", pick: :inbound_line_id, hint: "현황 표의 번호를 누르면 채워집니다. 도착한 줄은 고칠 수 없습니다" },
               { name: "revision_no", label: "개정 번호", pick: :revision_no }, { name: "plan_base_qty", label: "새 예정 수량", pick: :plan_qty }]
      }
    }.freeze
    # Fields typed as integers when they are plain digits. Anything else is passed as text so the engine answers ID.
    INTEGER_FIELDS = %w[warehouse_id owner_id source_party_id dock_location_id product_id inbound_line_id actual_product_id lot_id
                        arrival_line_id portion_no inspection_id revision_no].freeze
    # After a success, ids of the result fill the matching fields of the next forms.
    PREFILL = { "plan" => "inbound_line_id", "transfer_plan" => "inbound_line_id", "arrival" => "arrival_line_id", "inspection" => "inspection_id" }.freeze
    SESSION_KEY = "mvp_inbound_prefill".freeze

    MESSAGES = {
      "DENIED" => "이 작업을 할 권한이 없습니다.",
      "REQUEST_CONFLICT" => "같은 요청 번호로 다른 내용이 이미 처리됐습니다. 화면을 새로 열어 다시 입력하세요.",
      "SOURCE_CONFLICT" => "이 전표 번호는 이미 다른 요청에서 쓰였습니다.",
      "DOCUMENT_CONFLICT" => "같은 문서 번호가 이미 있습니다.",
      "NOT_FOUND" => "입력한 번호를 찾을 수 없습니다.",
      "FIELDS" => "필수 항목이 비었거나 형식이 맞지 않습니다.", "LINE_FIELDS" => "필수 항목이 비었거나 형식이 맞지 않습니다.",
      "ID" => "번호는 양의 정수로 입력하세요.", "QTY" => "수량이 올바르지 않습니다.",
      "PRECISION" => "수량은 소수 3자리까지, 정수부 12자리까지 입력합니다.",
      "DATE" => "날짜는 YYYY-MM-DD로 입력하세요.", "DOC_NO" => "문서 번호가 올바르지 않습니다.",
      "PLAN_REQUIRED" => "도착은 예정 줄 번호를 지정해야 합니다.", "PLAN_LIMIT" => "예정 수량을 넘습니다.",
      "PASS_LIMIT" => "검수 합격 수량을 넘습니다.", "INSPECTION_LIMIT" => "도착 수량을 넘는 검수입니다.",
      "FAIL_LIMIT" => "반송할 수 있는 수량을 넘습니다.", "CUSTODY" => "인수 전 보관 수량이 부족합니다.",
      "PRODUCT_MISMATCH" => "예정 상품과 도착 상품이 다릅니다.", "DOCK" => "도크 위치가 올바르지 않습니다.",
      "LOT" => "로트가 올바르지 않습니다.", "BASIS" => "확정 근거(도착·검수)가 맞지 않습니다.",
      "CLOSED" => "마감된 업무일입니다.", "PERIOD_MISSING" => "그 업무일이 열려 있지 않습니다. 업무일 담당에게 알려 주세요.",
      "STALE_REVISION" => "그사이 다른 사람이 이 예정을 고쳤습니다. 표에서 번호를 다시 눌러 확인하세요.",
      "ALREADY_ARRIVED" => "이미 도착한 예정 줄은 고칠 수 없습니다.", "REVISION_LIMIT" => "더 고칠 수 없는 예정 줄입니다.",
      "PERIOD_MISMATCH" => "적용일이 현재 업무일과 다릅니다.",
      "BUSY" => "다른 작업과 겹쳤습니다. 잠시 뒤 같은 화면에서 다시 등록하세요."
    }.freeze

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
      flash[:inbound_notice] = notice_for(definition[:title], result)
      redirect_to ui_inbound_path, status: :see_other
    end

    def command_input(definition)
      input = { "request_key" => params[:request_key].to_s }
      (definition[:scope] ? SCOPE_FIELDS : []).each { |f| put(input, f[:name]) }
      definition[:header].each { |f| put(input, f[:name]) }
      line = {}
      definition[:line].each { |f| put(line, f[:name], optional: f[:required] == false) }
      # Every step sends the "lines" form (one line), the same as the API, so the stored result has the same shape.
      input["lines"] = [line]
      input
    end

    # Blank means "not given"; the engine decides whether the field is required. An optional field (lot) is sent as nil
    # because the engine expects the key to be present.
    def put(target, name, optional: false)
      value = params[name].to_s.strip
      return target[name] = nil if value.empty? && optional
      return if value.empty?

      target[name] = INTEGER_FIELDS.include?(name) && value.match?(/\A\d{1,12}\z/) ? value.to_i : value
    end

    def remember_prefill(step, result)
      field = PREFILL[step]
      ids = result.is_a?(Hash) ? (result["line_ids"] || result[:line_ids]) : nil
      return unless field && ids.is_a?(Array) && ids.first

      session[SESSION_KEY] = (session[SESSION_KEY] || {}).merge(field => ids.first.to_s)
    end

    LABELS = { "business_day" => "업무일", "inbound_id" => "예정 번호", "arrival_id" => "도착 번호", "receipt_id" => "반입 번호",
               "line_ids" => "줄 번호", "receipt_line_id" => "반입 줄", "event_id" => "사건" }.freeze

    # One line with the ids of the result, so the user can carry them to the next step.
    def notice_for(title, result)
      label = ->(key) { LABELS.fetch(key.to_s, key.to_s) }
      parts = result.to_h.stringify_keys.except("scenario", "version", "lines").map { |key, value| "#{label.(key)} #{Array(value).join(', ')}" }
      Array(result.to_h.stringify_keys["lines"]).each do |line|
        # line_no is left out: the screen sends one line, so it is always 1.
        parts.concat(line.to_h.stringify_keys.except("line_no").map { |k, v| "#{label.(k)} #{v}" }) if line.respond_to?(:to_h)
      end
      "#{title} 완료 · #{parts.join(' · ')}"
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

    helper_method :form_for_step, :status_rows, :status_scope

    # MVP scope (ADR-DEV-024): warehouse 1, owner 1. The status table needs STOCK_READ on that pair; without it the
    # table is not read at all (nothing to refuse, so no audit row).
    STATUS_SCOPE = [1, 1].freeze
    # Form field => master hint kind.
    HINT_KIND = { "warehouse_id" => :warehouse, "owner_id" => :party, "source_party_id" => :party, "product_id" => :product, "actual_product_id" => :product,
                  "dock_location_id" => :location, "lot_id" => :lot }.freeze

    attr_reader :status_rows

    def status_scope = STATUS_SCOPE

    def load_page
      @hints = Wms::MasterHints.all
      wh, owner = STATUS_SCOPE
      @status_rows = Wms::Grants.open_for(principal.user_id, wh, owner, "STOCK_READ").any? ? Wms::InboundStatusQuery.lines(warehouse_id: wh, owner_id: owner) : nil
      return unless @status_rows && can_post?(STEPS["revise"])

      # A line without an arrival can be revised: its number opens this screen with the revise form filled.
      @status_rows = @status_rows.map { |row| row[:arrived_qty] == "0.000" ? row.merge(pick_path: ui_inbound_path(revise_line: row[:inbound_line_id], anchor: "inbound_revise")) : row }
    end

    def picked_line = request.get? && params[:revise_line].present? ? @status_rows&.find { |row| row[:pick_path] && row[:inbound_line_id].to_s == params[:revise_line].to_s } : nil

    def hint_for(field)
      kind = HINT_KIND[field[:name]]
      text = kind && @hints[kind].presence
      [field[:hint], text && "있는 번호: #{text}"].compact.join(" / ").presence
    end

    # Builds the component arguments of one step: posted values after a failure, otherwise defaults and prefill.
    def form_for_step(step)
      definition = STEPS.fetch(step)
      failed = @errors.key?(step)
      prefill = session[SESSION_KEY] || {}
      fields = ((definition[:scope] ? SCOPE_FIELDS.map { |f| f.merge(default: "1") } : []) + definition[:header] + definition[:line]).map do |f|
        default = if f[:pick] then picked_line&.fetch(f[:pick])
                  elsif f[:day] then Wms::BusinessDay.current
                  else prefill[f[:name]] || f[:default]
                  end
        { name: f[:name], label: f[:label], required: f.fetch(:required, true), hint: hint_for(f),
          value: failed ? params[f[:name]] : default }
      end
      { id: "inbound_#{step}", title: definition[:title], action: public_send("ui_inbound_#{step}_path"),
        request_key: @keys[step] || SecureRandom.uuid, fields: fields, error: @errors[step] }
    end
  end
end
