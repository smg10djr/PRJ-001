module Ui
  # Dev and demo login (L1~L5). Failures answer the same way whatever the reason (wrong secret, unknown user,
  # other issuer, DISABLED). Success and failure go to the server log only, never to auth_audit (L4).
  class SessionsController < BaseController
    # Memory store of its own: the test and development cache stores may be null stores, and ten tries a minute
    # is a fixed rule (L3). Keyed by the client address.
    ATTEMPT_STORE = ActiveSupport::Cache::MemoryStore.new
    skip_before_action :require_login!
    # Keyed by the socket address: request.remote_ip follows X-Forwarded-For from a loopback client (R-01).
    rate_limit to: 10, within: 1.minute, only: :create, store: ATTEMPT_STORE, by: -> { request.remote_addr },
               with: -> { head :too_many_requests }

    def new
      return redirect_to ui_root_path if Wms::DevLogin.principal_for(session, request_id: request.request_id)

      render :new
    end

    def create
      credential = nil
      user_id = Wms::DevLogin.authenticate(params[:subject], params[:dev_secret]) { |stamp| credential = stamp }
      unless user_id
        Wms::SystemActivity.record(:logins, nil, "로그인 실패")
        Rails.logger.info("[wms] browser login refused")
        @failed = true
        return render :new, status: :unprocessable_entity
      end

      reset_session # a new session id at every login (no session fixation)
      Wms::DevLogin.start_session!(session, user_id, credential: credential)
      Wms::SystemActivity.record(:logins, user_id, "로그인 성공")
      Rails.logger.info("[wms] browser login user_id=#{user_id}")
      redirect_to ui_root_path
    end

    def destroy
      Wms::SystemActivity.record(:logins, session["wms_uid"], "로그아웃") if session["wms_uid"]
      reset_session
      redirect_to ui_login_path
    end
  end
end
