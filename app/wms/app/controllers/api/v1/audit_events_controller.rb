module Api
  module V1
    # P09-03: GET /api/v1/audit-events (API contract 6). Read only, one (warehouse, owner) pair per request.
    # A successful read is not recorded (AU-07). A refused read writes one DENIED row in its own transaction
    # (Wms::AuditReadRefusal; the controller itself opens no transaction, E2).
    class AuditEventsController < Api::BaseController
      include StrictRequest

      def index
        Wms::AuditReadRefusal.ensure_no_outer_transaction!

        query = audit_query
        unless Wms::Grants.open_for(principal.user_id, query[:warehouse_id], query[:owner_id], "AUDIT_READ").any?
          Wms::AuditReadRefusal.record!(principal, query[:warehouse_id], query[:owner_id])
          return render_error(403, "DENIED")
        end

        render json: Wms::AuditQuery.call(**query)
      end

      private

      # The query string is read by Wms::ReadParams (shared with the audit screen).
      def audit_query
        Wms::ReadParams.audit(request.query_parameters)
      rescue Wms::ReadParams::Invalid => e
        reject!(e.code, 400, e.params)
      end
    end
  end
end
