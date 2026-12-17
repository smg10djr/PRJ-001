module Api
  module V1
    # POST /api/v1/inbound-inspections : INSPECTION_REGISTER (server fixed command)
    class InboundInspectionsController < DocumentsController
      GATEWAY_METHOD = :inspection_register
      FIELDS = %w[warehouse_id owner_id request_key lines].freeze
      LINE_FIELDS = %w[arrival_line_id portion_no pass_qty fail_qty].freeze
    end
  end
end
