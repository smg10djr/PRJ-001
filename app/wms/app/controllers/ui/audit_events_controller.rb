module Ui
  # S3: audit events of one pair. Needs AUDIT_READ (AUDITOR). A refusal is recorded like the JSON path does.
  class AuditEventsController < BaseController
    include ReadScreen

    def index
      result = read_screen(parser: Wms::ReadParams.method(:audit), actions: ["AUDIT_READ"], refusal: Wms::AuditReadRefusal::ACTION) do |query|
        Wms::AuditQuery.call(**query)
      end
      @events = result&.fetch(:events)
      @next_path = result && next_page_path(:ui_audit_events_path, result[:next_before_id])
      @screen_state = @events.empty? ? :empty : :list if result
    end
  end
end
