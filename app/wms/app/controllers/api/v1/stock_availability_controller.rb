module Api
  module V1
    # P09-04: GET /api/v1/stock-availability (API contract 3). One (warehouse, owner, product) key per request.
    class StockAvailabilityController < Api::BaseController
      include ReadRequest

      ALLOWED = %w[warehouse_id owner_id product_id].freeze

      def show
        Wms::ReadRefusal.ensure_no_outer_transaction!
        raw = read_query!(ALLOWED)
        reject!("FIELDS") unless raw.key?("product_id")
        key = { warehouse_id: id_param!(raw["warehouse_id"]), owner_id: id_param!(raw["owner_id"]),
                product_id: id_param!(raw["product_id"]) }
        return unless allowed!(key[:warehouse_id], key[:owner_id], actions: ["STOCK_READ"], refusal: "STOCK_READ")

        result = Wms::StockQuery.availability(**key)
        return render_error(404, "NOT_FOUND") unless result

        render json: { availability: result }
      end
    end
  end
end
