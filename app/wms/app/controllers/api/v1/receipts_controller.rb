module Api
  module V1
    # POST /api/v1/receipts : RECEIPT_CONFIRM (반입확정), one document with 1..100 lines.
    #
    # E1: only these fields are accepted from the client. authorize, business_day, approval and
    #     partial_policy are built by the server, so a request carrying anything else is refused.
    # E2: the engine runs outside any controller transaction.
    # E3: request_key and source_id come from the client and are sent again unchanged on a retry.
    #     The engine returns the stored result for the same content and REQUEST_CONFLICT otherwise.
    # E4: failures are turned into a response by Api::BaseController (Wms::ErrorMapper).
    class ReceiptsController < Api::BaseController
      FIELDS = %w[request_key source_id effective_date lines].freeze
      LINE_FIELDS = %w[arrival_line_id inspection_id confirmed_qty].freeze

      def create
        body = parse_body
        return unless body

        unknown = unknown_params(body)
        return render_error(400, "UNKNOWN_PARAM", params: unknown) if unknown.any?

        render json: Wms::EngineGateway.receipt_confirm(body, principal: principal)
      end

      private

      def parse_body
        body = JSON.parse(request.raw_post)
        return body if body.is_a?(Hash)

        render_error(400, "BAD_JSON")
        nil
      rescue JSON::ParserError
        render_error(400, "BAD_JSON")
        nil
      end

      # Names only, so the engine keeps the validation of values and of missing fields.
      def unknown_params(body)
        names = (body.keys - FIELDS).map(&:to_s)
        if body["lines"].is_a?(Array)
          body["lines"].each do |line|
            names.concat((line.keys - LINE_FIELDS).map { |key| "lines[].#{key}" }) if line.is_a?(Hash)
          end
        end
        names.uniq.first(20)
      end
    end
  end
end
