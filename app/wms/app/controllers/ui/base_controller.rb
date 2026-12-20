module Ui
  # Browser screens. Everything here is behind the dev login (docs/20-spec/PRJ-001-P09-04-DevLogin-Design.md):
  # off or non-local requests answer 404 as if the paths did not exist, a missing or expired session goes to the login.
  class BaseController < ApplicationController
    before_action :require_dev_login!
    before_action :require_login!

    private

    attr_reader :principal
    helper_method :principal

    def require_dev_login!
      return if Wms::DevLogin.enabled? && Wms::DevLogin.loopback?(request.remote_addr)

      render plain: "Not Found", status: :not_found
    end

    def require_login!
      @principal = Wms::DevLogin.principal_for(session, request_id: request.request_id)
      return if @principal

      Wms::DevLogin.end_session!(session)
      redirect_to ui_login_path
    end
  end
end
