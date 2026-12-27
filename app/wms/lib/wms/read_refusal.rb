module Wms
  # P09-04 API contract 2. The refusal row of a refused stock or evidence-list read. Same rule as AuditReadRefusal
  # (which stays unchanged): the controller decides, this object writes one DENIED row in its own transaction through
  # Wms::Audit.write!. The read objects never write. A successful read is never recorded (AU-07).
  module ReadRefusal
    # The *_CANDIDATES names (LLM-03, LLM-04) are the refused reads; the permission is the command they prepare (R18).
    # MASTER_WRITE (ADR-DEV-034) is the one refused write recorded here: it has no engine command that would record it.
    ACTIONS = %w[STOCK_READ EVIDENCE_LIST ARRIVAL_CANDIDATES INBOUND_CANDIDATES INSPECTION_CANDIDATES RECEIPT_CANDIDATES MASTER_WRITE].freeze

    module_function

    # A transaction opened by someone else would roll the refusal row back with it, and a read object must not run
    # inside one either (E2). That is a server fault, not a caller fault.
    def ensure_no_outer_transaction!
      raise BusinessEngine::Error, "OUTER_TRANSACTION" if ActiveRecord::Base.connection.transaction_open?
    end

    # The pair is recorded only when the warehouse and the party really exist, otherwise it is NULL. A failure only
    # raises the alarm; the caller keeps the refusal. Returns true when the row was written.
    def record!(principal, warehouse_id, owner_id, action:, trace: SecureRandom.uuid)
      raise ArgumentError, "unknown action #{action}" unless ACTIONS.include?(action)

      real = Sql.value("SELECT 1 FROM warehouse WHERE warehouse_id=?", warehouse_id) &&
             Sql.value("SELECT 1 FROM party WHERE party_id=?", owner_id)
      ActiveRecord::Base.transaction do
        Audit.write!(kind: "DENIED", action_code: action, decision: "DENY", reason_code: "NO_GRANT",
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
