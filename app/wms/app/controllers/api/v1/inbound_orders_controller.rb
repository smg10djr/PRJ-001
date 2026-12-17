module Api
  module V1
    # POST /api/v1/inbound-orders : INBOUND_REGISTER (server fixed command)
    class InboundOrdersController < DocumentsController
      GATEWAY_METHOD = :inbound_register
      FIELDS = %w[warehouse_id owner_id request_key doc_no source_party_id effective_date lines].freeze
      LINE_FIELDS = %w[product_id plan_base_qty].freeze
    end
  end
end
