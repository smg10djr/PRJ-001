module Api
  # JSON API base. Failure responses look like {"error": {"code": "...", "line_no": n}}.
  # Known limit: a body that is not valid UTF-8 is refused by Rails itself before this controller
  # runs, with its standard 400 page (HTML). Everything that reaches the controller is JSON.
  class BaseController < ActionController::API
    # The body is read as-is so that value types reach the engine unchanged (it checks them).
    wrap_parameters false

    MIN_TOKEN_LENGTH = 16
    MAX_BODY_BYTES = 1.megabyte

    before_action :authenticate!
    before_action :limit_body_size!

    rescue_from BusinessEngine::Error,
                ActiveRecord::RecordNotFound,
                ActiveRecord::StatementInvalid,
                ActiveRecord::RecordInvalid,
                Wms::ServiceError, with: :render_engine_failure
    private

    # Fail closed: without a usable token every call is refused. A blank or short token counts as
    # not configured. Placeholder for the real authentication, which is decided later.
    def authenticate!
      return authenticate_user! if Rails.configuration.x.wms.auth_mode == "user"

      authenticate_legacy!
    end

    # user mode: the verifier and the wms_user table only. There is no way to reach the shared token here.
    def authenticate_user!
      @principal = Wms::Authenticator.call(request)
      render_error(403, "FORBIDDEN") unless @principal.credential == accepted_credential
    rescue Wms::Auth::Invalid
      render_error(401, "UNAUTHORIZED")
    rescue Wms::Auth::Forbidden
      render_error(403, "FORBIDDEN")
    rescue Wms::Auth::Unavailable => e
      render_error(503, e.message == "AUTH_NOT_CONFIGURED" ? "AUTH_NOT_CONFIGURED" : "AUTH_UNAVAILABLE")
    end

    attr_reader :principal

    # ADR-DEV-025 A4: every API path takes API credentials. Only the proposal controller overrides this.
    def accepted_credential = "API"

    def authenticate_legacy!
      expected = Rails.configuration.x.wms.api_token.to_s
      return render_error(503, "AUTH_NOT_CONFIGURED") if expected.strip.length < MIN_TOKEN_LENGTH

      given = request.authorization.to_s[/\ABearer (.+)\z/, 1].to_s
      same = ActiveSupport::SecurityUtils.secure_compare(Digest::SHA256.hexdigest(given),
                                                         Digest::SHA256.hexdigest(expected))
      render_error(401, "UNAUTHORIZED") unless same
    end

    # Checked from the declared length, before the body is read. Documents are limited to 100 lines
    # by the engine, so a larger body is never a valid request.
    def limit_body_size!
      render_error(413, "PAYLOAD_TOO_LARGE") if request.content_length.to_i > MAX_BODY_BYTES
    end

    # A 5xx writes the classes and the mapped code only. A database error message carries the SQL text, and the SQL of this
    # app has its values inlined (they can be an identity or a source reference), so the message must not reach the log.
    def render_engine_failure(error)
      failure = Wms::ErrorMapper.call(error)
      Rails.logger.error("[wms] #{error.class} code=#{failure.code} (cause: #{error.cause.class})") if failure.status >= 500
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
