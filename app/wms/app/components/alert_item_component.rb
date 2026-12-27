# One row of the "확인 필요" list, in the bell and on the home page. alert: { kind:, title:, text:, line: (of the exception screen) } of Wms::DashboardQuery.alerts.
class AlertItemComponent < ApplicationComponent
  KINDS = { short: ["boxes", "bg-error/10 text-error", "/ui/outbound"], case: ["triangle-alert", "bg-error/10 text-error", "/ui/exceptions"],
            count: ["clipboard-check", "bg-warning/10 text-warning", "/ui/exceptions"], failed: ["triangle-alert", "bg-warning/10 text-warning", "/ui/exceptions"] }.freeze

  with_collection_parameter :alert

  def initialize(alert:)
    super()
    @alert = alert
    @icon, @tone, @path = KINDS.fetch(alert[:kind])
    @path += "?line=#{alert[:line]}" if alert[:line]
  end

  attr_reader :alert, :icon, :tone, :path
end
