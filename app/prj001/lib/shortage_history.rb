module BusinessEngine
  # 부족(shortage) 건의 이력 관리. 부족 건은 ShortageEntry 행을 쌓는 방식(추가 전용)으로 기록하고,
  # 건별 미해결 수량은 VShortageStatus 뷰로 계산한다.
  class Executor
    private

    # 현재 주문 라인의 부족 건 목록(건 번호 순).
    def cases_for_line
      VShortageStatus.where(outbound_line_id:@order.id).order(:case_id)
    end

    # 새 부족 건을 연다. 건 번호(case_id)는 만든 사건의 번호와 같다.
    def open_case(reason,qty,hold:nil,slice:nil,replaced:0)
      ShortageEntry.create!(case_id:@event.id,event_id:@event.id,outbound_line_id:@order.id,
        action:reason,qty:qty,hold_id:hold,slice_id:slice,reallocated_qty:replaced)
      @event.id
    end

    # 부분 재시도가 기존 부족 건과 겹칠 수 있으므로, 이미 열린 건이 덮지 못한 부분만 새로 연다.
    def track_reservation(requested)
      cover_cases("SECURE",@qty)
      gap=requested-@qty
      return {} unless gap.positive?
      pending=cases_for_line.sum{|r| BigDecimal(r.unresolved_qty.to_s)}
      amount=gap-pending
      amount.positive? ? {"case_id"=>open_case("RESERVE_SHORT",amount)} : {}
    end

    # 미해결 부족 건을 앞선 건부터 amount 만큼 해소한다. 해소 뒤 미해결이 음수인 건이 있으면 CASE_DRIFT 로 거절한다.
    def cover_cases(action,amount)
      cases_for_line.where("unresolved_qty>0").each do |row|
        break unless amount.positive?
        take=[amount,BigDecimal(row.unresolved_qty.to_s)].min
        ShortageEntry.create!(case_id:row.case_id,event_id:@event.id,outbound_line_id:@order.id,
          action:action,qty:take)
        amount-=take
      end
      guard(!cases_for_line.where("unresolved_qty<0").exists?,"CASE_DRIFT")
    end

    # 예약을 amount 만큼 푼 뒤, 해소됐던 건을 나중 번호부터 다시 연다(ADR-DEV-032). 해소 수량은 대체 할당 + SECURE - REOPEN 이며,
    # 일반 예약이 섞여 있어도 해소 수량부터 풀린 것으로 본다. 다시 연 건 번호를 돌려준다.
    def reopen_cases(amount)
      cases_for_line.reverse_order.each_with_object([]) do |row,opened|
        covered=(BigDecimal(row.reallocated_qty.to_s)+BigDecimal(row.secured_qty.to_s)-BigDecimal(row.reopened_qty.to_s)).round(3)
        guard(covered>=0,"CASE_DRIFT")
        take=[amount,covered].min
        next unless take.positive?
        ShortageEntry.create!(case_id:row.case_id,event_id:@event.id,outbound_line_id:@order.id,action:"REOPEN",qty:take)
        amount-=take
        opened << row.case_id
      end
    end

    # 미해결 합계는 주문에서 예약되지 않고 남은 수량을 넘을 수 없다(CASE_DRIFT).
    def check_case_gap
      unresolved=cases_for_line.sum{|r| BigDecimal(r.unresolved_qty.to_s)}.round(3)
      gap=@order.request_qty-@order.issued_qty-@order.cancelled_qty-@claims.sum(:open_qty)
      guard(unresolved<=gap,"CASE_DRIFT")
    end
  end

  # 부족 건 담당자 지정.
  class OutboundChanges
    private

    # 아직 해결되지 않았거나 조사 중인 건에만 담당자를 지정할 수 있다(그 외는 CASE_CLOSED).
    def assign_shortage(args)
      row=cases_for_line.find_by(case_id:@i["case_id"])
      guard(row && (row.unresolved_qty.positive? || row.investigation_open==1),"CASE_CLOSED")
      ShortageEntry.create!(case_id:row.case_id,event_id:@event.id,outbound_line_id:@order.id,
        action:"ASSIGN",qty:0,assignee_id:@i.fetch("assignee_id"))
      @response["case_id"]=row.case_id
    end
  end
end
