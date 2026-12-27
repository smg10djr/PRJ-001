module Wms
  class SystemCatalog
    SCREENS = (MenuFinder::SCREENS + [{ name: "시나리오", path: "/ui/scenarios", actions: [] }]).index_by { |s| s[:path] }.freeze
    SECTIONS = %w[입고 출고 재고 관리].freeze

    def self.installed? = Sql.conn.table_exists?("sys_profile")

    def initialize(user_id)
      @user_id = user_id
      @installed = self.class.installed?
      @programs = {}
      @menus = {}
      return unless @installed

      # A fresh installation has no overrides. Fetch the profile and flags in one round trip.
      profile = Sql.one(<<~SQL, user_id)
        SELECT EXISTS(SELECT 1 FROM sys_program) AS programs, EXISTS(SELECT 1 FROM sys_menu) AS menus,
               p.label, p.restricted FROM (SELECT ? AS uid) u LEFT JOIN sys_profile p ON p.user_id=u.uid
      SQL
      @display_name = profile[:label].presence
      @programs = Sql.all("SELECT * FROM sys_program").index_by { |r| r[:path] } if [1, true].include?(profile[:programs])
      @menus = Sql.all("SELECT * FROM sys_menu").index_by { |r| r[:path] } if [1, true].include?(profile[:menus])
      if profile[:restricted] == 1
        @allowed = Sql.all("SELECT DISTINCT a.path FROM sys_access a JOIN sys_member m ON a.team_id=m.team_id WHERE m.user_id=?", user_id).pluck(:path)
      end
    end

    def accessible?(path)
      @programs.dig(path, :enabled) != 0 && @menus.dig(path, :enabled) != 0 && (!@allowed || @allowed.include?(path))
    end

    def links(items)
      items.filter_map do |label, path|
        next unless accessible?(path)

        [@menus.dig(path, :label) || label, path]
      end
    end

    def menu(path)
      @menus.fetch(path) do
        section, paths = UserBarComponent::GROUPS.find { |_, list| list.include?(path) }
        { label: SCREENS.fetch(path)[:name], section: section, position: (paths.index(path) + 1) * 10,
          icon: UserBarComponent.icon_for(path), enabled: 1 }
      end
    end

    def program(path) = @programs.fetch(path, { description: "", enabled: 1 })
    def custom? = @menus.any?

    attr_reader :display_name
  end
end
