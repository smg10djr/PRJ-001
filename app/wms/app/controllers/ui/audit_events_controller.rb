module Ui
  # S3: audit events of one pair. Needs AUDIT_READ (AUDITOR). A refusal is recorded like the JSON path does.
  class AuditEventsController < BaseController
    include ReadScreen

    REASONS = SystemHelper::ROLE_LABELS.merge(Wms::CodeNames::AUDIT_REASON).freeze # the reason of a grant is its role

    def index
      result = read_screen(parser: ->(raw) { Wms::ReadParams.audit(korean_days(raw)) }, actions: ["AUDIT_READ"], refusal: Wms::AuditReadRefusal::ACTION) do |query|
        Wms::AuditQuery.call(**query)
      end
      @events = result && result[:events].map { |event| named_event(event) }
      @next_path = result && next_page_path(:ui_audit_events_path, result[:next_before_id])
      @screen_state = @events.empty? ? :empty : :list if result
    end

    private

    # U-04: a day typed on the screen is a Korean day and the last day is included. Anything that is not a day goes on as it is,
    # so an old link with a UTC instant still works and a bad value is refused by ReadParams.
    def korean_days(raw)
      raw.merge(raw.slice("from", "to").to_h { |name, value| [name, day_start(value, name == "to" ? 1 : 0)] })
    end

    def day_start(value, plus)
      return value unless value.is_a?(String) && value.match?(/\A\d{4}-\d{2}-\d{2}\z/)

      day = Date.iso8601(value) + plus
      Time.new(day.year, day.month, day.day, 0, 0, 0, "+09:00").utc.strftime("%Y-%m-%dT%H:%M:%SZ")
    rescue Date::Error
      value
    end

    def named_event(event)
      event.merge(occurred_at: Wms::CodeNames.korean_time(event[:occurred_at]), kind: Wms::CodeNames.named(Wms::CodeNames::AUDIT_KIND, event[:kind]),
                  action_code: Wms::CodeNames.named(Wms::CodeNames::ACTION, event[:action_code]), decision: Wms::CodeNames.named(Wms::CodeNames::AUDIT_DECISION, event[:decision]),
                  reason_code: Wms::CodeNames.named(REASONS, event[:reason_code]), channel: Wms::CodeNames.named(Wms::CodeNames::CHANNEL, event[:channel]))
    end
  end
end
