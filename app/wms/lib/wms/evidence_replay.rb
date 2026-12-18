module Wms
  # P09-03 Q6-B. 승인·취소 재전송의 "같은 사용자·같은 결과" 판정. 읽기 전용이며 쓰기를 하지 않는다.
  # 서비스가 EVIDENCE_STATE 를 낸 직후에만 부른다: 그 시점에 호출자의 권한과 자기 승인 금지는 이미 통과했다.
  # 다른 사람이 처리했거나 결과가 다르면 false 이며, 그 사람이 누구인지·왜 취소했는지는 알리지 않는다.
  module EvidenceReplay
    module_function

    # 증빙이 APPROVED 이고 승인자가 호출자 본인인가.
    def approved_by?(evidence_id, user_id)
      row = Sql.one("SELECT status, approved_by FROM count_evidence WHERE evidence_id=?", evidence_id)
      !row.nil? && row[:status] == "APPROVED" && row[:approved_by] == user_id
    end

    # 증빙이 CANCELLED 이고, 그 CANCELLED 감사 행의 행위자가 호출자이며 사유가 요청과 같은가.
    def cancelled_by?(evidence_id, user_id, reason)
      return false unless Sql.value("SELECT status FROM count_evidence WHERE evidence_id=?", evidence_id) == "CANCELLED"

      audit = Sql.one("SELECT actor_id, reason_code FROM auth_audit WHERE evidence_id=? AND kind='CANCELLED' ORDER BY audit_id DESC LIMIT 1", evidence_id)
      !audit.nil? && audit[:actor_id] == user_id && audit[:reason_code] == reason
    end
  end
end
