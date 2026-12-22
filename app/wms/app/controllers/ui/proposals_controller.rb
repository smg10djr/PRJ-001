module Ui
  # LLM-01 and LLM-02 (ADR-DEV-025): the user's own AI proposals. The list and the page of one proposal only read. The
  # confirm and cancel buttons post with the browser session and the CSRF token, and only the id of the path is read:
  # what is registered is what the server stored. A success redirects to the page of the proposal, so a reload never
  # posts again; a failure shows the same page with the reason and the state the proposal has now.
  class ProposalsController < BaseController
    # The confirm button must not be put under another page's click (clickjacking).
    content_security_policy { |policy| policy.frame_ancestors :none }
    before_action :harden_response

    ACTIONS = { "ARRIVAL_REGISTER" => "도착 등록" }.freeze
    MESSAGES = InboundController::MESSAGES.merge(
      "DENIED" => "이 제안의 창고·화주에 도착 등록 권한이 없습니다. 내용은 표시하지 않습니다.",
      "NOT_FOUND" => "제안을 찾을 수 없습니다.",
      "DOCUMENT_CONFLICT" => "같은 도착 문서 번호가 이미 있어 이 제안은 확정할 수 없습니다. 취소한 뒤 AI에게 다른 번호로 다시 제안하도록 요청하세요.",
      "CLOSED" => "제안의 업무일이 마감되어 지금은 확정할 수 없습니다.",
      "PROPOSAL_CHANGED" => "제안한 뒤 기준 값이 바뀌어 등록하지 않았습니다.",
      "PROPOSAL_CANCELLED" => "이미 끝난 제안입니다. 등록하지 않았습니다.",
      "PROPOSAL_CONFIRMED" => "이미 확정된 제안이라 취소할 수 없습니다.",
      "PROPOSAL_EXPIRED" => "제안 후 30분이 지났습니다. AI에게 다시 제안하도록 요청하세요."
    ).freeze
    # A lost answer: the work may or may not be committed. Pressing again is safe for both buttons.
    UNKNOWN = { "confirm" => "처리 결과를 확인하지 못했습니다. 아래 상태를 확인하세요. 확정 대기이면 다시 눌러도 한 번만 등록됩니다.",
                "cancel" => "처리 결과를 확인하지 못했습니다. 아래 상태를 확인하세요. 확정 대기이면 취소를 다시 누르세요." }.freeze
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
      Wms::Proposals.confirm(principal, params[:id])
      finish("도착 등록이 완료됐습니다.") # also true for a repeated press, which registers nothing new
    end

    def cancel
      Wms::Proposals.cancel(principal, params[:id])
      finish("제안을 취소했습니다. 등록된 도착은 없습니다.")
    end

    private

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

    def proposal_failed(error)
      failure = Wms::ErrorMapper.call(error)
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})") if failure.status >= 500
      return render("ui/shared/fault", status: failure.status) if request.get? && failure.status >= 500

      @error = { code: failure.code, message: failure_message(failure) }
      # uncached: the row was read once at the start of this request, and its state may have changed since.
      ActiveRecord::Base.uncached { load_detail } unless HIDDEN.include?(failure.code)
      render :show, status: failure.status
    rescue BusinessEngine::Error, ActiveRecord::ActiveRecordError => e
      Rails.logger.error("[wms] #{e.class} (cause: #{e.cause.class})")
      render "ui/shared/fault", status: :internal_server_error
    end
  end
end
