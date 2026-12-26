module Api
  module V1
    # STOCK_HOLD. POST /api/v1/stock-holds
    class StockHoldsController < WriteController
      GATEWAY_METHOD = :stock_hold
      FIELDS = (COMMAND + %w[slice_id hold_qty hold_reason]).freeze
    end
  end
end
