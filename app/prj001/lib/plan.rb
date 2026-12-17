module BusinessEngine
  class Plan
    # event, input types, mandatory action order, public output types
    FLOWS = {
      "SHORTAGE_ASSIGN"=>["SHORTAGE_ASSIGN",%w[outbound_line_id case_id assignee_id],%w[CREATE_EVENT APPLY_SHORTAGE_ASSIGN],%w[event_id]],
      "PICK_TASK_CANCEL"=>["PICK_TASK_CANCEL",%w[outbound_line_id task_line_id cancel_qty],%w[CREATE_EVENT APPLY_PICK_TASK_CANCEL],%w[event_id]],
      "CHECK_DISPOSE"=>["CHECK_DISPOSE",%w[outbound_line_id check_id evidence_id disposition dispose_qty],%w[CREATE_EVENT APPLY_CHECK_DISPOSE],%w[event_id]],
      "SHORTAGE_COUNT"=>["SHORTAGE_COUNT",%w[hold_id evidence_id counted_qty],%w[CREATE_EVENT APPLY_SHORTAGE_COUNT],%w[event_id]],
      "STOCK_UNRESERVE"=>["UNRESERVE",%w[outbound_line_id release_qty],%w[CREATE_EVENT APPLY_UNRESERVE],%w[event_id]],
      "STOCK_DEALLOCATE"=>["DEALLOCATE",%w[outbound_line_id commitment_id release_qty],%w[CREATE_EVENT APPLY_DEALLOCATE],%w[event_id]],
      "PICK_SHORTAGE"=>["PICK_SHORTAGE",%w[outbound_line_id task_line_id short_qty],%w[CREATE_EVENT APPLY_PICK_SHORTAGE],%w[event_id]],
      "PICK_RETURN"=>["PICK_RETURN",%w[outbound_line_id commitment_id slice_id return_qty],%w[CREATE_EVENT APPLY_PICK_RETURN],%w[event_id]],
      "OUTBOUND_CANCEL"=>["OUTBOUND_CANCEL",%w[outbound_line_id cancel_qty],%w[CREATE_EVENT APPLY_OUTBOUND_CANCEL],%w[event_id]],
      "STOCK_HOLD"=>["HOLD",%w[slice_id hold_reason hold_qty],%w[HOLD_STOCK RECORD_HOLD_EVENT],%w[event_id hold_id]],
      "RELEASE_HOLD"=>["RELEASE_HOLD",%w[hold_id],%w[RELEASE_HOLD RECORD_HOLD_EVENT],%w[event_id hold_id]],
      "SHIP_CONFIRM"=>["SHIP", %w[outbound_line_id commitment_id ship_qty],
        %w[CHECK_SHIP CREATE_EVENT CREATE_SHIPMENT USE_CHECKS SHIP_STOCK], %w[event_id shipment_id]],
      "PICK_EXECUTE"=>["PICK", %w[task_line_id pick_qty],
        %w[CHECK_PICK CREATE_EVENT PICK_STOCK ADVANCE_TASK], %w[event_id commitment_id]],
      "RECEIPT_CONFIRM"=>["RECEIPT", %w[arrival_line_id inspection_id confirmed_qty],
        %w[CHECK_RECEIPT CREATE_EVENT CREATE_RECEIPT CREATE_RECEIPT_LINE ACCEPT_CUSTODY POST_STOCK], %w[event_id receipt_id receipt_line_id]],
      "PUTAWAY_EXECUTE"=>["PUTAWAY", %w[task_line_id move_qty],
        %w[CHECK_TASK CREATE_EVENT TRANSFER_STOCK ADVANCE_TASK], %w[event_id]],
      "STOCK_RESERVE"=>["RESERVE", %w[outbound_line_id reserve_qty],
        %w[CHECK_RESERVE CREATE_EVENT RESERVE_STOCK], %w[event_id commitment_id]],
      "STOCK_ALLOCATE"=>["ALLOCATE", %w[outbound_line_id slice_id allocate_qty],
        %w[CHECK_ALLOCATE CREATE_EVENT ALLOCATE_STOCK], %w[event_id commitment_id]]
    }.freeze
    # handler, typed arguments, typed outputs
    ACTIONS = {
      "APPLY_SHORTAGE_ASSIGN"=>[:assign_shortage,%w[event_id],[]],
      "APPLY_PICK_TASK_CANCEL"=>[:pick_task_cancel,%w[event_id qty],[]],
      "APPLY_CHECK_DISPOSE"=>[:dispose_check,%w[event_id qty],[]],
      "APPLY_SHORTAGE_COUNT"=>[:resolve_count,%w[event_id qty],[]],
      "APPLY_UNRESERVE"=>[:unreserve,%w[event_id qty],[]],
      "APPLY_DEALLOCATE"=>[:deallocate,%w[event_id qty],[]],
      "APPLY_PICK_SHORTAGE"=>[:pick_shortage,%w[event_id qty],[]],
      "APPLY_PICK_RETURN"=>[:pick_return,%w[event_id qty],[]],
      "APPLY_OUTBOUND_CANCEL"=>[:outbound_cancel,%w[event_id qty],[]],
      "HOLD_STOCK"=>[:hold_stock,%w[slice_id hold_reason qty],%w[hold_id]],
      "RELEASE_HOLD"=>[:release_hold,%w[hold_id],[]],
      "RECORD_HOLD_EVENT"=>[:record_hold_event,%w[command_id hold_id],%w[event_id]],
      "CHECK_SHIP"=>[:check_ship,%w[outbound_line_id commitment_id qty],[]],
      "CREATE_SHIPMENT"=>[:create_shipment,%w[event_id commitment_id qty],%w[shipment_id]],
      "USE_CHECKS"=>[:use_checks,%w[shipment_id commitment_id qty],[]],
      "SHIP_STOCK"=>[:ship_stock,%w[event_id shipment_id qty],[]],
      "CHECK_PICK"=>[:check_pick,%w[task_line_id qty],[]],
      "PICK_STOCK"=>[:pick_stock,%w[event_id task_line_id qty],%w[commitment_id]],
      "CHECK_RECEIPT"=>[:check_receipt,%w[arrival_line_id inspection_id qty],[]],
      "CHECK_TASK"=>[:check_task,%w[task_line_id qty],[]],
      "CHECK_RESERVE"=>[:check_reserve,%w[outbound_line_id qty],[]],
      "CHECK_ALLOCATE"=>[:check_allocate,%w[outbound_line_id slice_id qty],[]],
      "CREATE_EVENT"=>[:create_event,%w[command_id],%w[event_id]],
      "CREATE_RECEIPT"=>[:create_receipt,[],%w[receipt_id]],
      "CREATE_RECEIPT_LINE"=>[:create_line,%w[receipt_id event_id qty],%w[receipt_line_id]],
      "ACCEPT_CUSTODY"=>[:accept_custody,%w[receipt_line_id qty],[]],
      "POST_STOCK"=>[:post,%w[event_id qty],[]],
      "TRANSFER_STOCK"=>[:post,%w[event_id qty],[]],
      "ADVANCE_TASK"=>[:advance_task,%w[task_line_id qty],[]],
      "RESERVE_STOCK"=>[:reserve_stock,%w[event_id qty],%w[commitment_id]],
      "ALLOCATE_STOCK"=>[:allocate_stock,%w[event_id qty],%w[commitment_id]]
    }.freeze
    COMMON = %w[request_key source_id effective_date].freeze
    def self.check(ok, reason)
      raise Error, reason unless ok
    end
    def self.load(code)
      check(FLOWS.key?(code),"UNKNOWN_CODE")
      root = File.expand_path("../config", __dir__)
      raw = File.binread("#{root}/scenarios/#{code.downcase}.yml").gsub("\r\n","\n")
      check(Digest::SHA256.hexdigest(raw) == JSON.parse(File.read("#{root}/approved.json")).fetch(code),"UNAPPROVED")
      compile(code,YAML.safe_load(raw, aliases:false))
    end
    def self.compile(code,p)
      _,fields,actions,results=FLOWS.fetch(code)
      check(p.is_a?(Hash) && p.keys.sort==%w[code inputs result steps version] &&
        p["code"]==code && p["version"].eql?(2) && p["inputs"]==COMMON+fields,"PLAN")
      steps=p["steps"]
      check(steps.is_a?(Array) && steps.all?{|s|s.is_a?(Hash)} && steps.map{|s|s["action"]}==actions,"ORDER")
      types={"system.command_id"=>"command_id"}
      fields.each{|f| types["input.#{f}"]=f.end_with?("_qty") ? "qty" : f}
      ids=%w[input system]
      steps.each do |s|
        id=s["id"]
        check(s.keys.sort==%w[action bind id] && id.is_a?(String) && /\A[a-z][a-z0-9_]*\z/.match?(id) && !ids.include?(id),"STEP_ID")
        ids << id
        _,args,outputs=ACTIONS.fetch(s["action"])
        bindings(s["bind"],args,types)
        outputs.each{|o| types["#{id}.#{o}"]=o}
      end
      bindings(p["result"],results,types)
      p
    end
    def self.bindings(map,keys,types)
      check(map.is_a?(Hash) && map.keys.sort==keys.sort,"PORTS")
      map.each{|port,ref| check(types.key?(ref),"REFERENCE"); check(types[ref]==port,"TYPE") }
    end
  end
end
