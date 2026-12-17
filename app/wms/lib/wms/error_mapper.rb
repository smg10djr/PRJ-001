module Wms
  # The one place that turns engine failures into an HTTP status and a reason code (E4).
  # Codes come from BusinessEngine::Error#message (receipt path read from
  # app/prj001/lib/{business_engine,receipt_document}.rb). A code that is not listed is still a
  # business rejection by the engine, so it answers 422 with its code and is logged for review.
  module ErrorMapper
    Result = Struct.new(:status, :code, :line_no)

    STATUS = {
      # Request shape or value errors
      "FIELDS" => 400, "KEY" => 400, "LINES" => 400, "ID" => 400, "PRECISION" => 400,
      "QTY" => 400, "DATE" => 400, "RANGE" => 400,
      # Not allowed for this caller
      "DENIED" => 403,
      # Unknown reference
      "NOT_FOUND" => 404,
      # Same key or source seen before, or state changed underneath
      "REQUEST_CONFLICT" => 409, "EVENT_CONFLICT" => 409, "DUPLICATE_EVENT" => 409,
      "INCOMPLETE" => 409, "STALE_SCOPE" => 409,
      # Business rule rejections
      "BASIS" => 422, "INACTIVE" => 422, "MIXED_PLAN" => 422, "PASS_LIMIT" => 422,
      "CUSTODY" => 422, "DOCUMENT_SCOPE" => 422, "CTRL_MISSING" => 422,
      "UNKNOWN_PRODUCT" => 422, "PERIOD_MISMATCH" => 422, "PERIOD_MISSING" => 422,
      "PERIOD_AMBIGUOUS" => 422, "CLOSED" => 422,
      # Server side faults (setup or programming errors, not the caller's input)
      "OUTER_TRANSACTION" => 500, "UNSUPPORTED_LAB_DATABASE" => 500, "DOCUMENT_SCHEMA" => 500,
      "DB_ERROR" => 500, "RESULT" => 500
    }.freeze

    # The engine's own consistency checks (verify steps, master data faults). They are not the
    # caller's mistake and their names are internal, so answer 500 with one fixed code and keep the
    # original in the error log.
    INTERNAL = %w[ACCEPT ARRIVAL_SCOPE BALANCE DESTINATION INVALID_LEG LEGS MOVEMENT_ONLY
                  OUTPUT OUTPUT_ID STALE_BALANCE].freeze
    INTERNAL_CODE = "ENGINE_INVARIANT".freeze

    # D18: engine codes that are faults of the system (database, setup, internal checks), not business answers.
    def self.system_code?(code) = INTERNAL.include?(code) || STATUS.fetch(code, 0) >= 500

    # D20: in user mode a source already used by another request key answers one outward code, whether the stored
    # content is the same (DUPLICATE_EVENT) or different (EVENT_CONFLICT). The caller then cannot probe what another
    # request contained. The internal code stays in the log and in the ops business-rejection event. legacy keeps both.
    SOURCE_CONFLICT = %w[DUPLICATE_EVENT EVENT_CONFLICT].freeze
    SOURCE_CONFLICT_CODE = "SOURCE_CONFLICT".freeze

    def self.call(error, mode: Rails.configuration.x.wms.auth_mode)
      return Result.new(503, "BUSY", nil) if Busy.busy?(error)

      case error
      when BusinessEngine::Error
        code = error.message
        if mode == "user" && SOURCE_CONFLICT.include?(code)
          Rails.logger.info("[wms] source conflict (internal #{code})")
          return Result.new(409, SOURCE_CONFLICT_CODE, nil) # no line_no, params or existing id
        end
        if INTERNAL.include?(code)
          Rails.logger.error("[wms] engine consistency check failed: #{code}")
          return Result.new(500, INTERNAL_CODE, nil)
        end
        status = STATUS.fetch(code) do
          Rails.logger.warn("[wms] unmapped engine reason #{code.inspect}, answering 422")
          422
        end
        Result.new(status, code, error.respond_to?(:line_no) ? error.line_no : nil)
      when ActiveRecord::RecordNotFound
        Result.new(404, "NOT_FOUND", nil)
      else # StatementInvalid, RecordInvalid: a database fault that is not BUSY
        Result.new(500, "DB_ERROR", nil)
      end
    end
  end
end
