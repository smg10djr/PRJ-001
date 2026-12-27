module Wms
  # U-04: 화면에 나오는 코드의 한국어 이름. JSON API 는 코드를 그대로 보낸다. 여기 없는 코드는 바꾸지 않고 보여 준다.
  module CodeNames
    EVIDENCE_STATUS = { "PENDING" => "승인 대기", "APPROVED" => "승인됨", "CANCELLED" => "취소됨", "CONSUMED" => "확정됨" }.freeze
    EVIDENCE_PURPOSE = { "SHORTAGE_COUNT" => "부족 실사", "MISSING" => "분실 실사" }.freeze
    AUDIT_KIND = { "REGISTERED" => "실사 등록", "APPROVAL_COMMITTED" => "실사 승인", "CANCELLED" => "실사 취소", "APPROVER_RECHECK" => "승인자 재확인",
                   "COMMAND_COMMITTED" => "업무 처리", "REPLAY_ALLOWED" => "같은 요청 재전송", "DENIED" => "거절", "GRANTED" => "역할 부여", "REVOKED" => "역할 회수" }.freeze
    AUDIT_DECISION = { "ALLOW" => "허용", "DENY" => "거절" }.freeze
    AUDIT_REASON = { "OK" => "정상", "NO_GRANT" => "권한 없음", "USER_INACTIVE" => "중지된 계정", "ACTION_MISMATCH" => "허용하지 않은 동작", "GRANT_REVOKED" => "회수된 권한",
                     "NOT_ORIGIN" => "처음 요청한 사람이 아님", "NOT_OWNER" => "요청한 사람이 아님", "SCOPE_CHANGED" => "창고·화주가 다름", "APPROVER_REVOKED" => "승인자 권한 회수됨",
                     "SELF_APPROVAL" => "본인 승인", "APPROVER_VALID" => "승인자 권한 확인", "USER_ADMIN" => "계정 관리", "BOOTSTRAP" => "처음 설정", "ADMIN_RECOVERY" => "관리자 복구" }.freeze
    CHANNEL = { "UI" => "화면", "API" => "연동(API)", "AI" => "AI", "OPS" => "운영 명령" }.freeze
    ACTION = ScenarioCatalog::GROUPS.values.reduce(:merge).transform_values(&:first).merge(
      "CHECK_DISPOSE:PASS" => "불합격 정상 처분", "CHECK_DISPOSE:DAMAGE" => "불합격 파손 처분", "CHECK_DISPOSE:WRONG_PICK" => "불합격 오피킹 처분", "CHECK_DISPOSE:MISSING" => "불합격 분실 처분",
      "EVIDENCE_REGISTER" => "실사 등록", "EVIDENCE_APPROVE" => "실사 승인", "EVIDENCE_CANCEL" => "실사 취소", "EVIDENCE_LIST" => "실사 증빙 조회", "AUDIT_READ" => "감사 이벤트 조회",
      "STOCK_READ" => "재고 조회", "LEDGER_READ" => "원장 조회", "MASTER_WRITE" => "기준정보 등록·수정", "USER_ADMIN" => "사용자·권한 관리", "DAY_OPEN" => "업무일 열기", "DAY_CLOSE" => "업무일 마감",
      "INBOUND_CANDIDATES" => "예정 제안 자료 조회", "ARRIVAL_CANDIDATES" => "도착 제안 자료 조회", "INSPECTION_CANDIDATES" => "검수 제안 자료 조회", "RECEIPT_CANDIDATES" => "입고 확정 제안 자료 조회"
    ).freeze

    module_function

    # "2026-12-18T01:23:45.678Z" -> "2026-12-18 10:23:45" (한국 시간)
    def korean_time(instant) = instant && Time.iso8601(instant).getlocal("+09:00").strftime("%Y-%m-%d %H:%M:%S")

    def named(names, code) = code && names.fetch(code, code)
    def choices(names, codes) = codes.map { |code| [names.fetch(code, code), code] }
  end
end
