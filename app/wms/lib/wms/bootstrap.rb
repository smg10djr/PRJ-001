module Wms
  # D15. One-time creation of the first administrator. Refuses when wms_user is not empty. The system account
  # (issuer urn:wms:bootstrap) is created DISABLED; it only appears as the grantor. uq_bootstrap blocks a second run.
  module Bootstrap
    Result = Struct.new(:admin_user_id, :grant_ids)

    def self.call(issuer:, subject:, scopes:)
      raise ServiceError, "FIELDS" unless [issuer, subject].all? { |v| v.is_a?(String) && !v.strip.empty? }
      raise ServiceError, "SCOPE" if scopes.empty? || scopes.any? { |s| !(s.is_a?(Array) && s.size == 2 && s.all?(Integer)) }
      raise ServiceError, "RESERVED" if issuer == UserAdmin::RESERVED_ISSUER

      ActiveRecord::Base.transaction do
        raise ServiceError, "NOT_EMPTY" unless Sql.value("SELECT count(*) FROM wms_user").to_i.zero?

        now = Clock.now_ms
        # Never reuse a number that legacy evidence already holds as an actor (D6 numbering rule).
        base = [Sql.value("SELECT max(counted_by) FROM count_evidence").to_i, Sql.value("SELECT max(approved_by) FROM count_evidence").to_i].max
        system_id = Sql.insert("wms_user", user_id: base + 1, issuer: UserAdmin::RESERVED_ISSUER, subject: "system",
                                           status: "DISABLED", created_at: now, disabled_at: now)
        admin_id = Sql.insert("wms_user", user_id: base + 2, issuer: issuer, subject: subject, status: "ACTIVE", created_at: now)
        grants = scopes.uniq.map do |warehouse_id, owner_id|
          id = Sql.insert("scope_grant", user_id: admin_id, warehouse_id: warehouse_id, owner_id: owner_id,
                                         role_code: "USER_ADMIN", valid_from: now, granted_by: system_id)
          Audit.write!(kind: "GRANTED", action_code: "USER_ADMIN", actor_id: system_id, checked_user_id: admin_id,
                       grant_id: id, warehouse_id: warehouse_id, owner_id: owner_id, reason_code: "USER_ADMIN", channel: "OPS")
          id
        end
        Audit.write!(kind: "BOOTSTRAP", action_code: "BOOTSTRAP", actor_id: system_id, checked_user_id: admin_id,
                     reason_code: "BOOTSTRAP", channel: "OPS")
        Result.new(admin_id, grants)
      end
    rescue ActiveRecord::RecordNotUnique
      raise ServiceError, "ALREADY_BOOTSTRAPPED"
    rescue ActiveRecord::InvalidForeignKey
      raise ServiceError, "SCOPE"
    end
  end
end
