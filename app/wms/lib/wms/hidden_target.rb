module Wms
  # OPEN-02 (2026-12-23 사용자 결정): user 모드에서 호출자의 역할이 하나도 없는 창고·화주의 번호는 없는 번호와 똑같이 404 로 답한다.
  # 역할이 하나라도 있으면 원래 거절(403 등)을 그대로 준다. 증빙 경로의 규칙(P09-03 API 계약 8.1절)과 같다.
  # SELECT 만 하고 판정과 기록이 모두 끝난 뒤에 불린다. DENIED 감사 행과 운영 로그에는 원래 사유가 남는다.
  module HiddenTarget
    # 창고·화주를 요청이 아니라 이 번호의 행에서 읽는 명령. 엔진의 scope 와 같은 행을 읽는다.
    SLICE = "SELECT warehouse_id, owner_id FROM stock_slice WHERE slice_id=?".freeze
    TASK = "SELECT s.warehouse_id, s.owner_id FROM warehouse_task_line t JOIN stock_slice s ON s.slice_id=t.from_slice_id WHERE t.task_line_id=?".freeze
    ORDER = "SELECT warehouse_id, owner_id FROM outbound_line WHERE outbound_line_id=?".freeze
    CLAIM = "SELECT warehouse_id, owner_id FROM stock_commitment WHERE commitment_id=?".freeze
    HOLD = "SELECT s.warehouse_id, s.owner_id FROM stock_hold h JOIN stock_slice s ON s.slice_id=h.slice_id WHERE h.hold_id=?".freeze
    TARGETS = {
      "RECEIPT_CONFIRM" => ["arrival_line_id", "SELECT a.warehouse_id, l.owner_id FROM arrival_line l JOIN arrival a ON a.arrival_id=l.arrival_id WHERE l.arrival_line_id=?"],
      "PUTAWAY_EXECUTE" => ["task_line_id", TASK], "PICK_EXECUTE" => ["task_line_id", TASK],
      "STOCK_RESERVE" => ["outbound_line_id", ORDER], "STOCK_ALLOCATE" => ["outbound_line_id", ORDER], "SHIP_CONFIRM" => ["outbound_line_id", ORDER],
      "PICK_SHORTAGE" => ["outbound_line_id", ORDER], "PICK_RETURN" => ["outbound_line_id", ORDER], "OUTBOUND_CANCEL" => ["outbound_line_id", ORDER],
      "PICK_TASK_CANCEL" => ["outbound_line_id", ORDER], "STOCK_DEALLOCATE" => ["outbound_line_id", ORDER], "STOCK_UNRESERVE" => ["outbound_line_id", ORDER],
      "CHECK_DISPOSE" => ["outbound_line_id", ORDER], "SHORTAGE_ASSIGN" => ["outbound_line_id", ORDER],
      "STOCK_HOLD" => ["slice_id", SLICE], "RELEASE_HOLD" => ["hold_id", HOLD], "SHORTAGE_COUNT" => ["hold_id", HOLD]
    }.freeze
    # 엔진이 권한을 판정하기 전이나 판정하면서 내는 사유. 권한이 있는 대상의 업무 거절은 바꾸지 않는다.
    TARGET_ERRORS = %w[DENIED NOT_FOUND UNKNOWN_PRODUCT].freeze

    # 권한이 있는 창고·화주 안에서 함께 보낸 다른 번호. 엔진은 없는 번호에는 404, 다른 화주의 번호에는 이 사유로 답한다.
    # 화면은 한 줄만 보낸다. 여러 줄을 보내는 경로를 열면 줄마다 거절되는 순서를 다시 확인해야 한다.
    REFERENCES = {
      "PUTAWAY_TASK_CREATE" => ["receipt_line_id", %w[BASIS], "SELECT s.warehouse_id, s.owner_id FROM receipt_line r JOIN stock_slice s ON s.slice_id=r.slice_id WHERE r.receipt_line_id=?"],
      # 엔진은 할당 번호가 있는지를 이 검사들보다 먼저 본다.
      "PICK_TASK_CREATE" => ["commitment_id", %w[SOURCE DESTINATION COUNT_REQUIRED PICK_BASIS], CLAIM],
      "SHIP_CONFIRM" => ["commitment_id", %w[SHIP_BASIS], CLAIM],
      # PICK_RETURN 의 할당·구획 번호는 엔진이 주문의 범위 안에서만 찾으므로 없는 번호와 같은 사유가 난다.
      # STOCK_DEALLOCATE 의 할당 번호와 SHORTAGE_ASSIGN 의 부족 건 번호도 같다.
      "PICK_SHORTAGE" => ["task_line_id", %w[CLAIM_LIMIT SHORT_BASIS], TASK],
      "PICK_TASK_CANCEL" => ["task_line_id", %w[CLAIM_LIMIT], TASK],
      "CHECK_DISPOSE" => ["check_id", %w[CHECK_BASIS], "SELECT k.warehouse_id, k.owner_id FROM outbound_check c JOIN stock_commitment k ON k.commitment_id=c.commitment_id WHERE c.check_id=?"],
      "SHORTAGE_COUNT" => ["evidence_id", %w[EVIDENCE_PURPOSE EVIDENCE_USED EVIDENCE_STATE EVIDENCE_SCOPE], "SELECT warehouse_id, owner_id FROM count_evidence WHERE evidence_id=?"]
    }.freeze

    # 호출자에게는 없는 번호로 답할 오류의 표시. 오류 자체(사유)는 그대로이고 ErrorMapper 가 외부 응답만 바꾼다.
    module Concealed
      attr_accessor :hidden_line_no
    end

    module_function

    # 숨길 번호 때문에 난 거절이면 오류에 표시한다. 받은 오류를 그대로 돌려준다.
    def conceal(error, code, input, principal)
      # 지시번호 겹침(409)은 할당 번호가 있어야 난다(없는 번호는 그 전에 404). 그래서 다른 화주의 할당이면 함께 가린다 (ADR-DEV-031).
      # 적치지시의 지시번호 겹침은 없는 입고 줄 번호에도 같은 409 라 가리지 않는다.
      conflict = code == "PICK_TASK_CREATE" && ErrorMapper.document_conflict?(error)
      return error unless (conflict || error.is_a?(BusinessEngine::Error)) && principal && EngineGateway.auth_mode == "user" && input.is_a?(Hash)

      target = TARGETS[code] if TARGET_ERRORS.include?(error.message)
      reference = REFERENCES[code] if conflict || REFERENCES.dig(code, 1)&.include?(error.message)
      return error unless target || reference

      data = input.stringify_keys
      lines = data["lines"]
      rows = lines ? lines.map(&:stringify_keys) : [data] # 이 사유와 겹침은 엔진이 입력 형식을 검사한 뒤에만 난다
      if target
        # 줄이 여럿이면 없는 번호든 숨길 번호든 첫 줄의 번호로 답한다. 그러지 않으면 줄 번호로 둘을 구별할 수 있다.
        key, sql = target
        index = rows.index { |row| (pair = pair_of(sql, row[key])).nil? || hidden?(principal, pair) }
        mark(error, lines && index + 1) if index
      else
        key, _reasons, sql = reference
        mark(error, nil) if rows.any? { |row| (pair = pair_of(sql, row[key])) && hidden?(principal, pair) }
      end
      error
    rescue ActiveRecord::ActiveRecordError => e # 원래 거절을 그대로 주면 번호가 있다는 사실이 드러난다
      Ops.system_fault(trace: nil, action: code, error: e)
      raise
    end

    def mark(error, line_no) = error.extend(Concealed).hidden_line_no = line_no
    def pair_of(sql, id) = Sql.one(sql, id)&.values_at(:warehouse_id, :owner_id)
    def hidden?(principal, pair) = !EvidenceScope.any_role?(principal.user_id, pair)
  end
end
