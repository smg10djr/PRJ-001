module Api
  module V1
    # P09-04: GET /api/v1/stock-slices (API contract 4). One (warehouse, owner) pair per request, newest slice first.
    class StockSlicesController < Api::BaseController
      include ReadRequest

      ALLOWED = %w[warehouse_id owner_id product_id location_id limit before_id].freeze

      def index
        Wms::ReadRefusal.ensure_no_outer_transaction!
        raw = read_query!(ALLOWED)
        query = { warehouse_id: id_param!(raw["warehouse_id"]), owner_id: id_param!(raw["owner_id"]),
                  product_id: optional_id(raw, "product_id"), location_id: optional_id(raw, "location_id"),
                  before_id: optional_id(raw, "before_id") }
        query[:limit] = limit_param!(raw["limit"], Wms::StockQuery::MAX_LIMIT) if raw.key?("limit")
        return unless allowed!(query[:warehouse_id], query[:owner_id], actions: ["STOCK_READ"], refusal: "STOCK_READ")

        render json: Wms::StockQuery.slices(**query)
      end
    end
  end
end
