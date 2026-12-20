module Api
  module V1
    # P09-04: GET /api/v1/count-evidences (API contract 5). The POST paths of the same name stay in
    # CountEvidencesController. One pair per request; the list is open to the evidence roles and to AUDIT_READ.
    class CountEvidenceListController < Api::BaseController
      include ReadRequest

      ACTIONS = %w[EVIDENCE_REGISTER EVIDENCE_APPROVE EVIDENCE_CANCEL AUDIT_READ].freeze

      def index
        Wms::ReadRefusal.ensure_no_outer_transaction!
        query = parse_read { Wms::ReadParams.evidences(request.query_parameters) }
        return unless allowed!(query[:warehouse_id], query[:owner_id], actions: ACTIONS, refusal: "EVIDENCE_LIST")

        render json: Wms::EvidenceListQuery.call(**query)
      end
    end
  end
end
