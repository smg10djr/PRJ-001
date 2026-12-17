module BusinessEngine
  class Executor
    private

    def cases_for_line
      VShortageStatus.where(outbound_line_id:@order.id).order(:case_id)
    end

    def open_case(reason,qty,hold:nil,slice:nil,replaced:0)
      ShortageEntry.create!(case_id:@event.id,event_id:@event.id,outbound_line_id:@order.id,
        action:reason,qty:qty,hold_id:hold,slice_id:slice,reallocated_qty:replaced)
      @event.id
    end

    # A partial retry can overlap an existing shortage. Only open its uncovered part.
    def track_reservation(requested)
      cover_cases("SECURE",@qty)
      gap=requested-@qty
      return {} unless gap.positive?
      pending=cases_for_line.sum{|r| BigDecimal(r.unresolved_qty.to_s)}
      amount=gap-pending
      amount.positive? ? {"case_id"=>open_case("RESERVE_SHORT",amount)} : {}
    end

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
  end

  class OutboundChanges
    private

    def assign_shortage(args)
      row=cases_for_line.find_by(case_id:@i["case_id"])
      guard(row && (row.unresolved_qty.positive? || row.investigation_open==1),"CASE_CLOSED")
      ShortageEntry.create!(case_id:row.case_id,event_id:@event.id,outbound_line_id:@order.id,
        action:"ASSIGN",qty:0,assignee_id:@i.fetch("assignee_id"))
      @response["case_id"]=row.case_id
    end
  end
end
