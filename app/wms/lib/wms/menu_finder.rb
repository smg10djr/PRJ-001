module Wms
  # LLM-03 (Q10): 이름으로 WMS 화면을 찾는다. 경로는 아래 고정 목록뿐이며, 화면을 열면 그 화면이 권한을 다시 확인한다.
  # 사용자가 어느 창고·화주에서든 해당 동작 권한을 하나라도 가진 화면만 알려 준다.
  module MenuFinder
    SCREENS = [
      { name: "반입", path: "/ui/inbound", actions: %w[INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER RECEIPT_CONFIRM CUSTODY_RETURN TRANSFER_PLAN_REGISTER INBOUND_REVISE] },
      { name: "적치", path: "/ui/putaway", actions: %w[PUTAWAY_TASK_CREATE PUTAWAY_EXECUTE] },
      { name: "출고", path: "/ui/outbound", actions: %w[OUTBOUND_REGISTER STOCK_RESERVE STOCK_ALLOCATE PICK_TASK_CREATE PICK_EXECUTE OUTBOUND_CHECK SHIP_CONFIRM] },
      { name: "보류", path: "/ui/holds", actions: %w[STOCK_HOLD RELEASE_HOLD] },
      { name: "예외 처리", path: "/ui/exceptions", actions: %w[PICK_SHORTAGE PICK_RETURN OUTBOUND_CANCEL EVIDENCE_REGISTER EVIDENCE_APPROVE EVIDENCE_CANCEL SHORTAGE_COUNT
                                                                 PICK_TASK_CANCEL STOCK_DEALLOCATE STOCK_UNRESERVE SHORTAGE_ASSIGN
                                                                 CHECK_DISPOSE:PASS CHECK_DISPOSE:DAMAGE CHECK_DISPOSE:WRONG_PICK CHECK_DISPOSE:MISSING] },
      { name: "재고·가용량", path: "/ui/stock", actions: %w[STOCK_READ] },
      { name: "기준정보", path: "/ui/masters", actions: %w[STOCK_READ] },
      { name: "실사 증빙", path: "/ui/count-evidences", actions: %w[EVIDENCE_REGISTER EVIDENCE_APPROVE EVIDENCE_CANCEL AUDIT_READ] },
      { name: "감사 이벤트", path: "/ui/audit-events", actions: %w[AUDIT_READ] },
      { name: "업무일", path: "/ui/business-day", actions: %w[DAY_OPEN DAY_CLOSE] },
      { name: "AI 제안", path: "/ui/proposals", actions: ProposalKind.actions }
    ].freeze

    module_function

    # name 이 없으면 접근 가능한 화면 전부. 공백, 기호, 대소문자는 무시하고 부분 일치로 찾는다.
    def call(user_id, name: nil)
      wanted = plain(name.to_s)
      SCREENS.select { |screen| plain(screen[:name]).include?(wanted) && screen[:actions].any? { |action| Grants.any_open?(user_id, action) } }
             .map { |screen| { name: screen[:name], view_path: screen[:path] } }
    end

    def plain(text) = text.downcase.gsub(/[^[:alnum:]]/, "")
  end
end
