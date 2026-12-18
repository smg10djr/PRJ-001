module Api
  module V1
    # P09-03: count evidence register / approve / cancel (API contract 3~5). user mode only.
    # The controller opens no transaction (E2); Wms::EvidenceService owns the whole request boundary (D19).
    # E1: the acting user, approver, canceller, grant, business day and scope pair are never read from the request.
    # 404/403 rule (8.1): a target that does not exist, or a pair where the caller holds no role, answers 404.
    # Another role on the pair answers 403. The DENIED audit row of the service stays in both cases.
    class CountEvidencesController < Api::BaseController
      include StrictRequest

      REGISTER_FIELDS = %w[purpose issuer source_ref counted_qty hold_id check_id].freeze
      PURPOSES = %w[SHORTAGE_COUNT MISSING].freeze
      ISSUER = /\A[A-Za-z0-9_.:-]{1,40}\z/
      SOURCE_REF = /\A[A-Za-z0-9_.:-]{1,100}\z/
      QUANTITY = /\A\d{1,12}(\.\d{1,3})?\z/

      # POST /api/v1/count-evidences
      def register
        input = register_input
        # The target pair is read first. A missing target is answered here and the service is not called.
        pair = Wms::EvidenceScope.target_pair(input[:purpose], input[:hold_id], input[:check_id])
        return not_found!("EVIDENCE_REGISTER") unless pair

        id = with_busy_retry("EVIDENCE_REGISTER") { Wms::EvidenceService.register(principal, **input) }
        render json: { evidence_id: id }
      rescue BusinessEngine::Error => e
        raise unless e.message == "DENIED"

        concealed_denial(pair)
      end

      # POST /api/v1/count-evidences/:id/approve
      def approve
        id = path_id!
        reject_unknown!(parse_object(empty_ok: true).keys, [])
        with_busy_retry("EVIDENCE_APPROVE") { Wms::EvidenceService.approve(principal, id) }
        render json: { evidence_id: id, status: "APPROVED" }
      rescue BusinessEngine::Error => e
        case e.message
        when "DENIED" then concealed_denial(Wms::EvidenceScope.evidence_pair(id))
        # Q6-B: the service passed the permission and self-approval checks before it said EVIDENCE_STATE.
        # The same user's own earlier approval is answered again. Nothing is written.
        when "EVIDENCE_STATE"
          raise unless Wms::EvidenceReplay.approved_by?(id, principal.user_id)

          render json: { evidence_id: id, status: "APPROVED" }
        else raise
        end
      end

      # POST /api/v1/count-evidences/:id/cancel
      def cancel
        id = path_id!
        body = parse_object
        reject_unknown!(body.keys, %w[reason])
        reject!("FIELDS") unless body.key?("reason")
        reason = body["reason"]
        reject!("REASON") unless reason.is_a?(String) && Wms::EvidenceService::REASON.match?(reason)
        with_busy_retry("EVIDENCE_CANCEL") { Wms::EvidenceService.cancel(principal, id, reason: reason) }
        render json: { evidence_id: id, status: "CANCELLED" }
      rescue BusinessEngine::Error => e
        case e.message
        when "DENIED" then concealed_denial(Wms::EvidenceScope.evidence_pair(id))
        when "EVIDENCE_STATE"
          raise unless Wms::EvidenceReplay.cancelled_by?(id, principal.user_id, reason)

          render json: { evidence_id: id, status: "CANCELLED" }
        else raise
        end
      end

      private

      def register_input
        body = parse_object
        reject_unknown!(body.keys, REGISTER_FIELDS)
        reject!("FIELDS") unless body.key?("purpose")
        purpose = body["purpose"]
        reject!("EVIDENCE_PURPOSE") unless PURPOSES.include?(purpose)
        issuer = reference!(body, "issuer", ISSUER)
        source_ref = reference!(body, "source_ref", SOURCE_REF)
        quantity = quantity!(body)
        target, other = purpose == "SHORTAGE_COUNT" ? %w[hold_id check_id] : %w[check_id hold_id]
        reject!("FIELDS") if body.key?(other) || !body.key?(target)
        { purpose: purpose, issuer: issuer, source_ref: source_ref, counted_qty: quantity,
          target.to_sym => strict_id!(body[target]) }
      end

      def reference!(body, name, pattern)
        reject!("FIELDS") unless body.key?(name)
        value = body[name]
        reject!("EVIDENCE_REF") unless value.is_a?(String) && pattern.match?(value)
        value
      end

      # A non-negative JSON integer or a decimal string (3 decimals at most). Floats, exponents and negatives are
      # refused here; the store checks the range against the book quantity.
      def quantity!(body)
        reject!("FIELDS") unless body.key?("counted_qty")
        value = body["counted_qty"]
        text = value.is_a?(Integer) && value >= 0 ? value.to_s : value
        reject!("PRECISION") unless text.is_a?(String) && QUANTITY.match?(text)
        text
      end

      # A permission refusal of the service (NO_GRANT, the DENIED audit row already exists) becomes 404 when the
      # caller holds no role at all on that pair, else 403.
      def concealed_denial(pair)
        if Wms::EvidenceScope.any_role?(principal.user_id, pair)
          render_error(403, "DENIED")
        else
          render_error(404, "NOT_FOUND")
        end
      end

      # The target does not exist: no permission was refused, so there is no DENIED row, only the ops log.
      def not_found!(action)
        Wms::Ops.business_rejection(trace: SecureRandom.uuid, action: action, code: "NOT_FOUND")
        render_error(404, "NOT_FOUND")
      end
    end
  end
end
