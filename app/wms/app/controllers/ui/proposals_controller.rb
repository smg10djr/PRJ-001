module Ui
  # LLM-01, LLM-02 and LLM-04 (ADR-DEV-025): the user's own AI proposals. The list and the page of one proposal only read. The
  # confirm and cancel buttons post with the browser session and the CSRF token, and only the id of the path and the
  # recheck box are read: what is registered is what the server stored. A success redirects to the page of the proposal, so a reload never
  # posts again; a failure shows the same page with the reason and the state the proposal has now.
  class ProposalsController < BaseController
    # The confirm button must not be put under another page's click (clickjacking).
    content_security_policy { |policy| policy.frame_ancestors :none }
    before_action :harden_response

    ACTIONS = { "INBOUND_REGISTER" => "예정 등록", "ARRIVAL_REGISTER" => "도착 등록", "INSPECTION_REGISTER" => "검수 등록", "RECEIPT_CONFIRM" => "입고 확정" }.freeze
    REVIEWS = { "INBOUND_REGISTER" => InboundReviewComponent, "ARRIVAL_REGISTER" => ArrivalReviewComponent, "INSPECTION_REGISTER" => InspectionReviewComponent,
                "RECEIPT_CONFIRM" => ReceiptReviewComponent }.freeze
    RESULT_NUMBERS = { "inbound_id" => "예정 번호", "arrival_id" => "도착 번호", "receipt_id" => "입고 번호" }.freeze
    LINE_NUMBERS = { "INBOUND_REGISTER" => "예정 줄 번호", "ARRIVAL_REGISTER" => "도착 줄 번호", "INSPECTION_REGISTER" => "검수 번호", "RECEIPT_CONFIRM" => "입고 줄 번호" }.freeze
    MESSAGES = InboundController::MESSAGES.merge(
      "DENIED" => "이 제안의 창고·화주에 이 업무의 권한이 없습니다. 내용은 표시하지 않습니다.",
      "NOT_FOUND" => "제안을 찾을 수 없습니다.",
      "DOCUMENT_CONFLICT" => "같은 문서 번호나 검수 회차가 이미 있어 이 제안은 확정할 수 없습니다. 취소한 뒤 AI에게 다른 번호로 다시 제안하도록 요청하세요.",
      "SOURCE_CONFLICT" => "같은 전표 번호로 이미 입고를 확정했습니다. 이미 처리된 입고인지 확인하고, 아니면 취소한 뒤 다른 전표 번호로 다시 제안하도록 요청하세요.",
      "CLOSED" => "제안의 업무일이나 예정일이 마감되어 지금은 확정할 수 없습니다.",
      "PERIOD_MISSING" => "제안의 업무일이나 예정일이 열려 있지 않아 지금은 확정할 수 없습니다. 관리자에게 알려 주세요.",
      "PROPOSAL_CHANGED" => "제안한 뒤 기준 값이 바뀌어 등록하지 않았습니다.",
      "PROPOSAL_CANCELLED" => "이미 끝난 제안입니다. 등록하지 않았습니다.",
      "PROPOSAL_CONFIRMED" => "이미 확정된 제안이라 취소할 수 없습니다.",
      "RECHECK_REQUIRED" => "확정하기 전에 확인할 내용이 있습니다. 아래 경고를 원문과 비교하고 확인란을 선택한 뒤 확정하세요.",
      "PROPOSAL_EXPIRED" => "제안 후 30분이 지났습니다. AI에게 다시 제안하도록 요청하세요."
    ).freeze
    # A lost answer: the work may or may not be committed. Pressing again is safe for both buttons.
    UNKNOWN = { "confirm" => "처리 결과를 확인하지 못했습니다. 아래 상태를 확인하세요. 확정 대기이면 다시 눌러도 한 번만 등록됩니다.",
                "cancel" => "처리 결과를 확인하지 못했습니다. 아래 상태를 확인하세요. 확정 대기이면 취소를 다시 누르세요." }.freeze
    # The box was not sent because the page has none: the proposal changed or ended in the meantime.
    NO_RECHECK = "등록하지 않았습니다. 아래 상태를 확인하세요.".freeze
    LOST = %w[BUSY DB_ERROR].freeze
    FAULT = "시스템 오류로 처리하지 못했습니다. 아래 상태를 확인하고 관리자에게 알려 주세요.".freeze
    REFUSED = "업무 규칙에 맞지 않아 거절됐습니다.".freeze
    # Nothing about the proposal may be shown after these.
    HIDDEN = %w[DENIED NOT_FOUND].freeze

    rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, with: :proposal_failed

    def index
      @proposals = Wms::ProposalQuery.list(principal.user_id).map { |row| list_row(row) }
    end

    def show
      load_detail
    end

    def confirm
      result = Wms::Proposals.confirm(principal, params[:id], rechecked: params[:rechecked])
      finish("#{ACTIONS.fetch(result['scenario'])}이 완료됐습니다.") # also true for a repeated press, which registers nothing new
    end

    def cancel
      Wms::Proposals.cancel(principal, params[:id])
      finish("제안을 취소했습니다. 등록된 내용은 없습니다.")
    end

    helper_method :action_name_of, :result_text, :review_of

    private

    def action_name_of(detail) = ACTIONS.fetch(detail[:action])
    def review_of(detail) = REVIEWS.fetch(detail[:action]).new(detail: detail, proposer: principal.subject)

    # The numbers the engine gave, in one line. A receipt gives one object per line, a document a list of line numbers.
    def result_text(detail)
      result = detail[:result]
      numbers = RESULT_NUMBERS.filter_map { |key, label| "#{label} #{result[key]}" if result[key] }
      lines = result["line_ids"] || result["lines"].map { |line| line["receipt_line_id"] }
      [*numbers, "#{LINE_NUMBERS.fetch(detail[:action])} #{lines.join(', ')}", ("#{detail[:action] == 'INBOUND_REGISTER' ? '예정일' : '업무일'} #{result['business_day']}" if result["business_day"])].compact.join(" · ")
    end

    # The feature switch and the bearer refusal belong to the same first gate: closed is 404 before anything else, and a
    # request that carries a token is never treated as the person at the browser, even next to a valid session.
    def require_dev_login!
      super
      return if performed?
      return render(plain: "Not Found", status: :not_found) unless Wms::LlmPropose.enabled?

      render plain: "FORBIDDEN", status: :forbidden if request.authorization.present?
    end

    # Set before the action: an after_action does not run when rescue_from renders the page.
    def harden_response
      response.headers["Cache-Control"] = "no-store"
      response.headers["X-Frame-Options"] = "DENY"
    end

    def load_detail
      @detail = Wms::ProposalQuery.detail(Wms::Proposals.find(principal, params[:id]))
    end

    def finish(notice)
      flash[:proposal_notice] = notice
      redirect_to ui_proposal_path(params[:id]), status: :see_other
    end

    def list_row(row)
      time = ->(ms) { Time.zone.at(0, ms, :millisecond).strftime("%Y-%m-%d %H:%M") }
      row.merge(name: "…#{row[:proposal_id].last(8)}", path: (ui_proposal_path(row[:proposal_id]) if row[:permitted]), action: ACTIONS.fetch(row[:action], row[:action]),
                state: ProposalStatusComponent.label(row[:status], row[:reason]), doc_no: row[:permitted] ? row[:doc_no] : "권한 없음",
                created: time.(row[:created_at]), expires: time.(row[:expires_at]))
    end

    def failure_message(failure)
      return MESSAGES.fetch(failure.code, REFUSED) if failure.status < 500

      LOST.include?(failure.code) ? UNKNOWN.fetch(action_name) : FAULT
    end

    # The page has no box to tick: name what stops the proposal now, for example its document number taken in the meantime.
    def explain_missing_recheck
      blocked = @detail[:blocked]
      @error = blocked ? { code: blocked, message: MESSAGES.fetch(blocked, REFUSED) } : { code: "RECHECK_REQUIRED", message: NO_RECHECK }
    end

    def proposal_failed(error)
      failure = Wms::ErrorMapper.call(error)
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})") if failure.status >= 500
      return render("ui/shared/fault", status: failure.status) if request.get? && failure.status >= 500

      @error = { code: failure.code, message: failure_message(failure) }
      # uncached: the row was read once at the start of this request, and its state may have changed since.
      ActiveRecord::Base.uncached { load_detail } unless HIDDEN.include?(failure.code)
      explain_missing_recheck if failure.code == "RECHECK_REQUIRED" && @detail[:rechecks].empty?
      render :show, status: failure.status
    rescue BusinessEngine::Error, ActiveRecord::ActiveRecordError => e
      Rails.logger.error("[wms] #{e.class} (cause: #{e.cause.class})")
      render "ui/shared/fault", status: :internal_server_error
    end
  end
end
