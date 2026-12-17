module Wms
  # D11, D12, D17. Account and grant administration. Each method is one transaction and re-checks the actor inside it.
  #   global (GlobalAuthority, ACCOUNT_ADMIN): create_user!, disable!, enable!, any grant on any pair, USER_ADMIN grants.
  #   USER_ADMIN only: general-role grant!/revoke! on its own exact (warehouse, owner) pair; nothing else.
  #   nobody: self administration, ACCOUNT_ADMIN as a stored role.
  # Time is the server's (Wms::Clock). Rows are only inserted or conditionally updated.
  module UserAdmin
    RESERVED_ISSUER = "urn:wms:bootstrap".freeze

    class << self
      def create_user!(actor, issuer:, subject:)
        tx do
          require_global!(actor)
          raise ServiceError, "FIELDS" unless [issuer, subject].all? { |v| v.is_a?(String) && !v.strip.empty? }
          raise ServiceError, "RESERVED" if issuer == RESERVED_ISSUER

          id = next_user_id
          Sql.insert("wms_user", user_id: id, issuer: issuer, subject: subject, status: "ACTIVE", created_at: Clock.now_ms)
          Audit.write!(kind: "USER_CREATED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: id)
          id
        end
      rescue ActiveRecord::RecordNotUnique
        raise ServiceError, "USER_EXISTS"
      end

      def grant!(actor, user_id:, warehouse_id:, owner_id:, role:)
        tx do
          raise ServiceError, "RESERVED_ROLE" if role == "ACCOUNT_ADMIN"
          raise ServiceError, "ROLE" unless Roles.role?(role)
          require_admin!(actor, warehouse_id, owner_id, role)
          require_user_id!(user_id)
          raise ServiceError, "SELF_ADMIN" if actor == user_id
          raise ServiceError, "USER_STATE" unless Grants.active_user?(user_id)

          now = Clock.now_ms
          id = Sql.insert("scope_grant", user_id: user_id, warehouse_id: warehouse_id, owner_id: owner_id, role_code: role,
                                         valid_from: now, granted_by: actor)
          Audit.write!(kind: "GRANTED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: user_id, grant_id: id,
                       warehouse_id: warehouse_id, owner_id: owner_id, reason_code: role)
          id
        end
      rescue ActiveRecord::RecordNotUnique
        raise ServiceError, "GRANT_EXISTS"
      end

      def revoke!(actor, grant_id:)
        tx do
          grant = Sql.one("SELECT * FROM scope_grant WHERE grant_id=?", grant_id)
          raise ServiceError, "NOT_FOUND" unless grant
          require_admin!(actor, grant[:warehouse_id], grant[:owner_id], grant[:role_code])
          raise ServiceError, "SELF_ADMIN" if actor == grant[:user_id]

          revoke_row!(grant, actor)
          grant_id
        end
      end

      def disable!(actor, user_id:)
        tx do
          require_global!(actor)
          require_user_id!(user_id)
          raise ServiceError, "SELF_ADMIN" if actor == user_id
          target = Grants.user(user_id)
          raise ServiceError, "NOT_FOUND" unless target
          # The last global administrator cannot be lost here: the actor is itself an ACTIVE global administrator
          # and self-disable is refused, so at least the actor remains.
          now = Clock.now_ms
          changed = Sql.run("UPDATE wms_user SET status='DISABLED', disabled_at=? WHERE user_id=? AND status='ACTIVE'",
                            [now, target[:created_at]].max, user_id)
          raise ServiceError, "USER_STATE" unless changed == 1

          Sql.all("SELECT * FROM scope_grant WHERE user_id=? AND revoked_at IS NULL ORDER BY grant_id", user_id)
             .each { |grant| revoke_row!(grant, actor) }
          Audit.write!(kind: "USER_DISABLED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: user_id)
          user_id
        end
      end

      # Re-enabling never revives a grant (D11).
      def enable!(actor, user_id:)
        tx do
          require_global!(actor)
          require_user_id!(user_id)
          raise ServiceError, "SELF_ADMIN" if actor == user_id
          target = Grants.user(user_id)
          raise ServiceError, "NOT_FOUND" unless target
          raise ServiceError, "RESERVED" if target[:issuer] == RESERVED_ISSUER

          changed = Sql.run("UPDATE wms_user SET status='ACTIVE', disabled_at=NULL WHERE user_id=? AND status='DISABLED'", user_id)
          raise ServiceError, "USER_STATE" unless changed == 1

          Audit.write!(kind: "USER_ENABLED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: user_id)
          user_id
        end
      end

      private

      def tx(&block) = ActiveRecord::Base.transaction(&block)

      # Same rule as the evidence service: an id must be an Integer. A string such as "5" would otherwise slip past the
      # SELF_ADMIN comparison (5 != "5") and meet the database as a different value.
      def require_user_id!(user_id)
        raise ServiceError, "ID" unless user_id.is_a?(Integer)
      end

      # Account-level work: global authority only. A USER_ADMIN grant, on any pair, never counts here.
      def require_global!(actor)
        raise ServiceError, "DENIED" unless GlobalAuthority.account_admin?(actor)
      end

      # Grant work on one exact pair. Global authority may touch any pair and any general role; a USER_ADMIN holder
      # only the pair it holds and never the USER_ADMIN role itself. An empty set of grants never qualifies anyone.
      def require_admin!(actor, warehouse_id, owner_id, role)
        return if GlobalAuthority.account_admin?(actor)

        ok = role != "USER_ADMIN" && Grants.open_for(actor, warehouse_id, owner_id, "USER_ADMIN").any?
        raise ServiceError, "DENIED" unless ok
      end

      def next_user_id
        ids = Sql.value("SELECT max(user_id) FROM wms_user").to_i
        counted = Sql.value("SELECT max(counted_by) FROM count_evidence").to_i
        approved = Sql.value("SELECT max(approved_by) FROM count_evidence").to_i
        [ids, counted, approved].max + 1
      end

      def revoke_row!(grant, actor)
        now = [Clock.now_ms, grant[:valid_from]].max
        changed = Sql.run("UPDATE scope_grant SET revoked_at=?, revoked_by=? WHERE grant_id=? AND revoked_at IS NULL",
                          now, actor, grant[:grant_id])
        raise ServiceError, "GRANT_STATE" unless changed == 1

        Audit.write!(kind: "REVOKED", action_code: "USER_ADMIN", actor_id: actor, checked_user_id: grant[:user_id],
                     grant_id: grant[:grant_id], warehouse_id: grant[:warehouse_id], owner_id: grant[:owner_id],
                     reason_code: grant[:role_code])
      end
    end
  end
end
