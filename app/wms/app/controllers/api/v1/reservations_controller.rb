module Api
  module V1
    # STOCK_RESERVE. POST /api/v1/reservations
    class ReservationsController < WriteController
      GATEWAY_METHOD = :stock_reserve
      FIELDS = (COMMAND + %w[outbound_line_id reserve_qty]).freeze
    end
  end
end
