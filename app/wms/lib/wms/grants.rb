module Wms
  # Reads of the current user/grant state. Always from the database, never cached (D12).
  module Grants
    def self.user(user_id) = Sql.one("SELECT * FROM wms_user WHERE user_id=?", user_id)

    def self.active_user?(user_id) = user(user_id)&.dig(:status) == "ACTIVE"

    # Open grants of a user on one warehouse/owner pair that allow `action`, lowest grant_id first.
    def self.open_for(user_id, warehouse_id, owner_id, action)
      roles = Roles.roles_for(action)
      return [] if roles.empty?

      Sql.all(<<~SQL, user_id, warehouse_id, owner_id, *roles)
        SELECT g.* FROM scope_grant g JOIN wms_user u ON u.user_id=g.user_id
        WHERE g.user_id=? AND g.warehouse_id=? AND g.owner_id=? AND g.revoked_at IS NULL AND u.status='ACTIVE'
          AND g.role_code IN (#{(['?'] * roles.size).join(',')})
        ORDER BY g.user_id, g.grant_id
      SQL
    end

    # Any open grant of `action` for the user, on any pair (account-level administration).
    def self.any_open?(user_id, action)
      roles = Roles.roles_for(action)
      !Sql.value(<<~SQL, user_id, *roles).nil?
        SELECT 1 FROM scope_grant g JOIN wms_user u ON u.user_id=g.user_id
        WHERE g.user_id=? AND g.revoked_at IS NULL AND u.status='ACTIVE'
          AND g.role_code IN (#{(['?'] * roles.size).join(',')}) LIMIT 1
      SQL
    end
  end
end
