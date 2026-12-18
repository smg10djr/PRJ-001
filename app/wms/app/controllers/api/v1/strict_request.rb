module Api
  module V1
    # P09-03 shared request handling of the evidence and audit paths. A request is read strictly:
    # one JSON object, a fixed list of fields, integer ids. Nothing here opens a transaction (E2) or
    # takes a server-owned value from the request (E1).
    module StrictRequest
      extend ActiveSupport::Concern

      # A request refused before the service is called (400). No audit row, no business row.
      class Rejected < StandardError
        attr_reader :status, :code, :params

        def initialize(status, code, params = nil)
          super(code)
          @status = status
          @code = code
          @params = params
        end
      end

      MAX_ID = 10**18 - 1 # at most 18 digits
      PATH_ID = /\A[1-9]\d{0,17}\z/

      included do
        rescue_from Rejected do |e|
          render_error(e.status, e.code, params: e.params)
        end
        before_action :require_user_mode!
      end

      private

      # Q4-A: legacy mode has no acting user, so none of these paths opens there.
      def require_user_mode!
        render_error(403, "FORBIDDEN") unless Rails.configuration.x.wms.auth_mode == "user"
      end

      # Same response as Api::BaseController#render_engine_failure, but a 5xx writes only the exception classes to the
      # log. A database error message carries the SQL text, and the SQL of this app has its values inlined (they can
      # be an identity or a source reference), so the message must not reach the log (IN03-32). The older
      # controllers keep the base behaviour.
      def render_engine_failure(error)
        failure = Wms::ErrorMapper.call(error)
        Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})") if failure.status >= 500
        render_error(failure.status, failure.code, line_no: failure.line_no)
      end

      def reject!(code, status = 400, params = nil) = raise(Rejected.new(status, code, params))

      # The body must be one JSON object. An empty body counts as {} only when `empty_ok`.
      def parse_object(empty_ok: false)
        raw = request.raw_post.to_s
        return {} if empty_ok && raw.strip.empty?

        body = JSON.parse(raw)
        reject!("BAD_JSON") unless body.is_a?(Hash)
        body
      rescue JSON::ParserError
        reject!("BAD_JSON")
      end

      # Names only (at most 20); the values are never echoed.
      def reject_unknown!(names, allowed)
        unknown = (names - allowed).map(&:to_s).uniq.first(20)
        reject!("UNKNOWN_PARAM", 400, unknown) if unknown.any?
      end

      # A JSON integer from 1 to 18 digits. Strings, floats, booleans, 0 and negatives are ID errors.
      def strict_id!(value)
        reject!("ID") unless value.is_a?(Integer) && value.between?(1, MAX_ID)
        value
      end

      def path_id!
        text = params[:id].to_s
        reject!("ID") unless PATH_ID.match?(text)
        Integer(text, 10)
      end

      # The BUSY rule of the engine gateway (at most 3 attempts, BUSY only), one service call per attempt.
      def with_busy_retry(action, &block) = Wms::EngineGateway.with_busy_retry(trace: SecureRandom.uuid, action: action, &block)
    end
  end
end
