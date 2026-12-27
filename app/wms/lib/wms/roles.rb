require "digest"
require "json"

module Wms
  # D2: 역할 표는 코드에 둔다. 권한 부여(grant) 행에는 역할 이름만 저장한다.
  module Roles
    # 역할 이름 => 해당 역할이 수행할 수 있는 동작 코드 목록.
    # "CHECK_DISPOSE:MISSING" 처럼 ":" 이 붙은 코드는 세부 구분(처분 종류)별로 권한을 나눈 것이다.
    MAP = {
      "INBOUND" => %w[INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER TRANSFER_PLAN_REGISTER INBOUND_REVISE], "RECEIVER" => %w[RECEIPT_CONFIRM],
      "RETURNER" => %w[CUSTODY_RETURN], "PUTAWAY" => %w[PUTAWAY_TASK_CREATE PUTAWAY_EXECUTE],
      # MVP S3: 출고. 지시·예약·할당 / 피킹 / 검수·확정.
      "OUTBOUND" => %w[OUTBOUND_REGISTER STOCK_RESERVE STOCK_ALLOCATE STOCK_UNRESERVE STOCK_DEALLOCATE],
      "PICKER" => %w[PICK_TASK_CREATE PICK_EXECUTE PICK_SHORTAGE PICK_RETURN PICK_TASK_CANCEL],
      "SHIPPER" => %w[OUTBOUND_CHECK SHIP_CONFIRM],
      # MVP S4: 보류·해제.
      "HOLDER" => %w[STOCK_HOLD RELEASE_HOLD],
      # ADR-DEV-027: 주문 취소. 되돌릴 수 없어 출고 담당과 나눈다. 피킹 부족 신고와 되돌림은 PICKER 가 한다.
      "ORDER_CANCELLER" => %w[OUTBOUND_CANCEL],
      # ADR-DEV-030: 관리자의 예외 판단. 처분을 실행한 관리자가 곧 승인자다. 분실 처분은 실사 승인이 따로 있어 LOSS_EXECUTOR 가 한다.
      "EXCEPTION_MANAGER" => %w[SHORTAGE_ASSIGN CHECK_DISPOSE:PASS CHECK_DISPOSE:DAMAGE CHECK_DISPOSE:WRONG_PICK],
      # ADR-DEV-026: 업무일 담당. 모든 창고·화주에 있어야 효력이 있다.
      "DAY_MANAGER" => %w[DAY_OPEN DAY_CLOSE],
      "COUNTER" => %w[EVIDENCE_REGISTER], "SUPERVISOR" => %w[EVIDENCE_APPROVE],
      "CANCELLER" => %w[EVIDENCE_CANCEL], "COUNT_EXECUTOR" => %w[SHORTAGE_COUNT],
      "LOSS_EXECUTOR" => %w[CHECK_DISPOSE:MISSING], "VIEWER" => %w[STOCK_READ],
      # ADR-DEV-034: 기준정보 담당. 상품·거래처·위치·LOT의 등록, 수정, 사용중지.
      "MASTER_MANAGER" => %w[MASTER_WRITE],
      "AUDITOR" => %w[LEDGER_READ AUDIT_READ], "USER_ADMIN" => %w[USER_ADMIN]
    }.freeze
    # 정책 버전: 역할 표(MAP)의 JSON 해시 앞 12자리로 만든다.
    # 역할 표가 바뀌면 버전이 자동으로 바뀌므로, 감사 행을 보면 어느 정책으로 판정했는지 알 수 있다.
    POLICY_VERSION = ("auth-v1:" + Digest::SHA256.hexdigest(JSON.generate(MAP))[0, 12]).freeze

    # 주어진 동작(action)을 수행할 수 있는 역할 이름 목록을 반환한다.
    def self.roles_for(action) = MAP.select { |_role, actions| actions.include?(action) }.keys

    # name 이 정의된 역할인지 확인한다.
    def self.role?(name) = MAP.key?(name)
  end
end
