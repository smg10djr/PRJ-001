module Wms
  class SystemAdmin
    PAGES = {
      "users" => "사용자관리", "groups" => "그룹관리", "members" => "그룹별 사용자관리",
      "menus" => "메뉴관리", "programs" => "프로그램관리", "permissions" => "그룹별 메뉴·기능권한",
      "scopes" => "창고·화주 권한관리", "effective" => "사용자별 최종 권한", "codes" => "공통코드관리",
      "departments" => "부서관리", "notices" => "공지사항관리", "logins" => "로그인 이력조회", "visits" => "메뉴 접속이력", "history" => "변경이력"
    }.freeze
    OPERATIONS = {
      "users" => %w[create rename disable enable], "groups" => %w[team rename_team delete_team],
      "members" => %w[join leave assign unassign], "menus" => %w[menu], "programs" => %w[program],
      "permissions" => %w[permissions add_paths remove_paths roles], "scopes" => %w[grant revoke unrestricted], "codes" => %w[code],
      "departments" => %w[department], "notices" => %w[notice]
    }.freeze

    def initialize(actor, params)
      @actor = actor
      @params = params
    end

    def save!(page)
      op = field(:operation)
      raise ServiceError, "FIELDS" unless OPERATIONS.fetch(page, []).include?(op)

      ActiveRecord::Base.uncached do
        ActiveRecord::Base.transaction do
          raise ServiceError, "DENIED" unless GlobalAuthority.account_admin?(@actor)
          target = apply(op)
          Sql.insert("sys_event", actor_id: @actor, operation: op, target: target.to_s, occurred_at: Clock.now_ms)
        end
      end
    end

    private

    def apply(op)
      case op
      when "create"
        subject = field(:subject)
        raise ServiceError, "RESERVED" if GlobalAuthority.configured?(DevLogin::ISSUER, subject)
        id = UserAdmin.create_user!(@actor, issuer: DevLogin::ISSUER, subject: subject)
        profile(id)
      when "disable" then UserAdmin.disable!(@actor, user_id: user)
      when "enable" then UserAdmin.enable!(@actor, user_id: user)
      when "rename"
        profile(user)
      when "department"
        parent = field(:parent, optional: true).presence
        SystemDirectory.department(field(:code), field(:label), parent, flag)
      when "notice"
        SystemDirectory.notice(@params[:notice_id].present? ? number(:notice_id) : nil, field(:title), @params[:body], flag, @actor)
      when "unrestricted"
        raise ServiceError, "IN_USE" if Sql.value("SELECT 1 FROM sys_member WHERE user_id=?", user)
        Sql.run("UPDATE sys_profile SET restricted=0 WHERE user_id=?", user)
        user
      when "team" then Sql.insert("sys_team", name: field(:label))
      when "rename_team"
        group
        Sql.run("UPDATE sys_team SET name=? WHERE id=?", field(:label), team)
        team
      when "delete_team"
        raise ServiceError, "IN_USE" if group.members.any?
        group.change([], [])
        Sql.run("DELETE FROM sys_team WHERE id=?", team)
        team
      when "join", "leave"
        entry = scope
        op == "join" ? group.join(entry) : group.leave(entry)
        "그룹 #{team} · 사용자 #{user} · #{field(:pair)}"
      when "assign", "unassign"
        ids = choices(:selected)
        raise ServiceError, "SELECT" if ids.empty?
        ids.each do |id|
          raise ServiceError, "FIELDS" unless /\A[1-9]\d{0,15}\z/.match?(id)
          entry = scope(checked_user(id.to_i))
          op == "assign" ? group.join(entry) : group.leave(entry)
        end
        "그룹 #{team} · #{field(:pair)} · 사용자 #{ids.join(', ')}"
      when "add_paths", "remove_paths", "roles"
        selected = choices(:selected)
        raise ServiceError, "SELECT" if op != "roles" && selected.empty?
        raise ServiceError, "FIELDS" unless (selected - SystemCatalog::SCREENS.keys).empty?
        paths = group.paths
        paths |= selected if op == "add_paths"
        paths -= selected if op == "remove_paths"
        roles = op == "roles" ? choices(:roles) : group.roles
        group.change(roles, paths)
        "그룹 #{team} · #{(roles + paths).join(', ')}"
      when "permissions"
        roles = choices(:roles)
        paths = choices(:paths)
        group.change(roles, paths)
        "그룹 #{team} · #{(roles + paths).join(', ')}"
      when "grant" then UserAdmin.grant!(@actor, **scope, role: field(:role))
      when "revoke"
        id = number(:grant_id)
        row = Sql.one("SELECT * FROM scope_grant WHERE grant_id=?", id)
        raise ServiceError, "NOT_FOUND" unless row
        raise ServiceError, "IN_USE" if SystemGroups.required?(row, row[:role_code])
        UserAdmin.revoke!(@actor, grant_id: id)
      when "menu", "program" then configure_screen(op)
      when "code" then save_code
      end
    end

    def configure_screen(op)
      path = field(:path)
      raise ServiceError, "FIELDS" unless SystemCatalog::SCREENS.key?(path)
      if op == "program"
        Sql.run(<<~SQL, path, field(:description, optional: true), flag)
          INSERT INTO sys_program VALUES(?,?,?) ON CONFLICT(path) DO UPDATE SET description=excluded.description,enabled=excluded.enabled
        SQL
      else
        section, icon = field(:section), field(:icon)
        raise ServiceError, "FIELDS" unless SystemCatalog::SECTIONS.include?(section) && UserBarComponent::ICONS.value?(icon)
        Sql.run(<<~SQL, path, field(:label), section, number(:position), icon, flag)
          INSERT INTO sys_menu VALUES(?,?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET label=excluded.label,
           section=excluded.section,position=excluded.position,icon=excluded.icon,enabled=excluded.enabled
        SQL
      end
      path
    end

    def save_code
      category = field(:category)
      code = field(:code, optional: true)
      raise ServiceError, "FIELDS" unless [category, code].reject(&:empty?).all? { |v| /\A[A-Z0-9_]{1,32}\z/.match?(v) }
      if code.present? && !Sql.value("SELECT 1 FROM sys_code WHERE category=? AND code=''", category)
        raise ServiceError, "CATEGORY"
      end
      Sql.run(<<~SQL, category, code, field(:label), number(:position), flag)
        INSERT INTO sys_code VALUES(?,?,?,?,?) ON CONFLICT(category,code) DO UPDATE SET
          label=excluded.label,position=excluded.position,enabled=excluded.enabled
      SQL
      [category, code].join("/")
    end

    def profile(id)
      if @params.key?(:label)
        Sql.run("INSERT INTO sys_profile(user_id,label) VALUES(?,?) ON CONFLICT(user_id) DO UPDATE SET label=excluded.label", id, field(:label, optional: true))
      end
      SystemDirectory.staff(id, field(:department, optional: true)) if @params.key?(:department)
      id
    end

    def user = checked_user(number(:user_id))

    def checked_user(id)
      raise ServiceError, "SELF_ADMIN" if id == @actor
      row = Grants.user(id)
      raise ServiceError, "NOT_FOUND" if !row || row[:issuer] == UserAdmin::RESERVED_ISSUER
      id
    end

    def team = number(:team_id)
    def group = @group ||= SystemGroups.new(@actor, team)

    def scope(id = user)
      w, o = field(:pair).split(":").map { |n| Integer(n, 10, exception: false) }
      pair = { warehouse_id: w, owner_id: o }
      raise ServiceError, "FIELDS" unless w && o && "#{w}:#{o}" == field(:pair)
      raise ServiceError, "FIELDS" unless %w[leave unassign].include?(@params[:operation]) || BusinessEngine::BusinessDays.scopes.include?(pair)
      pair.merge(user_id: id)
    end

    def field(key, optional: false)
      value = @params[key]
      raise ServiceError, "FIELDS" unless value.is_a?(String) && value.size <= 100 && (optional || value.present?)
      value.strip
    end

    def number(key)
      value = field(key)
      raise ServiceError, "FIELDS" unless /\A\d{1,16}\z/.match?(value)
      value.to_i
    end

    def flag
      raise ServiceError, "FIELDS" unless %w[0 1].include?(field(:enabled))
      field(:enabled).to_i
    end

    def choices(key)
      values = @params[key] || []
      raise ServiceError, "FIELDS" unless values.is_a?(Array) && values.all?(String)
      values.uniq
    end
  end
end
