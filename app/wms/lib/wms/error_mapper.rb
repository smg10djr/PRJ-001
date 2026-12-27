module Wms
  # 엔진 실패를 HTTP 상태 코드와 사유 코드로 변환하는 유일한 장소 (E4).
  # 코드는 BusinessEngine::Error#message 에서 가져온다
  # (입고 경로는 app/prj001/lib/{business_engine,receipt_document}.rb 에서 확인).
  # 목록에 없는 코드도 엔진의 업무 거절이므로, 코드를 그대로 담아 422 로 응답하고 검토용으로 로그를 남긴다.
  module ErrorMapper
    # status: HTTP 상태, code: 호출자에게 내려줄 사유 코드, line_no: 오류가 난 라인 번호(없으면 nil)
    Result = Struct.new(:status, :code, :line_no)

    # 엔진 사유 코드 => HTTP 상태 매핑 표.
    STATUS = {
      # 요청 형식 또는 값 오류 (400)
      "FIELDS" => 400, "KEY" => 400, "LINES" => 400, "ID" => 400, "PRECISION" => 400,
      "QTY" => 400, "DATE" => 400, "RANGE" => 400,
      # 증빙 경로 (P09-03, API 계약 7절)
      "EVIDENCE_PURPOSE" => 400, "EVIDENCE_REF" => 400, "REASON" => 400, "KIND" => 400, "LIMIT" => 400,
      # 이 호출자에게 허용되지 않음 (403)
      "DENIED" => 403,
      # 문서 경로 (P09-02): 참조가 다른 창고/화주 쌍에 속함 (legacy 모드 403, user 모드는 아래 HIDDEN_REFERENCE)
      "SCOPE" => 403, "DOC_NO" => 400, "LINE_FIELDS" => 400,
      "SELF_APPROVAL" => 403,
      # 알 수 없는 참조 (404)
      "NOT_FOUND" => 404, "EVIDENCE_REQUIRED" => 404,
      # 같은 키나 출처가 이전에 이미 처리되었거나, 도중에 상태가 바뀜 (409)
      "REQUEST_CONFLICT" => 409, "EVENT_CONFLICT" => 409, "DUPLICATE_EVENT" => 409,
      "INCOMPLETE" => 409, "STALE_SCOPE" => 409, "STALE_TASK" => 409, "STALE_HOLD" => 409,
      "EVIDENCE_SOURCE_CONFLICT" => 409, "EVIDENCE_STATE" => 409,
      # LLM 제안 (ADR-DEV-025). DOCUMENT_CONFLICT 는 발행 때의 사전 확인이며 엔진의 유일성 위반과 같은 코드다.
      "PROPOSAL_CHANGED" => 409, "PROPOSAL_CANCELLED" => 409, "PROPOSAL_CONFIRMED" => 409, "PROPOSAL_LIMIT" => 409,
      "PROPOSAL_EXPIRED" => 410, "DOCUMENT_CONFLICT" => 409, "RECHECK_REQUIRED" => 422, "UNIT" => 400, "UNIT_MISMATCH" => 422,
      # 업무 규칙 위반으로 거절 (422)
      "BASIS" => 422, "INACTIVE" => 422, "MIXED_PLAN" => 422, "PASS_LIMIT" => 422,
      "CUSTODY" => 422, "DOCUMENT_SCOPE" => 422,
      "RECEIPT_LIMIT" => 422, "TASK_LIMIT" => 422, "TASK_STATUS" => 422, "TASK_NO" => 400, "SOURCE" => 422,
      "PLAN_REQUIRED" => 422, "DOCK" => 422, "LOT" => 422, "PRODUCT_MISMATCH" => 422, "PLAN_LIMIT" => 422,
      "INSPECTION_LIMIT" => 422, "FAIL_LIMIT" => 422, "CTRL_MISSING" => 422,
      "UNKNOWN_PRODUCT" => 422, "PERIOD_MISMATCH" => 422, "PERIOD_MISSING" => 422,
      "PERIOD_AMBIGUOUS" => 422, "CLOSED" => 422,
      # MVP S3: 출고 경로에서 호출자의 입력이 부를 수 있는 거절. DESTINATION 은 지시 생성 때 입력한 도착 위치가 맞지 않을 때의 422 다(적치·피킹). 저장된 위치를 읽는 경로는 reclassify 가 STORED_DESTINATION(500)으로 바꾼다.
      "ORDER_NO" => 400, "SPLIT" => 400, "DESTINATION" => 422, "ORDER" => 422, "ORDER_LIMIT" => 422, "AVAILABLE" => 422,
      "FREE_QTY" => 422, "POOL" => 422, "NOT_STORAGE" => 422, "STAGE" => 422, "PICK_BASIS" => 422, "ASSIGNED_LIMIT" => 422,
      "PICK_STAGE" => 422, "CLAIM_LIMIT" => 422, "IDENTITY" => 422, "NOT_PICKED" => 422, "CHECK_LIMIT" => 422,
      "PASS_SHORTAGE" => 422, "CHECK_DRIFT" => 422, "ORDER_CLOSED" => 422, "ORDER_REQUIRED" => 422, "PICKED_LIMIT" => 422,
      "SHIP_BASIS" => 422, "COUNT_REQUIRED" => 422,
      # MVP S4: 보류·해제 경로. 사유 형식 오류는 400, 나머지는 업무 규칙 거절이다. (AVAILABLE, FREE_QTY, COUNT_REQUIRED 는 위에 있다.)
      "HOLD_REASON" => 400, "RESERVED_REASON" => 422, "ALREADY_RELEASED" => 422, "RELEASE_DATE" => 422, "HOLD_LOCATION" => 422,
      "NOT_OPEN_SHORTAGE" => 422, "CHECK_BASIS" => 422, "EVIDENCE_QTY" => 422, "EVIDENCE_NO_BASIS" => 422,
      # ADR-DEV-027: 예외 업무 (피킹 부족, 되돌림, 주문 취소, 실사 확정)
      "SHORT_BASIS" => 422, "RETURN_LIMIT" => 422, "RETURN_DESTINATION" => 422, "FAIL_QUARANTINE" => 422, "CANCEL_LIMIT" => 422,
      "RETURN_REQUIRED" => 422, "COUNT_VARIANCE" => 422, "EVIDENCE_USED" => 422, "EVIDENCE_STALE" => 422, "EVIDENCE_SCOPE" => 422,
      "MANAGER_REQUIRED" => 422,
      # ADR-DEV-030: 남은 시나리오 7개. ASSIGNEE 는 화면이 담당자 번호를 확인하며 내는 사유다.
      "DISPOSITION" => 400, "DUPLICATE_LINE" => 400, "STALE_REVISION" => 409, "ALREADY_ARRIVED" => 422, "REVISION_LIMIT" => 422,
      "TASK_ASSIGNED" => 422, "TASK_BASIS" => 422, "AMBIGUOUS_ORIGIN" => 422, "CASE_CLOSED" => 422, "ASSIGNEE" => 422,
      # ADR-DEV-034: 사용중지한 기준정보
      "PRODUCT_STOPPED" => 422, "PARTY_STOPPED" => 422, "LOCATION_STOPPED" => 422,
      # ADR-DEV-026: 업무일
      "DAY_CHANGED" => 409, "DAY_FUTURE" => 422, "DAY_ORDER" => 422, "DAY_RANGE" => 422, "OPEN_WORK" => 422, "STOCK_MISMATCH" => 422,
      # 서버 측 결함 (설정 또는 프로그래밍 오류이며 호출자의 입력 탓이 아님, 500)
      "OUTER_TRANSACTION" => 500, "UNSUPPORTED_LAB_DATABASE" => 500, "DOCUMENT_SCHEMA" => 500,
      "DB_ERROR" => 500, "RESULT" => 500
    }.freeze

    # 엔진 자체의 정합성 검사(verify 단계, 마스터 데이터 결함)에서 나오는 코드.
    # 호출자의 실수가 아니고 이름도 내부용이므로, 고정된 코드 하나로 500 을 응답하고
    # 원래 코드는 에러 로그에만 남긴다.
    INTERNAL = %w[ACCEPT ARRIVAL_SCOPE BALANCE INVALID_LEG LEGS MOVEMENT_ONLY
                  OUTPUT OUTPUT_ID STALE_BALANCE
                  RETURN_BALANCE PROFILE DOCUMENT TYPE HEADER WRITE_CONTRACT UNKNOWN_CODE UNAPPROVED ACTION
                  EVIDENCE_ID_COLLISION PROPOSAL_BROKEN STORED_DESTINATION
                  CTRL CLAIM_HISTORY CLAIM_SCOPE CLAIM_SLICE ALLOCATED EVENT_LEGS CASE_DRIFT FAIL_DRIFT COUNT_DRIFT
                  AVAILABILITY_DRIFT HOLD_DRIFT HOLD_HISTORY RELEASE_HISTORY
                  UNEXPECTED_LEDGER TXN HISTORY RIGHTS RIGHTS_ONLY DUAL_DELTA MISSING_DUAL_LEG PICK_ALLOCATION PICK_ARGUMENT
                  PICK_COMPLETED_MISMATCH PICK_HISTORY PICK_TOTALS TASK TRANSFER SHIPMENT SHIP_HISTORY SHIP_TOTAL
                  SLICE_CLAIMS STAGE_DRIFT USE_SUM HOLD_LINK HOLD_POSTING PHYSICAL_CHANGE DISPOSAL_LEG].freeze
    # R2 (MVP-FIX-02): DESTINATION 은 사용자가 도착 위치를 입력하는 지시 생성에서만 호출자의 입력 오류(422)다.
    # 반입확정·적치 실행·피킹 실행처럼 저장된 위치를 읽는 경로의 DESTINATION 은 데이터 이상이므로 내부 코드로 바꿔 500 으로 답한다.
    DESTINATION_INPUT_ACTIONS = %w[PUTAWAY_TASK_CREATE PICK_TASK_CREATE].freeze

    # 엔진 거절을 명령 코드에 맞게 다시 분류한다. 바꿀 것이 없으면 같은 객체를 돌려준다.
    # 원래 코드는 로그에 남기고 원인(cause)으로 이어진다.
    def self.reclassify(error, action)
      return error unless error.message == "DESTINATION" && !DESTINATION_INPUT_ACTIONS.include?(action)

      Rails.logger.error("[wms] stored destination mismatch in #{action.to_s[0, 40].inspect} (engine DESTINATION)")
      BusinessEngine::Error.new("STORED_DESTINATION")
    end
    # 내부 정합성 오류를 호출자에게 알릴 때 쓰는 고정 코드.
    INTERNAL_CODE = "ENGINE_INVARIANT".freeze

    # D18: 업무 응답이 아니라 시스템의 결함(데이터베이스, 설정, 내부 검사)인 엔진 코드인지 판별한다.
    # INTERNAL 목록에 있거나 매핑된 상태가 500 이상이면 true.
    def self.system_code?(code) = INTERNAL.include?(code) || STATUS.fetch(code, 0) >= 500

    # D20: user 모드에서는, 다른 요청 키가 이미 사용한 출처(source)에 대해 저장된 내용이 같든(DUPLICATE_EVENT)
    # 다르든(EVENT_CONFLICT) 외부에는 하나의 코드만 응답한다. 그러면 호출자가 다른 요청의 내용을 추측해 볼 수 없다.
    # 내부 코드는 로그와 운영의 업무 거절 이벤트에 남는다. legacy 모드는 두 코드를 그대로 유지한다.
    SOURCE_CONFLICT = %w[DUPLICATE_EVENT EVENT_CONFLICT].freeze
    SOURCE_CONFLICT_CODE = "SOURCE_CONFLICT".freeze

    # P09-02 L1 (2026-12-23 사용자 결정): user 모드에서는 다른 창고·화주의 번호(SCOPE)를 없는 번호와 똑같이 404 로 응답한다.
    # 그러면 도착·검수·반송과 그 제안에서는 참조 번호를 넣어 보며 다른 화주의 문서가 있는지 알아낼 수 없다(번호에서 창고·화주를 읽는 명령은 HiddenTarget). 내부 코드는 운영의 업무 거절 이벤트에 남는다.
    HIDDEN_REFERENCE = "SCOPE".freeze

    # P09-02 (제안): 문서 테이블의 유일성 규칙만 업무상 중복(409)으로 본다.
    # 그 외의 유니크 위반은 데이터베이스 결함으로 취급한다.
    # SQLite 는 컬럼 이름(표현식 인덱스는 인덱스 이름)을 메시지에 담아 알려 준다.
    DOCUMENT_UNIQUE = [
      /UNIQUE constraint failed: inbound_order\.warehouse_id, inbound_order\.owner_id, inbound_order\.doc_no/,
      /UNIQUE constraint failed: arrival\.warehouse_id, arrival\.doc_no/,
      /UNIQUE constraint failed: warehouse_task\.warehouse_id, warehouse_task\.owner_id, warehouse_task\.task_no/, # MVP S2: 적치지시 문서 번호
      /UNIQUE constraint failed: outbound_order\.warehouse_id, outbound_order\.owner_id, outbound_order\.source_system, outbound_order\.ext_order_no, outbound_order\.split_no/, # MVP S3: 출고 지시 번호
      /UNIQUE constraint failed: index 'uk_inspection_active'/,
      /UNIQUE constraint failed: inspection\.arrival_line_id, inspection\.portion_no, inspection\.revision_no/
    ].freeze
    # PostgreSQL(P07, 이식 설계 6.2): 메시지 문자열이 아니라 SQLSTATE 23505 와 제약 이름으로 판별한다.
    # 이름은 app/prj001/db_pg 의 명시 이름이며 위 SQLite 규칙 4개와 같은 대상이다.
    # 적치·피킹 지시(warehouse_task)와 출고 지시(outbound_order)의 유일 제약은 DDL에서 이름을 주지 않아 PostgreSQL이 붙인
    # 자동 이름이다(MVP-FIX-01). 출고 지시 쪽은 63바이트 제한으로 열 이름 끝이 잘린다.
    # test/pg 의 시험이 pg_constraint 의 실제 이름이 이 목록에 있는지 확인한다.
    DOCUMENT_CONSTRAINTS = %w[uk_inbound_doc_no uk_arrival_doc_no uk_inspection_active uk_inspection_part
                              warehouse_task_warehouse_id_owner_id_task_no_key
                              outbound_order_warehouse_id_owner_id_source_system_ext_orde_key].freeze
    # 문서 중복을 호출자에게 알릴 때 쓰는 고정 코드.
    DOCUMENT_CONFLICT_CODE = "DOCUMENT_CONFLICT".freeze

    # 오류가 문서 테이블의 업무 유일성 규칙 위반(RecordNotUnique)인지 판별한다.
    def self.document_conflict?(error)
      return false unless error.is_a?(ActiveRecord::RecordNotUnique)

      name = constraint_name(error)
      return DOCUMENT_CONSTRAINTS.include?(name) if name

      DOCUMENT_UNIQUE.any? { |pattern| pattern.match?(error.message.to_s) }
    end

    # PostgreSQL 오류의 진단 필드에서 위반된 제약 이름을 읽는다. SQLite 오류(진단 필드 없음)는 nil.
    def self.constraint_name(error)
      cause = error.cause
      return nil unless defined?(PG::PG_DIAG_CONSTRAINT_NAME) && cause.respond_to?(:result) && cause.result.respond_to?(:error_field)

      cause.result.error_field(PG::PG_DIAG_CONSTRAINT_NAME)
    end

    # P09-03: 외부에 내보낼 때 다른 코드로 바꾸는 엔진 코드. 증빙 id 가 없다는 사실은 다른 "없음"과 같은 코드로 응답한다.
    EXTERNAL_CODE = { "EVIDENCE_REQUIRED" => "NOT_FOUND" }.freeze

    # P09-03: EvidenceService 의 ServiceError 코드 => HTTP 상태. 표에 없는 ServiceError 는 호출자 입력이 아니므로
    # 고정 코드 하나로 500 을 응답한다(예외 메시지·코드를 노출하지 않음).
    SERVICE_STATUS = { "REASON" => 400, "SELF_APPROVAL" => 403 }.freeze

    # 예외를 Result(status, code, line_no) 로 변환한다.
    # mode: 인증 모드 ("user" 또는 "legacy"). 기본값은 서버 설정을 따른다.
    def self.call(error, mode: Rails.configuration.x.wms.auth_mode)
      # BUSY 는 어떤 예외 종류든 503 으로 응답한다 (호출자가 잠시 후 다시 시도할 수 있음).
      return Result.new(503, "BUSY", nil) if Busy.busy?(error)

      return Result.new(404, "NOT_FOUND", error.hidden_line_no) if error.is_a?(HiddenTarget::Concealed)

      case error
      when BusinessEngine::Error
        code = error.message
        code = "NOT_FOUND" if mode == "user" && code == HIDDEN_REFERENCE
        if mode == "user" && SOURCE_CONFLICT.include?(code)
          Rails.logger.info("[wms] source conflict (internal #{code})")
          return Result.new(409, SOURCE_CONFLICT_CODE, nil) # line_no, 파라미터, 기존 id 는 노출하지 않음
        end
        if INTERNAL.include?(code)
          Rails.logger.error("[wms] engine consistency check failed: #{code}")
          return Result.new(500, INTERNAL_CODE, nil)
        end
        # 표에 없는 코드는 엔진의 업무 거절로 보고 422 로 응답하되, 검토할 수 있게 경고 로그를 남긴다.
        status = STATUS.fetch(code) do
          Rails.logger.warn("[wms] unmapped engine reason #{code.inspect}, answering 422")
          422
        end
        Result.new(status, EXTERNAL_CODE.fetch(code, code), error.respond_to?(:line_no) ? error.line_no : nil)
      when ServiceError
        status = SERVICE_STATUS[error.message]
        return Result.new(status, error.message, nil) if status

        Rails.logger.error("[wms] unmapped service error #{error.message.to_s[0, 40].inspect}")
        Result.new(500, INTERNAL_CODE, nil)
      when ActiveRecord::RecordNotFound
        Result.new(404, "NOT_FOUND", nil)
      when ActiveRecord::RecordNotUnique
        document_conflict?(error) ? Result.new(409, DOCUMENT_CONFLICT_CODE, nil) : Result.new(500, "DB_ERROR", nil)
      else # StatementInvalid, RecordInvalid: BUSY 가 아닌 데이터베이스 결함
        Result.new(500, "DB_ERROR", nil)
      end
    end
  end
end
