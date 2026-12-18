module Wms
  # P09-03 (API 계약 8.1절). 증빙 HTTP 경로가 "없음(404)"과 "권한 거절(403)"을 가를 때 쓰는 읽기 전용 조회.
  # SELECT 만 하며 아무것도 쓰지 않는다. EvidenceService 의 판정을 대신하지 않는다: 서비스는 그대로 먼저 판정하고,
  # 이 객체는 서비스가 낸 NO_GRANT 를 외부 응답으로 바꿀 때와 등록 대상이 없을 때만 쓰인다.
  module EvidenceScope
    module_function

    # 등록 대상의 창고/화주 쌍. EvidenceService.scope_of 와 같은 SELECT 이며 보류·검수의 상태는 보지 않는다.
    # 대상이 없거나 purpose/ID 형식이 맞지 않으면 nil.
    def target_pair(purpose, hold_id, check_id)
      row = case purpose
            when "SHORTAGE_COUNT"
              Sql.one("SELECT s.warehouse_id, s.owner_id FROM stock_hold h JOIN stock_slice s ON s.slice_id=h.slice_id WHERE h.hold_id=?", hold_id) if hold_id.is_a?(Integer)
            when "MISSING"
              Sql.one("SELECT k.warehouse_id, k.owner_id FROM outbound_check c JOIN stock_commitment k ON k.commitment_id=c.commitment_id WHERE c.check_id=?", check_id) if check_id.is_a?(Integer)
            end
      row && [row[:warehouse_id], row[:owner_id]]
    end

    # 증빙 행의 창고/화주 쌍. 증빙이 없으면 nil.
    def evidence_pair(evidence_id)
      row = Sql.one("SELECT warehouse_id, owner_id FROM count_evidence WHERE evidence_id=?", evidence_id)
      row && [row[:warehouse_id], row[:owner_id]]
    end

    # 그 쌍에서 호출자가 어떤 역할로든 유효(미회수·ACTIVE) 권한을 갖는가.
    def any_role?(user_id, pair)
      return false unless pair

      !Sql.value(<<~SQL, user_id, pair[0], pair[1]).nil?
        SELECT 1 FROM scope_grant g JOIN wms_user u ON u.user_id=g.user_id
        WHERE g.user_id=? AND g.warehouse_id=? AND g.owner_id=? AND g.revoked_at IS NULL AND u.status='ACTIVE' LIMIT 1
      SQL
    end
  end
end
