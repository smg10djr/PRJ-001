module Api
  module V1
    # RELEASE_HOLD. POST /api/v1/hold-releases
    class HoldReleasesController < WriteController
      GATEWAY_METHOD = :release_hold
      FIELDS = (COMMAND + %w[hold_id]).freeze
    end
  end
end
