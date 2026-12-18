module Api
  module V1
    # P09-03: GET /api/v1/audit-events (API contract 6). Read only, one (warehouse, owner) pair per request.
    # A successful read is not recorded (AU-07). A refused read writes one DENIED row in its own transaction
    # (Wms::AuditReadRefusal; the controller itself opens no transaction, E2).
    class AuditEventsController < Api::BaseController
      include StrictRequest

      ALLOWED = %w[warehouse_id owner_id kind evidence_id from to limit before_id].freeze
      ID_TEXT = /\A[1-9]\d{0,17}\z/
      INSTANT = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z\z/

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

      def audit_query
        raw = request.query_parameters
        reject_unknown!(raw.keys, ALLOWED)
        reject!("FIELDS") unless raw.key?("warehouse_id") && raw.key?("owner_id")
        query = { warehouse_id: id_param!(raw["warehouse_id"]), owner_id: id_param!(raw["owner_id"]) }
        if raw.key?("kind")
          reject!("KIND") unless raw["kind"].is_a?(String) && Wms::AuditQuery::KINDS.include?(raw["kind"])
          query[:kind] = raw["kind"]
        end
        query[:evidence_id] = id_param!(raw["evidence_id"]) if raw.key?("evidence_id")
        query[:before_id] = id_param!(raw["before_id"]) if raw.key?("before_id")
        query[:limit] = limit_param!(raw["limit"]) if raw.key?("limit")
        query.merge!(period(raw))
      end

      def id_param!(value)
        reject!("ID") unless value.is_a?(String) && ID_TEXT.match?(value)
        Integer(value, 10)
      end

      def limit_param!(value)
        reject!("LIMIT") unless value.is_a?(String) && /\A\d{1,3}\z/.match?(value)
        limit = Integer(value, 10)
        reject!("LIMIT") unless limit.between?(1, Wms::AuditQuery::MAX_LIMIT)
        limit
      end

      # from is inclusive, to is exclusive. With both, from < to and the width is at most 31 days. With only one the
      # other end is 31 days away from it, so no request reads an unbounded period.
      def period(raw)
        from = raw.key?("from") ? instant!(raw["from"]) : nil
        to = raw.key?("to") ? instant!(raw["to"]) : nil
        span = Wms::AuditQuery::MAX_SPAN_MS
        to = from + span if from && !to
        from = to - span if to && !from
        return {} unless from

        reject!("RANGE") unless from < to && to - from <= span
        { from_ms: from, to_ms: to }
      end

      def instant!(value)
        reject!("DATE") unless value.is_a?(String) && INSTANT.match?(value)
        (Time.iso8601(value).to_r * 1000).to_i
      rescue ArgumentError
        reject!("DATE")
      end
    end
  end
end
