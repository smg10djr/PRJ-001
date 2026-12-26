module Api
  module V1
    # PICK_EXECUTE. POST /api/v1/picks
    class PicksController < WriteController
      GATEWAY_METHOD = :pick_execute
      FIELDS = (COMMAND + %w[task_line_id pick_qty]).freeze
    end
  end
end
