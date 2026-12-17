module Api
  module V1
    # POST /api/v1/arrivals : ARRIVAL_REGISTER (server fixed command)
    class ArrivalsController < DocumentsController
      GATEWAY_METHOD = :arrival_register
      FIELDS = %w[warehouse_id owner_id request_key doc_no dock_location_id lines].freeze
      LINE_FIELDS = %w[inbound_line_id actual_product_id lot_id arrived_base_qty].freeze
    end
  end
end
