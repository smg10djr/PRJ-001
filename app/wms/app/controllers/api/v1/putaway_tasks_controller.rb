module Api
  module V1
    # PUTAWAY_TASK_CREATE. POST /api/v1/putaway-tasks
    class PutawayTasksController < WriteController
      GATEWAY_METHOD = :putaway_task_create
      FIELDS = (DOCUMENT + %w[task_no assigned_user_id]).freeze
      LINE_FIELDS = %w[receipt_line_id from_slice_id to_location_id request_qty].freeze
      MAX_LINES = 1
    end
  end
end
