module Wms
  # P09-03 Q8-A. The refusal row of a refused audit read (API contract 6). The controller decides; this object writes.
  # It is the only write of the audit read path and goes through Wms::Audit.write! (the single writer of AUTH_AUDIT).
  # The read itself (Wms::AuditQuery) never writes. A successful read is never recorded (AU-07).
  module AuditReadRefusal
    ACTION = "AUDIT_READ".freeze

    module_function

    # Like EvidenceService: a transaction opened by someone else would roll the refusal row back with it and there
    # would be no "after the decision" moment. That is a server fault, not a caller fault.
    def ensure_no_outer_transaction!
      raise BusinessEngine::Error, "OUTER_TRANSACTION" if ActiveRecord::Base.connection.transaction_open?
    end

    # One DENIED row in its own transaction. The pair is recorded only when the warehouse and the party really exist
    # (same rule as EvidenceService.record_refusal), otherwise it is NULL. A failure only raises the alarm: the caller
    # keeps the refusal. Returns true when the row was written.
    def record!(principal, warehouse_id, owner_id, trace: SecureRandom.uuid)
      real = Sql.value("SELECT 1 FROM warehouse WHERE warehouse_id=?", warehouse_id) &&
             Sql.value("SELECT 1 FROM party WHERE party_id=?", owner_id)
      ActiveRecord::Base.transaction do
        Audit.write!(kind: "DENIED", action_code: ACTION, decision: "DENY", reason_code: "NO_GRANT",
                     actor_id: principal.user_id, warehouse_id: real ? warehouse_id : nil, owner_id: real ? owner_id : nil,
                     channel: principal.channel)
      end
      true
    rescue StandardError => e
      Ops.alarm("DENIED_AUDIT_WRITE_FAILED", trace: trace, error_class: e.class.name)
      false
    end
  end
end
