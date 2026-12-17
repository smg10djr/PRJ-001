module Api
  module V1
    # POST /api/v1/custody-returns : CUSTODY_RETURN (server fixed command)
    class CustodyReturnsController < DocumentsController
      GATEWAY_METHOD = :custody_return
      FIELDS = %w[warehouse_id owner_id request_key lines].freeze
      LINE_FIELDS = %w[arrival_line_id return_qty].freeze
    end
  end
end
