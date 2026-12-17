module Wms
  # The only writer of AUTH_AUDIT. Always INSERT, never REPLACE or DELETE (D10, checked by a static test).
  module Audit
    COLUMNS = %i[attempt_id kind actor_id checked_user_id action_code warehouse_id owner_id grant_id evidence_id
                 command_id doc_request_id decision reason_code policy_version channel agent_id occurred_at].freeze

    def self.write!(kind:, action_code:, attempt_id: SecureRandom.uuid, decision: "ALLOW", reason_code: "OK",
                    channel: "API", agent_id: nil, **ids)
      row = { attempt_id: attempt_id, kind: kind, action_code: action_code, decision: decision,
              reason_code: reason_code, policy_version: Roles::POLICY_VERSION, channel: channel,
              agent_id: agent_id, occurred_at: Clock.now_ms }.merge(ids)
      unknown = row.keys - COLUMNS
      raise ArgumentError, "unknown audit column #{unknown}" unless unknown.empty?

      Sql.insert("auth_audit", row.compact)
    end
  end
end
