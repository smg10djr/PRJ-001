module Api
  module V1
    # STOCK_ALLOCATE. POST /api/v1/allocations
    class AllocationsController < WriteController
      GATEWAY_METHOD = :stock_allocate
      FIELDS = (COMMAND + %w[outbound_line_id slice_id allocate_qty]).freeze
    end
  end
end
