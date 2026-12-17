module Wms
  # Owner of the register / approve / cancel transactions for count evidence. It calls CountEvidenceStore and
  # writes the audit row in the same transaction. The grant used is pinned and recorded (D8).
  #
  # D19: every method runs through `guarded`, the single boundary of one request. A permission or duty refusal
  # raises Denied inside the transaction (so nothing is stored), and only after the transaction has ended does
  # `guarded` write one DENIED row in a new transaction and re-raise the original error. A refusal row never names
  # an evidence or command number that was rolled back, and never a pair that is not a real warehouse/owner.
  # If that write fails the original refusal stands and an alarm is raised (Wms::Ops). Business failures and system
  # faults go to the ops log instead and never become DENIED rows (D18).
  module EvidenceService
    REASON = /\A[A-Z][A-Z0-9_]{0,39}\z/

    # Carries one permission/duty refusal out of the transaction. `original` is what the caller finally receives.
    class Denied < StandardError
      attr_reader :reason, :pair, :evidence_id, :original

      def initialize(reason, original, pair: nil, evidence_id: nil)
        super(reason)
        @reason = reason
        @original = original
        @pair = pair
        @evidence_id = evidence_id
      end
    end

    class << self
      def register(principal, purpose:, issuer:, source_ref:, counted_qty:, hold_id: nil, check_id: nil)
        guarded(principal, "EVIDENCE_REGISTER") do
          # The store coerces "5" to 5, but the scope check below reads only Integers; refuse anything else first so
          # a mistyped id can never skip the pair check and reach the source lookup.
          raise BusinessEngine::Error, "ID" unless [hold_id, check_id].compact.all?(Integer)

          # The permission is decided from the real scope BEFORE the store looks at the source, so a caller without a
          # grant never learns whether (issuer, source_ref) already exists, nor under which pair.
          pair = scope_of(purpose, hold_id, check_id)
          allowed = pair ? Grants.open_for(principal.user_id, *pair, "EVIDENCE_REGISTER").any? : Grants.any_open?(principal.user_id, "EVIDENCE_REGISTER")
          raise denied("NO_GRANT", pair: pair) unless allowed

          existed = Sql.value("SELECT evidence_id FROM count_evidence WHERE issuer=? AND source_ref=?", issuer, source_ref)
          id = BusinessEngine::CountEvidenceStore.register(purpose: purpose, issuer: issuer, source_ref: source_ref,
                 counted_qty: counted_qty, counted_by: principal.user_id, hold_id: hold_id, check_id: check_id)
          row = BusinessEngine::CountEvidenceStore.fetch(id)
          grant = pick_grant!(principal, row, "EVIDENCE_REGISTER")
          audit!("REGISTERED", principal, grant, row) unless existed
          id
        end
      end

      def approve(principal, evidence_id)
        guarded(principal, "EVIDENCE_APPROVE") do
          row = BusinessEngine::CountEvidenceStore.fetch(evidence_id)
          raise BusinessEngine::Error, "EVIDENCE_REQUIRED" unless row
          grant = pick_grant!(principal, row, "EVIDENCE_APPROVE")
          raise denied("SELF_APPROVAL", ServiceError.new("SELF_APPROVAL"), row: row) if row[:counted_by] == principal.user_id

          BusinessEngine::CountEvidenceStore.approve(evidence_id, approver_id: principal.user_id,
            grant_id: grant[:grant_id], permission: ->(_action, _actor, _scope) { true })
          audit!("APPROVAL_COMMITTED", principal, grant, row)
          evidence_id
        end
      end

      def cancel(principal, evidence_id, reason:)
        raise ServiceError, "REASON" unless reason.is_a?(String) && REASON.match?(reason)

        guarded(principal, "EVIDENCE_CANCEL") do
          row = BusinessEngine::CountEvidenceStore.fetch(evidence_id)
          raise BusinessEngine::Error, "EVIDENCE_REQUIRED" unless row
          grant = pick_grant!(principal, row, "EVIDENCE_CANCEL")
          BusinessEngine::CountEvidenceStore.cancel(evidence_id, actor_id: principal.user_id,
            permission: ->(_action, _actor, _scope) { true })
          audit!("CANCELLED", principal, grant, row, reason: reason)
          evidence_id
        end
      end

      private

      # The one recording boundary of a service request.
      def guarded(principal, action)
        # Like the engine (E2): inside someone else's transaction a refusal row would be rolled back together with it,
        # and the "after the transaction ended" recording point would not exist.
        raise BusinessEngine::Error, "OUTER_TRANSACTION" if ActiveRecord::Base.connection.transaction_open?

        trace = SecureRandom.uuid
        refusal = nil
        begin
          return ActiveRecord::Base.transaction { yield }
        rescue Denied => e
          refusal = e # the transaction is already rolled back here
        rescue BusinessEngine::Error, ServiceError => e
          ErrorMapper.system_code?(e.message) ? Ops.system_fault(trace: trace, action: action, error: e) : Ops.business_rejection(trace: trace, action: action, code: e.message)
          raise
        rescue StandardError => e
          Ops.system_fault(trace: trace, action: action, error: e)
          raise
        end
        record_refusal(principal, action, refusal, trace)
        raise refusal.original
      end

      def record_refusal(principal, action, refusal, trace)
        pair = refusal.pair if refusal.pair && Sql.value("SELECT 1 FROM warehouse WHERE warehouse_id=?", refusal.pair[0]) &&
                               Sql.value("SELECT 1 FROM party WHERE party_id=?", refusal.pair[1])
        ids = refusal.evidence_id && Sql.value("SELECT 1 FROM count_evidence WHERE evidence_id=?", refusal.evidence_id) ? { evidence_id: refusal.evidence_id } : {}
        ActiveRecord::Base.transaction do
          Audit.write!(kind: "DENIED", action_code: action, decision: "DENY", reason_code: refusal.reason,
                       actor_id: principal.user_id, warehouse_id: pair&.first, owner_id: pair&.last,
                       channel: principal.channel, **ids)
        end
      rescue StandardError => e
        Ops.alarm("DENIED_AUDIT_WRITE_FAILED", trace: trace, error_class: e.class.name)
      end

      def denied(reason, original = BusinessEngine::Error.new("DENIED"), pair: nil, row: nil)
        Denied.new(reason, original, pair: pair || (row && [row[:warehouse_id], row[:owner_id]]), evidence_id: row&.dig(:evidence_id))
      end

      # The warehouse/owner a register request would touch, read from the hold or check without registering anything.
      # nil when it cannot be determined (the store then answers with its own business error).
      def scope_of(purpose, hold_id, check_id)
        row = case purpose
              when "SHORTAGE_COUNT"
                Sql.one("SELECT s.warehouse_id, s.owner_id FROM stock_hold h JOIN stock_slice s ON s.slice_id=h.slice_id WHERE h.hold_id=?", hold_id) if hold_id.is_a?(Integer)
              when "MISSING"
                Sql.one("SELECT k.warehouse_id, k.owner_id FROM outbound_check c JOIN stock_commitment k ON k.commitment_id=c.commitment_id WHERE c.check_id=?", check_id) if check_id.is_a?(Integer)
              end
        row && [row[:warehouse_id], row[:owner_id]]
      end

      # Lowest grant_id when several roles qualify.
      def pick_grant!(principal, row, action)
        grant = Grants.open_for(principal.user_id, row[:warehouse_id], row[:owner_id], action).first
        raise denied("NO_GRANT", row: row) unless grant

        grant
      end

      def audit!(kind, principal, grant, row, reason: "OK")
        Audit.write!(kind: kind, action_code: kind == "APPROVAL_COMMITTED" ? "EVIDENCE_APPROVE" : action_for(kind),
                     actor_id: principal.user_id, checked_user_id: principal.user_id, grant_id: grant[:grant_id],
                     warehouse_id: row[:warehouse_id], owner_id: row[:owner_id], evidence_id: row[:evidence_id],
                     reason_code: reason, channel: principal.channel)
      end

      def action_for(kind) = { "REGISTERED" => "EVIDENCE_REGISTER", "CANCELLED" => "EVIDENCE_CANCEL" }.fetch(kind)
    end
  end
end
