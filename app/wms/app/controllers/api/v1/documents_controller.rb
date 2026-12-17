module Api
  module V1
    # Shared request handling of the four pre-stock document endpoints (P09-02). A subclass only names its
    # engine command and its allowed fields; there is no route or parameter that picks the command (E1).
    #
    # E1: only the listed fields are accepted. authorize, business_day, approval, partial_policy and any other key
    #     are refused as UNKNOWN_PARAM before the engine is called.
    # E2: the engine runs outside any controller transaction.
    # E3: request_key is sent by the client and sent again unchanged on a retry.
    # E4: failures are turned into a response by Api::BaseController (Wms::ErrorMapper).
    class DocumentsController < Api::BaseController
      def create
        body = parse_body
        return unless body

        unknown = unknown_params(body)
        return render_error(400, "UNKNOWN_PARAM", params: unknown) if unknown.any?

        render json: Wms::EngineGateway.public_send(self.class::GATEWAY_METHOD, body, principal: principal)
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
        names = (body.keys - self.class::FIELDS).map(&:to_s)
        if body["lines"].is_a?(Array)
          body["lines"].each do |line|
            names.concat((line.keys - self.class::LINE_FIELDS).map { |key| "lines[].#{key}" }) if line.is_a?(Hash)
          end
        end
        names.uniq.first(20)
      end
    end
  end
end
