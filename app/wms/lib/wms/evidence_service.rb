module Wms
  # Owner of the register / approve / cancel transactions for count evidence. It calls CountEvidenceStore and
  # writes the audit row in the same transaction. The grant used is pinned and recorded (D8).
  module EvidenceService
    REASON = /\A[A-Z][A-Z0-9_]{0,39}\z/

    class << self
      def register(principal, purpose:, issuer:, source_ref:, counted_qty:, hold_id: nil, check_id: nil)
        ActiveRecord::Base.transaction do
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
        ActiveRecord::Base.transaction do
          row = BusinessEngine::CountEvidenceStore.fetch(evidence_id)
          raise BusinessEngine::Error, "EVIDENCE_REQUIRED" unless row
          grant = pick_grant!(principal, row, "EVIDENCE_APPROVE")
          raise ServiceError, "SELF_APPROVAL" if row[:counted_by] == principal.user_id

          BusinessEngine::CountEvidenceStore.approve(evidence_id, approver_id: principal.user_id,
            grant_id: grant[:grant_id], permission: ->(_action, _actor, _scope) { true })
          audit!("APPROVAL_COMMITTED", principal, grant, row)
          evidence_id
        end
      end

      def cancel(principal, evidence_id, reason:)
        raise ServiceError, "REASON" unless reason.is_a?(String) && REASON.match?(reason)

        ActiveRecord::Base.transaction do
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

      # Lowest grant_id when several roles qualify.
      def pick_grant!(principal, row, action)
        grant = Grants.open_for(principal.user_id, row[:warehouse_id], row[:owner_id], action).first
        raise BusinessEngine::Error, "DENIED" unless grant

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
