module Ui::SystemHelper
  ROLE_LABELS = {
    "INBOUND" => "반입 담당", "RECEIVER" => "입고 확정", "RETURNER" => "미인수 반송", "PUTAWAY" => "적치 담당",
    "OUTBOUND" => "출고 지시·예약·할당", "PICKER" => "피킹 담당", "SHIPPER" => "출고 검수·확정",
    "HOLDER" => "재고 보류·해제", "ORDER_CANCELLER" => "주문 취소", "EXCEPTION_MANAGER" => "예외 처리",
    "DAY_MANAGER" => "업무일 개시·마감", "COUNTER" => "실사 등록", "SUPERVISOR" => "실사 승인",
    "CANCELLER" => "실사 취소", "COUNT_EXECUTOR" => "부족 실사", "LOSS_EXECUTOR" => "분실 처분",
    "VIEWER" => "재고 조회", "AUDITOR" => "원장·감사 조회", "USER_ADMIN" => "범위별 권한 관리자"
  }.freeze
  EVENT_LABELS = {
    "USER_CREATED" => "사용자 등록", "USER_DISABLED" => "계정 중지", "USER_ENABLED" => "계정 활성화",
    "GRANTED" => "역할 부여", "REVOKED" => "역할 회수", "join" => "그룹 가입", "leave" => "그룹 제외",
    "rename" => "표시명 변경", "team" => "그룹 등록", "rename_team" => "그룹명 변경", "delete_team" => "그룹 삭제",
    "permissions" => "그룹 권한 저장", "unrestricted" => "기본 메뉴 복원", "menu" => "메뉴 변경",
    "program" => "프로그램 변경", "code" => "코드 저장"
  }.freeze

  def role_name(role) = "#{ROLE_LABELS.fetch(role, '업무 역할')} (#{role})"
  def event_name(operation) = EVENT_LABELS.fetch(operation, operation)
end
