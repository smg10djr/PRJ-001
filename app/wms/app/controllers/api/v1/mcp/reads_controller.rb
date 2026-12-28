module Api
  module V1
    module Mcp
      # LLM-03: what the MCP tools may read. One (warehouse, owner) pair and at most ROWS rows per request. The query
      # rules, permission check, refusal row and queries are those of the existing read paths; a larger limit is 400
      # LIMIT, so the caller narrows the search. view_path is one of the fixed screens and carries no values.
      class ReadsController < BaseController
        include ReadRequest

        AUDIT_FIELDS = %i[audit_id occurred_at kind action_code decision reason_code actor_id channel].freeze

        before_action { Wms::ReadRefusal.ensure_no_outer_transaction! }

        def work_brief
          pair = parse_read do
            Wms::ReadParams.names!(request.query_parameters, %w[warehouse_id owner_id])
            Wms::ReadParams.slices(request.query_parameters).slice(:warehouse_id, :owner_id)
          end
          return unless pair_allowed!(pair, "STOCK_READ")

          query = Wms::DashboardQuery
          items = Wms::WorkBrief.call(inbound: query.inbound(**pair), outbound: query.outbound(**pair), alerts: query.alerts(**pair))
          catalog = Wms::SystemCatalog.new(principal.user_id)
          render json: clip(items: items.select { |item| catalog.accessible?(item[:view_path]) })
        end

        def stock_slices
          query = { limit: ROWS }.merge(parse_read { Wms::ReadParams.slices(request.query_parameters, max: ROWS) })
          return unless pair_allowed!(query, "STOCK_READ")

          answer Wms::StockQuery.slices(**query), "/ui/stock"
        end

        def stock_availability
          query = parse_read { Wms::ReadParams.availability(request.query_parameters) }
          return unless pair_allowed!(query, "STOCK_READ")

          result = Wms::StockQuery.availability(**query)
          result ? answer(result, "/ui/stock") : render_error(404, "NOT_FOUND")
        end

        # A period is required here: the audit table has no index for the pair.
        def audit_events
          query = { limit: ROWS }.merge(parse_read { Wms::ReadParams.audit(request.query_parameters, max: ROWS) })
          reject!("FIELDS") unless query.key?(:from_ms)
          return unless pair_allowed!(query, "AUDIT_READ")

          result = Wms::AuditQuery.call(**query)
          answer result.merge(events: result[:events].map { |event| event.slice(*AUDIT_FIELDS) }), "/ui/audit-events"
        end

        def arrival_candidates
          query = parse_read { Wms::ReadParams.arrival_candidates(request.query_parameters) }
          return unless pair_allowed!(query, "ARRIVAL_REGISTER", refusal: "ARRIVAL_CANDIDATES")

          result = Wms::ArrivalCandidates.call(**query)
          result ? answer(result, "/ui/inbound") : render_error(404, "NOT_FOUND")
        end

        def inbound_candidates
          query = parse_read { Wms::ReadParams.inbound_candidates(request.query_parameters) }
          return unless pair_allowed!(query, "INBOUND_REGISTER", refusal: "INBOUND_CANDIDATES")

          answer Wms::InboundCandidates.inbound(**query), "/ui/inbound"
        end

        def inspection_candidates
          query = parse_read { Wms::ReadParams.arrival_document(request.query_parameters, after: "after_line_no") }
          return unless pair_allowed!(query, "INSPECTION_REGISTER", refusal: "INSPECTION_CANDIDATES")

          result = Wms::InboundCandidates.inspection(**query)
          result ? answer(result, "/ui/inbound") : render_error(404, "NOT_FOUND")
        end

        def receipt_candidates
          query = parse_read { Wms::ReadParams.arrival_document(request.query_parameters, after: "after_inspection_id") }
          return unless pair_allowed!(query, "RECEIPT_CONFIRM", refusal: "RECEIPT_CANDIDATES")

          result = Wms::InboundCandidates.receipt(**query)
          result ? answer(result, "/ui/inbound") : render_error(404, "NOT_FOUND")
        end

        def menus
          query = parse_read { Wms::ReadParams.menus(request.query_parameters) }
          render json: clip(menus: Wms::MenuFinder.call(principal.user_id, **query))
        end

        # ONT-06: the map of business terms and one query written with those terms. The request has no warehouse or owner:
        # the server reads every pair of the caller with STOCK_READ. No pair is a refused read.
        def ontology_map
          parse_read { Wms::ReadParams.names!(request.query_parameters, []) }
          return unless ontology_scope!

          render json: { map: Wms::Ontology.describe }
        end

        def ontology_query
          text = parse_read { Wms::ReadParams.ontology(request.query_parameters) }
          return unless (pairs = ontology_scope!)

          result = Wms::Ontology.call(text, pairs: pairs, limit: ROWS)
          render json: clip(result.except(:notes)).merge(notes: result[:notes])
        rescue Wms::Ontology::Refused => e
          render_error(400, "QUERY", params: [e.message.truncate(1000)])
        end

        private

        def ontology_scope!
          pairs = Wms::Ontology.scope(principal.user_id)
          return pairs if pairs.any?

          Wms::ReadRefusal.record!(principal, nil, nil, action: "STOCK_READ")
          render_error(403, "DENIED")
          nil
        end

        def pair_allowed!(query, action, refusal: action)
          allowed!(query[:warehouse_id], query[:owner_id], actions: [action], refusal: refusal)
        end

        def answer(result, view_path) = render(json: clip(result).merge(view_path: view_path))
      end
    end
  end
end
