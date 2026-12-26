module Api
  module V1
    # P09-05: shared request handling of the eleven putaway, outbound and hold paths. A subclass declares its
    # engine command and fields like the P09-02 documents; this adds three checks made before the gateway:
    # user mode only (ADR-DEV-031 Q2), integers within 64 bits and, for the two task documents, a line limit (Q4).
    class WriteController < DocumentsController
      # Field names of the commands that take no lines.
      COMMAND = %w[request_key source_id effective_date].freeze
      DOCUMENT = %w[warehouse_id owner_id request_key lines].freeze
      # A flat command has no lines; a "lines" array is then only an unknown name (400), not a missing constant.
      LINE_FIELDS = [].freeze
      MAX_LINES = nil
      # The largest integer a column holds (SQLite integer, PostgreSQL bigint).
      MAX_INTEGER = 2**63 - 1

      before_action :require_user_mode!

      private

      # Legacy mode has no acting user: no audit row could be written, so nothing opens there.
      def require_user_mode!
        render_error(403, "FORBIDDEN") unless Rails.configuration.x.wms.auth_mode == "user"
      end

      def parse_body
        body = super
        return unless body

        # A larger integer fails in the database, but only after the engine has looked up the other numbers, so a
        # missing number (404) would answer differently from an existing one (500). Refused here, before any lookup.
        return refuse("RANGE") if oversized?(body)

        limit = self.class::MAX_LINES
        return refuse("LINES") if limit && body["lines"].is_a?(Array) && body["lines"].size > limit

        body
      end

      def oversized?(body)
        rows = [body, *Array.wrap(body["lines"]).grep(Hash)]
        rows.any? { |row| row.values.any? { |value| value.is_a?(Integer) && value > MAX_INTEGER } }
      end

      def refuse(code)
        render_error(400, code)
        nil
      end
    end
  end
end
