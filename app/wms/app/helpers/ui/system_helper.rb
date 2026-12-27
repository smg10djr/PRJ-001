module Ui::SystemHelper
  ROLE_LABELS = {
    "INBOUND" => "반입 담당", "RECEIVER" => "입고 확정", "RETURNER" => "미인수 반송", "PUTAWAY" => "적치 담당",
    "OUTBOUND" => "출고 지시·예약·할당", "PICKER" => "피킹 담당", "SHIPPER" => "출고 검수·확정",
    "HOLDER" => "재고 보류·해제", "ORDER_CANCELLER" => "주문 취소", "EXCEPTION_MANAGER" => "예외 처리",
    "DAY_MANAGER" => "업무일 개시·마감", "COUNTER" => "실사 등록", "SUPERVISOR" => "실사 승인",
    "CANCELLER" => "실사 취소", "COUNT_EXECUTOR" => "부족 실사", "LOSS_EXECUTOR" => "분실 처분",
    "VIEWER" => "재고 조회", "MASTER_MANAGER" => "기준정보 담당", "AUDITOR" => "원장·감사 조회", "USER_ADMIN" => "범위별 권한 관리자"
  }.freeze
  EVENT_LABELS = {
    "assign" => "사용자 배정", "unassign" => "사용자 제외", "roles" => "역할 변경",
    "add_paths" => "메뉴 할당", "remove_paths" => "메뉴 해제", "department" => "부서 저장", "notice" => "공지 저장",
    "USER_CREATED" => "사용자 등록", "USER_DISABLED" => "계정 중지", "USER_ENABLED" => "계정 활성화",
    "GRANTED" => "역할 부여", "REVOKED" => "역할 회수", "join" => "그룹 가입", "leave" => "그룹 제외",
    "rename" => "표시명 변경", "team" => "그룹 등록", "rename_team" => "그룹명 변경", "delete_team" => "그룹 삭제",
    "permissions" => "그룹 권한 저장", "unrestricted" => "기본 메뉴 복원", "menu" => "메뉴 변경",
    "program" => "프로그램 변경", "code" => "코드 저장",
    "master_create" => "기준정보 등록", "master_edit" => "기준정보 수정", "master_stop" => "기준정보 사용중지",
    "master_resume" => "기준정보 다시 사용", "master_lot" => "LOT 등록", "master_open" => "창고에서 사용 시작"
  }.freeze

  def role_name(role) = "#{ROLE_LABELS.fetch(role, '업무 역할')} (#{role})"
  def event_name(operation) = EVENT_LABELS.fetch(operation, operation)

  def system_grid(title, rows, columns, pick: nil, toolbar: nil, hint: nil, state: nil, width: 170, &actions)
    render "ui/system/grid", title: title, rows: rows, columns: columns, pick: pick, toolbar: toolbar,
                             hint: hint, state: state, width: width, actions: actions
  end

  def editor_button(id, heading, values = {}, text: "수정", primary: false)
    tag.button(text, type: "button", class: primary ? "btn btn-primary btn-sm" : "btn btn-sm btn-ghost text-info",
               data: { action: "system-editor#open", editor: id, heading: heading, values: values.to_json })
  end

  def state_label(row) = row[:enabled] == 1 ? "사용" : "중지"
  def local_time(ms) = Time.at(ms / 1000.0).getlocal("+09:00").strftime("%Y-%m-%d %H:%M:%S")

  def enabled_input(f, yes = "사용", no = "중지")
    tag.label(safe_join(["상태", f.select(:enabled, [[yes, 1], [no, 0]], {}, class: "select w-full")]))
  end
end
