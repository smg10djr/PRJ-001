module Api
  module V1
    # P09-04: GET /api/v1/count-evidences (API contract 5). The POST paths of the same name stay in
    # CountEvidencesController. One pair per request; the list is open to the evidence roles and to AUDIT_READ.
    class CountEvidenceListController < Api::BaseController
      include ReadRequest

      ALLOWED = %w[warehouse_id owner_id status purpose_code product_id limit before_id].freeze
      ACTIONS = %w[EVIDENCE_REGISTER EVIDENCE_APPROVE EVIDENCE_CANCEL AUDIT_READ].freeze

      def index
        Wms::ReadRefusal.ensure_no_outer_transaction!
        raw = read_query!(ALLOWED)
        query = { warehouse_id: id_param!(raw["warehouse_id"]), owner_id: id_param!(raw["owner_id"]),
                  product_id: optional_id(raw, "product_id"), before_id: optional_id(raw, "before_id") }
        if raw.key?("status")
          reject!("STATUS") unless Wms::EvidenceListQuery::STATUSES.include?(raw["status"])
          query[:status] = raw["status"]
        end
        if raw.key?("purpose_code")
          reject!("PURPOSE") unless Wms::EvidenceListQuery::PURPOSES.include?(raw["purpose_code"])
          query[:purpose_code] = raw["purpose_code"]
        end
        query[:limit] = limit_param!(raw["limit"], Wms::EvidenceListQuery::MAX_LIMIT) if raw.key?("limit")
        return unless allowed!(query[:warehouse_id], query[:owner_id], actions: ACTIONS, refusal: "EVIDENCE_LIST")

        render json: Wms::EvidenceListQuery.call(**query)
      end
    end
  end
end
