module Api
  module V1
    # P09-04: GET /api/v1/stock-slices (API contract 4). One (warehouse, owner) pair per request, newest slice first.
    class StockSlicesController < Api::BaseController
      include ReadRequest

      def index
        Wms::ReadRefusal.ensure_no_outer_transaction!
        query = parse_read { Wms::ReadParams.slices(request.query_parameters) }
        return unless allowed!(query[:warehouse_id], query[:owner_id], actions: ["STOCK_READ"], refusal: "STOCK_READ")

        render json: Wms::StockQuery.slices(**query)
      end
    end
  end
end
