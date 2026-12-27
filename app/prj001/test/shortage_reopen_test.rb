require_relative "outbound_policy_test"

# SHORT-01 (ADR-DEV-032): releasing a reservation reopens the shortage cases it had resolved. R01~R15, R17.
# Expected values are written by hand. Run through a7_test.rb (bin/check.rb step a7) or directly.
class ShortageReopenTest < OutboundPolicyTest
  # Only the tests of this file; the inherited ones already run as OutboundPolicyTest.
  def self.runnable_methods = public_instance_methods(false).map(&:to_s).grep(/\Atest_r/).sort

  # 90 in the storage slice, 20 held, an order of 80 reserved partially: 70 reserved, a shortage case of 10.
  def short!
    @lab.run(9)
    hold=@lab.issue("STOCK_HOLD",{request_key:"h",source_id:"h",effective_date:DAY,slice_id:2,hold_qty:20,hold_reason:"QA"})
    @case=command("STOCK_RESERVE","partial",reserve_qty:80,policy:PARTIAL).fetch("case_id")
    @lab.issue("RELEASE_HOLD",{request_key:"rel",source_id:"rel",effective_date:DAY,hold_id:hold["hold_id"]})
  end

  # The same, then the missing 10 reserved: the case is resolved.
  def secured!
    short!
    reserve("secure",10)
  end

  def reserve(key,q) = command("STOCK_RESERVE",key,reserve_qty:q)
  def unreserve(key,q) = command("STOCK_UNRESERVE",key,release_qty:q)
  def cancel(key,q) = command("OUTBOUND_CANCEL",key,cancel_qty:q)
  def status(id=@case) = VShortageStatus.find(id)
  def unresolved(id=@case) = status(id).unresolved_qty
  def reopen_rows = ShortageEntry.where(action:"REOPEN").order(:event_id,:case_id).pluck(:case_id,:qty)
  def dec(value) = BigDecimal(value.to_s)

  def gap
    line=OutboundLine.find(order_id)
    line.request_qty-line.issued_qty-line.cancelled_qty-StockCommitment.where(outbound_line_id:order_id).sum(:open_qty)
  end

  # Four error views, foreign keys, and the unresolved total of the line never exceeds what is not reserved.
  def consistent
    clean
    total=VShortageStatus.where(outbound_line_id:order_id).sum{|r| dec(r.unresolved_qty)}
    assert_operator total.round(3),:<=,gap
  end

  def test_r01_releasing_the_covering_reservation_reopens_the_case
    secured!
    assert_equal 0,unresolved
    r=unreserve("un",10)
    assert_equal [@case],r["reopened_case_ids"]
    assert_equal [10,10],[unresolved,gap]
    assert_equal [[@case,10]],reopen_rows
    assert_equal dec(10),dec(status.reopened_qty)
    assert_equal [@case],VShortageStatus.where("unresolved_qty>0").pluck(:case_id)
    consistent
  end

  def test_r02_partial_releases_reopen_up_to_the_covered_quantity
    secured!
    unreserve("a",4)
    assert_equal 4,unresolved
    unreserve("b",3)
    assert_equal 7,unresolved
    unreserve("c",5)
    assert_equal [10,12],[unresolved,gap]
    assert_equal [4,3,3],reopen_rows.map(&:last)
    consistent
  end

  def test_r03_the_covered_quantity_is_released_before_the_ordinary_one
    secured!
    unreserve("a",5)
    assert_equal [5,5],[unresolved,gap]
    consistent
  end

  def test_r04_the_newest_case_reopens_first
    failed_check(5)
    a=dispose("DAMAGE",3).fetch("case_id")
    b=dispose("WRONG_PICK",2).fetch("case_id")
    reserve("r",5)
    assert_equal [0,0],[unresolved(a),unresolved(b)]
    r=unreserve("u",4)
    assert_equal [b,a],r["reopened_case_ids"]
    assert_equal [2,2,4],[unresolved(b),unresolved(a),gap]
    consistent
  end

  def test_r05_an_automatic_replacement_counts_as_covered
    @lab.run(5)
    Location.create!(warehouse_id:1,location_id:4,location_type:"STORAGE",allocatable:"Y")
    line=@lab.results[4]["receipt_line_id"]
    t1=@lab.task("PUTAWAY",line,[80],"TP1",1,2)
    t2=@lab.task("PUTAWAY",line,[10],"TP2",1,4)
    @lab.step(7,task_line_id:t1["line_ids"].first,move_qty:80)
    @lab.step(8,task_line_id:t2["line_ids"].first,move_qty:10)
    (9..12).each{|n| @lab.results[n]=@lab.execute_step(n)}
    pick(70)
    r=shortage
    assert_equal "REALLOCATED",r["state"]
    command("STOCK_DEALLOCATE","d",commitment_id:r["commitment_id"],release_qty:10)
    assert_empty reopen_rows
    back=unreserve("u",10)
    assert_equal [r["case_id"]],back["reopened_case_ids"]
    assert_equal [10,1,10],[unresolved(r["case_id"]),status(r["case_id"]).investigation_open,gap]
    consistent
  end

  def test_r06_resolve_and_reopen_repeat
    secured!
    unreserve("a",10)
    reserve("again",4)
    assert_equal 6,unresolved
    unreserve("b",4)
    assert_equal [10,10],[unresolved,gap]
    consistent
  end

  def test_r07_the_assignee_is_kept_and_can_be_changed
    short!
    command("SHORTAGE_ASSIGN","as",case_id:@case,assignee_id:7)
    reserve("secure",10)
    reject("CASE_CLOSED"){command("SHORTAGE_ASSIGN","closed",case_id:@case,assignee_id:8)}
    unreserve("u",10)
    assert_equal 7,status.assignee_id
    command("SHORTAGE_ASSIGN","open",case_id:@case,assignee_id:8)
    assert_equal 8,status.assignee_id
    consistent
  end

  def test_r08_a_cancellation_reduces_a_reopened_case
    secured!
    unreserve("u",10)
    cancel("c",4)
    assert_equal [4,6,6],[status.reduced_qty,unresolved,gap]
    consistent
  end

  def test_r09_after_a_cancellation_took_the_covering_quantity_a_later_release_still_reopens
    secured!
    cancel("c",10)
    assert_equal [0,0],[unresolved,gap]
    unreserve("u",1)
    assert_equal [1,1],[unresolved,gap]
    consistent
  end

  def test_r10_nothing_reopens_without_a_covered_case_or_without_a_reservation_release
    @lab.run(11)
    command("STOCK_DEALLOCATE","D",commitment_id:claim_id,release_qty:30)
    r=unreserve("U",30)
    refute r.key?("reopened_case_ids")
    assert_equal 0,ShortageEntry.count
    consistent
  end

  def test_r10b_deallocation_and_cancellation_do_not_reopen
    secured!
    c=command("STOCK_ALLOCATE","A",slice_id:2,allocate_qty:30)
    command("STOCK_DEALLOCATE","D",commitment_id:c["commitment_id"],release_qty:30)
    cancel("c",20)
    assert_empty reopen_rows
    assert_equal 0,unresolved
    consistent
  end

  def test_r11_the_same_request_replays_and_other_content_conflicts
    secured!
    first=unreserve("u",10)
    before=snapshot
    assert_equal first,unreserve("u",10)
    assert_equal before,snapshot
    reject("REQUEST_CONFLICT"){unreserve("u",9)}
    assert_equal 1,reopen_rows.size
    consistent
  end

  def test_r12_a_fault_at_the_reopen_row_rolls_everything_back
    secured!
    hook=->(*args){raise Error,"FAULT" if args.last[:sql].include?('INSERT INTO "shortage_entry"')}
    reject("FAULT"){ActiveSupport::Notifications.subscribed(hook,"sql.active_record"){unreserve("u",10)}}
    unreserve("u",10)
    assert_equal 10,unresolved
    consistent
  end

  def test_r13_releasing_more_than_reserved_changes_nothing
    secured!
    reject("POOL"){unreserve("u","80.001")}
    consistent
  end

  def test_r14_three_decimals_are_exact
    @lab.run(9)
    hold=@lab.issue("STOCK_HOLD",{request_key:"h",source_id:"h",effective_date:DAY,slice_id:2,hold_qty:"10.3",hold_reason:"QA"})
    @case=command("STOCK_RESERVE","partial",reserve_qty:80,policy:PARTIAL).fetch("case_id")
    assert_equal dec("0.3"),dec(unresolved)
    @lab.issue("RELEASE_HOLD",{request_key:"rel",source_id:"rel",effective_date:DAY,hold_id:hold["hold_id"]})
    reserve("secure","0.3")
    unreserve("a","0.1")
    assert_equal dec("0.1"),dec(unresolved)
    unreserve("b","0.2")
    assert_equal dec("0.3"),dec(unresolved)
    unreserve("c","0.1")
    assert_equal [dec("0.3"),dec("0.4")],[dec(unresolved),gap]
    consistent
  end

  def test_r15_an_unresolved_total_beyond_the_gap_is_refused
    secured!
    # A history that no command writes: a second case on a spare event, far larger than what the line can miss.
    spare=WorkEvent.where.not(event_id:ShortageEntry.select(:case_id)).minimum(:event_id)
    ShortageEntry.create!(case_id:spare,event_id:spare,outbound_line_id:order_id,action:"RESERVE_SHORT",qty:50)
    reject("CASE_DRIFT"){unreserve("u",1)}
  end

  def test_r17_the_reopen_row_is_constrained
    secured!
    other=WorkEvent.where.not(event_id:ShortageEntry.select(:event_id)).minimum(:event_id)
    insert=->(case_id,event_id,qty) do
      @db.execute("INSERT INTO shortage_entry(case_id,event_id,outbound_line_id,action,qty) VALUES (#{case_id},#{event_id},#{order_id},'REOPEN',#{qty})")
    end
    assert_raises(ActiveRecord::StatementInvalid){insert.call(other,other,1)}
    assert_raises(ActiveRecord::StatementInvalid){insert.call(@case,other,0)}
    insert.call(@case,other,1)
  end
end
