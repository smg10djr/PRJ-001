module Ui
  # P09-04 stage 2: shared flow of the three read screens. The same objects as the JSON API do the work (Q7):
  # Wms::ReadParams reads the query, Wms::ReadAccess decides and records a refusal, the Wms query objects read.
  # A screen shows one of: :initial (no query yet), :invalid (400), :denied (403, one DENIED row), :empty, :list.
  # A server fault shows a fixed message and logs the exception classes only. Nothing here writes business data.
  module ReadScreen
    extend ActiveSupport::Concern

    included do
      rescue_from BusinessEngine::Error, ActiveRecord::ActiveRecordError, Wms::ServiceError, with: :screen_fault
      helper_method :screen_state, :screen_error_code, :screen_query, :pair_default
    end

    private

    attr_reader :screen_state, :screen_error_code

    # Blank form fields mean "not given". The submit button has no name, so it never reaches the query.
    def screen_query
      request.query_parameters.reject { |_name, value| value.is_a?(String) && value.strip.empty? }
    end

    # U-04: before the first query the form names the pair the other screens work on (ADR-DEV-024).
    def pair_default(query, name) = no_query? ? BaseController::STATUS_PAIR.fetch(name.to_sym) : query[name]

    def no_query? = request.query_parameters.empty?

    # Returns the result of the block, or nil after setting the state (and the status of a refusal).
    def read_screen(parser:, actions:, refusal:)
      if no_query?
        @screen_state = :initial
        return nil
      end

      Wms::ReadRefusal.ensure_no_outer_transaction!
      @query = parser.call(screen_query)
      unless Wms::ReadAccess.allowed?(principal, @query[:warehouse_id], @query[:owner_id], actions: actions, refusal: refusal)
        @screen_state = :denied
        response.status = 403
        return nil
      end

      yield @query
    rescue Wms::ReadParams::Invalid => e
      @screen_state = :invalid
      @screen_error_code = e.code
      response.status = 400
      nil
    end

    def screen_fault(error)
      Rails.logger.error("[wms] #{error.class} (cause: #{error.cause.class})")
      @screen_state = :fault
      render "ui/shared/fault", status: :internal_server_error
    end

    # The query of the next page: the same conditions with the cursor of the page that was just read.
    def next_page_path(path_helper, next_before_id)
      return nil unless next_before_id

      public_send(path_helper, screen_query.merge("before_id" => next_before_id.to_s))
    end
  end
end
