# Common frame of the screens (UI-DESIGN-01): grouped menu, search, theme, alerts and the user menu with the logout
# (POST with CSRF token). links: the screens the server allows. status: BaseController#shell_status, nil when it may not be read.
class UserBarComponent < ApplicationComponent
  GROUPS = [[nil, %w[/ui]], ["입고", %w[/ui/inbound /ui/putaway]], ["출고", %w[/ui/outbound /ui/exceptions]], ["재고", %w[/ui/stock /ui/holds /ui/count-evidences]],
            ["관리", %w[/ui/masters /ui/business-day /ui/audit-events /ui/scenarios /ui/proposals]]].freeze
  ICONS = { "/ui" => "layout-dashboard", "/ui/inbound" => "package-open", "/ui/putaway" => "forklift", "/ui/outbound" => "truck", "/ui/exceptions" => "triangle-alert",
            "/ui/stock" => "boxes", "/ui/holds" => "shield", "/ui/count-evidences" => "clipboard-check", "/ui/masters" => "database", "/ui/business-day" => "calendar-days",
            "/ui/audit-events" => "scroll-text", "/ui/scenarios" => "workflow", "/ui/proposals" => "sparkles", "/ui/system" => "shield" }.freeze
  TITLES = { "demo-operator" => "작업자", "demo-manager" => "관리자", "demo-viewer" => "조회" }.freeze

  def self.icon_for(path) = ICONS.fetch(path, "info")

  def initialize(subject:, logout_path:, links: [], status: nil)
    super()
    @links = [["현황", "/ui"], *links]
    @subject = subject
    @logout_path = logout_path
    @status = status
  end

  attr_reader :subject, :logout_path, :status

  # A screen that no group names goes to the last group.
  def menu_icon(path)
    return self.class.icon_for(path) unless custom_menu?(path)

    helpers.system_catalog.menu(path)[:icon]
  end

  def custom_menu?(path)
    helpers.respond_to?(:system_catalog) && helpers.system_catalog.custom? && Wms::SystemCatalog::SCREENS.key?(path)
  end

  def groups
    if helpers.respond_to?(:system_catalog) && helpers.system_catalog.custom?
      sections = GROUPS.to_h { |name, _| [name, []] }
      @links.each do |item|
        path = item.last
        section = custom_menu?(path) ? helpers.system_catalog.menu(path)[:section] : (path == "/ui" ? nil : "관리")
        sections.fetch(section) << item
      end
      sections.each_value { |items| items.sort_by! { |_, path| custom_menu?(path) ? helpers.system_catalog.menu(path)[:position] : Float::INFINITY } }
      return sections.reject { |_, items| items.empty? }.to_a
    end

    placed = GROUPS.flat_map(&:last)
    GROUPS.map { |name, paths| [name, paths.filter_map { |path| @links.find { |link| link.last == path } }] }
          .tap { |all| all.last.last.concat(@links.reject { |link| placed.include?(link.last) }) }.reject { |_name, items| items.empty? }
  end

  def counts
    return {} unless status

    { "/ui/inbound" => status[:inbound][:dock_lines], "/ui/putaway" => status[:inbound][:putaway_lines], "/ui/outbound" => status[:outbound][:open_lines],
      "/ui/exceptions" => alerts.count { |a| a[:kind] != :short } }.select { |_path, count| count.positive? }
  end

  def alerts = status ? status[:alerts] : []
  def title
    @title ||= (helpers.system_catalog.display_name if helpers.respond_to?(:system_catalog)) || TITLES.fetch(subject, "사용자")
  end
  def current?(path) = helpers.request.path == path || (path == "/ui/system" && helpers.request.path.start_with?("/ui/system/"))
end
