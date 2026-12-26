module Api
  module V1
    # OUTBOUND_CHECK. POST /api/v1/outbound-checks
    class OutboundChecksController < WriteController
      GATEWAY_METHOD = :outbound_check
      FIELDS = DOCUMENT
      LINE_FIELDS = %w[commitment_id pass_qty fail_qty].freeze
    end
  end
end
