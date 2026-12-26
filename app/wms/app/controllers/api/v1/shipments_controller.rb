module Api
  module V1
    # SHIP_CONFIRM. POST /api/v1/shipments
    class ShipmentsController < WriteController
      GATEWAY_METHOD = :ship_confirm
      FIELDS = (COMMAND + %w[outbound_line_id commitment_id ship_qty]).freeze
    end
  end
end
