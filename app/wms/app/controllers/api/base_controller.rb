module Api
  # JSON API base. Failure responses always look like {"error": {"code": "...", "line_no": n}}.
  class BaseController < ActionController::API
    # The body is read as-is so that value types reach the engine unchanged (it checks them).
    wrap_parameters false

    before_action :authenticate!

    rescue_from BusinessEngine::Error,
                ActiveRecord::RecordNotFound,
                ActiveRecord::StatementInvalid,
                ActiveRecord::RecordInvalid, with: :render_engine_failure

    private

    # Fail closed: without a configured token every call is refused.
    def authenticate!
      expected = Rails.configuration.x.wms.api_token.to_s
      return render_error(503, "AUTH_NOT_CONFIGURED") if expected.empty?

      given = request.authorization.to_s[/\ABearer (.+)\z/, 1].to_s
      same = ActiveSupport::SecurityUtils.secure_compare(Digest::SHA256.hexdigest(given),
                                                         Digest::SHA256.hexdigest(expected))
      render_error(401, "UNAUTHORIZED") unless same
    end

    def render_engine_failure(error)
      failure = Wms::ErrorMapper.call(error)
      if failure.status >= 500
        Rails.logger.error("[wms] #{error.class}: #{error.message} (cause: #{error.cause.class})")
      end
      render_error(failure.status, failure.code, line_no: failure.line_no)
    end

    def render_error(status, code, line_no: nil, params: nil)
      body = { code: code }
      body[:line_no] = line_no if line_no
      body[:params] = params if params
      render json: { error: body }, status: status
    end
  end
end
