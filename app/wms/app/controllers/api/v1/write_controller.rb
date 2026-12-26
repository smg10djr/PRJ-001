module Api
  module V1
    # P09-05: shared request handling of the eleven putaway, outbound and hold paths. A subclass declares its
    # engine command and fields like the P09-02 documents; this adds two checks made before the gateway:
    # user mode only (ADR-DEV-031 Q2) and, for the two task documents, a line limit (Q4).
    class WriteController < DocumentsController
      # Field names of the commands that take no lines.
      COMMAND = %w[request_key source_id effective_date].freeze
      DOCUMENT = %w[warehouse_id owner_id request_key lines].freeze
      # A flat command has no lines; a "lines" array is then only an unknown name (400), not a missing constant.
      LINE_FIELDS = [].freeze
      MAX_LINES = nil

      before_action :require_user_mode!

      private

      # Legacy mode has no acting user: no audit row could be written, so nothing opens there.
      def require_user_mode!
        render_error(403, "FORBIDDEN") unless Rails.configuration.x.wms.auth_mode == "user"
      end

      def parse_body
        body = super
        limit = self.class::MAX_LINES
        return body unless body && limit && body["lines"].is_a?(Array) && body["lines"].size > limit

        render_error(400, "LINES")
        nil
      end
    end
  end
end
