module Api
  module V1
    # OUTBOUND_REGISTER. POST /api/v1/outbound-orders
    class OutboundOrdersController < WriteController
      GATEWAY_METHOD = :outbound_register
      FIELDS = (DOCUMENT + %w[ship_to_party_id ext_order_no split_no effective_date]).freeze
      LINE_FIELDS = %w[product_id request_qty].freeze
    end
  end
end
