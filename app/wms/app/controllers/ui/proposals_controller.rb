module Ui
  # LLM-01 (ADR-DEV-025): the proposer confirms or cancels a proposal with the browser session and the CSRF token.
  # Only the id of the path is read; what is registered is what the server stored. The review screen is LLM-02, so a
  # success goes to the inbound screen and a failure is a short text that starts with the code.
  class ProposalsController < BaseController
    MESSAGES = InboundController::MESSAGES.merge(
      "NOT_FOUND" => "제안을 찾을 수 없습니다.",
      "PROPOSAL_CHANGED" => "제안 뒤 기준 값이 바뀌었습니다. 다시 제안하세요.",
      "PROPOSAL_CANCELLED" => "취소됐거나 서버 재기동으로 끝난 제안입니다. 다시 제안하세요.",
      "PROPOSAL_CONFIRMED" => "이미 확정된 제안입니다.",
      "PROPOSAL_EXPIRED" => "제안 후 30분이 지났습니다. 다시 제안하세요.",
      "BUSY" => "다른 작업과 겹쳤습니다. 잠시 뒤 다시 누르세요."
    ).freeze

    rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, with: :proposal_failed

    def confirm
      result = Wms::Proposals.confirm(principal, params[:id])
      finish("도착 등록 완료 · 도착 번호 #{result['arrival_id']} · 줄 번호 #{result['line_ids'].join(', ')}")
    end

    def cancel
      Wms::Proposals.cancel(principal, params[:id])
      finish("제안을 취소했습니다.")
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

    def finish(notice)
      flash[:inbound_notice] = notice
      redirect_to ui_inbound_path, status: :see_other
    end

    def proposal_failed(error)
      failure = Wms::ErrorMapper.call(error)
      server = failure.status >= 500 && failure.code != "BUSY"
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})") if server
      message = server ? "서버 오류로 처리하지 못했습니다. 관리자에게 알려 주세요." : MESSAGES.fetch(failure.code, "업무 규칙에 맞지 않아 거절됐습니다.")
      render plain: "#{failure.code} #{message}", status: failure.status
    end
  end
end
