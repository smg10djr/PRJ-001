module Api
  module V1
    # PUTAWAY_EXECUTE. POST /api/v1/putaways
    class PutawaysController < WriteController
      GATEWAY_METHOD = :putaway_execute
      FIELDS = (COMMAND + %w[task_line_id move_qty]).freeze
    end
  end
end
