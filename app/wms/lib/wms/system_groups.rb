module Wms
  # Group changes run inside SystemAdmin's transaction. Existing direct grants never become group property.
  class SystemGroups
    def initialize(actor, team_id)
      @actor = actor
      @team = team_id
      raise ServiceError, "NOT_FOUND" unless Sql.value("SELECT id FROM sys_team WHERE id=?", @team)
    end

    def members = Sql.all("SELECT user_id,warehouse_id,owner_id FROM sys_member WHERE team_id=?", @team)
    def roles = Sql.all("SELECT role FROM sys_role WHERE team_id=?", @team).pluck(:role)
    def paths = Sql.all("SELECT path FROM sys_access WHERE team_id=?", @team).pluck(:path)

    def join(scope)
      check!(scope)
      Sql.insert("sys_member", scope.merge(team_id: @team))
      Sql.run("INSERT INTO sys_profile(user_id,restricted) VALUES(?,1) ON CONFLICT(user_id) DO UPDATE SET restricted=1", scope[:user_id])
      roles.each { |role| add(scope, role) }
    end

    def leave(scope)
      check!(scope)
      count = Sql.run("DELETE FROM sys_member WHERE team_id=? AND user_id=? AND warehouse_id=? AND owner_id=?", @team, *scope.values_at(:user_id, :warehouse_id, :owner_id))
      raise ServiceError, "NOT_FOUND" unless count == 1
      roles.each { |role| remove(scope, role) }
    end

    def change(new_roles, new_paths)
      raise ServiceError, "FIELDS" unless (new_roles - Roles::MAP.keys).empty? && (new_paths - SystemCatalog::SCREENS.keys).empty?
      affected = members
      affected.each { |scope| check!(scope) }
      old_roles = roles
      (old_roles - new_roles).each do |role|
        Sql.run("DELETE FROM sys_role WHERE team_id=? AND role=?", @team, role)
        affected.each { |scope| remove(scope, role) }
      end
      (new_roles - old_roles).each do |role|
        Sql.insert("sys_role", team_id: @team, role: role)
        affected.each { |scope| add(scope, role) }
      end
      Sql.run("DELETE FROM sys_access WHERE team_id=?", @team)
      new_paths.each { |path| Sql.insert("sys_access", team_id: @team, path: path) }
    end

    def self.required?(scope, role)
      Sql.value(<<~SQL, *scope.values_at(:user_id, :warehouse_id, :owner_id), role)
        SELECT 1 FROM sys_member m JOIN sys_role r ON m.team_id=r.team_id
        WHERE m.user_id=? AND m.warehouse_id=? AND m.owner_id=? AND r.role=? LIMIT 1
      SQL
    end

    private

    def check!(scope)
      raise ServiceError, "SELF_ADMIN" if scope[:user_id] == @actor
      raise ServiceError, "USER_STATE" unless Grants.active_user?(scope[:user_id])
    end

    def current(scope, role)
      Sql.value("SELECT grant_id FROM scope_grant WHERE user_id=? AND warehouse_id=? AND owner_id=? AND role_code=? AND revoked_at IS NULL",
                *scope.values_at(:user_id, :warehouse_id, :owner_id), role)
    end

    def add(scope, role)
      return if current(scope, role)

      id = UserAdmin.grant!(@actor, **scope, role: role)
      Sql.insert("sys_managed", grant_id: id)
    end

    def remove(scope, role)
      return if self.class.required?(scope, role)

      id = current(scope, role)
      UserAdmin.revoke!(@actor, grant_id: id) if id && Sql.value("SELECT 1 FROM sys_managed WHERE grant_id=?", id)
    end
  end
end
