require "minitest/autorun"
require_relative "full_setup"

# P06-B-02 / ADR-DEV-010. Stored count evidence (COUNT_EVIDENCE) and its single consumption.
# `PERM` and `APPROVER` are test doubles of the server's permission service and approval callback: no real
# user/role model exists in the repository, so real authority linkage is NOT verified here.
class CountEvidenceTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  DAY="2026-12-15"
  K={warehouse_id:1,owner_id:1,product_id:1}.freeze
  ALLOW=->(_,s){s==K}
  APPROVER=->(code,scope,input){7 if scope==K && input["approver_id"]==7}
  PERM=->(action,actor,scope){actor==7 && scope[:owner_id]==1}
  Store=CountEvidenceStore

  def setup
    boot_lab
    %w[15_count_evidence 16_auth].each{|f| @db.raw_connection.execute_batch(File.read(File.join(__dir__,"../db/#{f}.sql")))}
    @src=Store.source
    @n=0
  end
  def teardown = refresh_models

  def snapshot
    @db.tables.sort.to_h{|t| [t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end
  def reject(reason)
    before=snapshot
    assert_equal reason,assert_raises(Error){yield}.message
    assert_equal before,snapshot
  end
  def clean
    %w[v_invariant_errors v_ship_errors v_inbound_errors v_restriction_errors].each do |view|
      assert_empty @db.select_rows("SELECT * FROM #{view}"),view
    end
    assert_empty @db.select_rows("PRAGMA foreign_key_check")
    assert_equal 0,@db.select_value("select count(*) from sqlite_master where type='trigger'").to_i
  end
  def order_id = @lab.results[9]["line_ids"].first
  def task_id = @lab.results[12]["line_ids"].first
  def free = BigDecimal(VAvailability.first.raw_available.to_s)
  def ev_row(id) = @db.select_one("select * from count_evidence where evidence_id=#{id}")

  # --- fixtures -------------------------------------------------------------------------------------------
  def missing_setup(fail_qty: 5)
    @lab.run(13)
    @picked=@lab.results[13]["commitment_id"]
    @check=@lab.issue("OUTBOUND_CHECK",{request_key:"qc",warehouse_id:1,owner_id:1,
      lines:[{commitment_id:@picked,pass_qty:50-fail_qty,fail_qty:fail_qty}]})["line_ids"].first
  end
  def shortage_setup
    @lab.run(12)
    @picked=@lab.step(13,task_line_id:task_id,pick_qty:70)["commitment_id"]
    r=Executor.call("PICK_SHORTAGE",{request_key:"S",source_id:"S",effective_date:DAY,outbound_line_id:order_id,
      task_line_id:task_id,short_qty:10},authorize:ALLOW)
    @hold=r["hold_id"]
  end
  def src_ref = "R#{@n+=1}"
  def reg_missing(counted,ref: src_ref) = Store.register(purpose:"MISSING",issuer:"CNT",source_ref:ref,check_id:@check,counted_qty:counted,counted_by:5)
  def reg_count(counted,ref: src_ref) = Store.register(purpose:"SHORTAGE_COUNT",issuer:"CNT",source_ref:ref,hold_id:@hold,counted_qty:counted,counted_by:5)
  def approve(id,by: 7) = Store.approve(id,approver_id:by,permission:PERM)
  def approved_missing(counted=0,ref: src_ref) = approve(reg_missing(counted,ref:ref))
  def approved_count(counted=20,ref: src_ref) = approve(reg_count(counted,ref:ref))

  def missing(q,id,key:"M#{id}",approval:APPROVER,evidence:@src,disposition:"MISSING")
    Executor.call("CHECK_DISPOSE",{request_key:key,source_id:key,effective_date:DAY,outbound_line_id:order_id,
      check_id:@check,evidence_id:id,disposition:disposition,dispose_qty:q},authorize:ALLOW,approval:approval,evidence:evidence)
  end
  def count(id,qty,key:"C#{id}",approval:APPROVER,evidence:@src)
    Executor.call("SHORTAGE_COUNT",{request_key:key,source_id:key,effective_date:DAY,hold_id:@hold,evidence_id:id,counted_qty:qty},
      authorize:ALLOW,approval:approval,evidence:evidence)
  end

  # --- registration, approval, state machine --------------------------------------------------------------
  def test_register_derives_facts_and_is_idempotent_by_source
    missing_setup
    id=reg_missing(0,ref:"A")
    row=ev_row(id)
    assert_equal ["PENDING",5000,0,3,1,1,@check],row.values_at("status","book_milli","counted_milli","slice_id","owner_id","lot_id","check_id")
    assert_equal id,reg_missing(0,ref:"A")                                      # same source, same content
    assert_equal({"MISSING" => 1}, WarehouseReports.new(warehouse_id: 1, owner_id: 1).pending_evidence_by_purpose)
    assert_empty WarehouseReports.new(warehouse_id: 2, owner_id: 1).pending_evidence_by_purpose
    assert_empty WarehouseReports.new(warehouse_id: 1, owner_id: 2).pending_evidence_by_purpose
    reject("EVIDENCE_SOURCE_CONFLICT"){reg_missing(1,ref:"A")}                  # same source, different content
    reject("EVIDENCE_SOURCE_CONFLICT"){Store.register(purpose:"MISSING",issuer:"CNT",source_ref:"A",check_id:@check,counted_qty:0,counted_by:6)}
    reject("EVIDENCE_QTY"){reg_missing(5)}                                      # nothing missing is not a MISSING evidence
    reject("PRECISION"){reg_missing("0.0001")}
    reject("ID"){Store.register(purpose:"MISSING",issuer:"CNT",source_ref:"Z",check_id:@check,counted_qty:0,counted_by:0)}
    clean
  end

  def test_state_machine_conditional_updates
    missing_setup
    id=reg_missing(0)
    reject("MANAGER_REQUIRED"){Store.approve(id,approver_id:8,permission:PERM)}            # no authority
    reject("MANAGER_REQUIRED"){Store.approve(id,approver_id:7,permission:nil)}             # permission service missing
    reject("MANAGER_REQUIRED"){Store.approve(id,approver_id:7,permission:->(*){raise "down"})}
    approve(id)
    assert_equal ["APPROVED",5000,7],ev_row(id).values_at("status","approved_loss_milli","approved_by")
    assert_empty WarehouseReports.new(warehouse_id: 1, owner_id: 1).pending_evidence_by_purpose
    reject("EVIDENCE_STATE"){approve(id)}                                                  # no re-approval
    Store.cancel(id,actor_id:7,permission:PERM)
    assert_equal ["CANCELLED",7],ev_row(id).values_at("status","approved_by")              # approval info preserved
    reject("EVIDENCE_STATE"){Store.cancel(id,actor_id:7,permission:PERM)}
    reject("EVIDENCE_STATE"){approve(id)}
    reject("EVIDENCE_REQUIRED"){approve(999)}
    clean
  end

  # --- EX8-12 style: MISSING on stored evidence ------------------------------------------------------------
  def test_missing_consumed_once_linked_to_dispose_event
    missing_setup
    id=approved_missing
    r=missing(5,id)
    row=ev_row(id)
    assert_equal "CONSUMED",row["status"]
    assert_equal "CHECK_DISPOSE",WorkEvent.find(row["consumed_event_id"]).event_type
    assert_equal r["event_id"],row["consumed_event_id"]
    assert_equal [45,45,0],[StockSlice.find(3).on_hand_qty,StockCommitment.find(@picked).open_qty,VCheckRemaining.find(@check).fail_qty]
    assert_equal [id,7],CheckAction.find_by!(action:"MISSING").values_at(:evidence_id,:manager_id)
    assert_equal 0,WorkEvent.where(event_type:"ADJUST_OUT").count
    before=snapshot
    assert_equal r,missing(5,id)                                                           # same command: first result
    assert_equal before,snapshot
    reject("REQUEST_CONFLICT"){missing(4,id)}                                              # same key, different content
    clean
  end

  def test_missing_request_quantity_variants_each_independent
    {4=>"EVIDENCE_QTY","5.001"=>"FAIL_LIMIT",5=>nil}.each do |q,reason|
      setup; missing_setup
      id=approved_missing
      reason ? reject(reason){missing(q,id)} : missing(q,id)
      assert_equal(reason ? 50 : 45,StockSlice.find(3).on_hand_qty,"request #{q}")
      clean
    end
  end

  def test_missing_second_evidence_reuse_with_remainder
    missing_setup(fail_qty: 10)
    a=approved_missing(5)                       # book 10, counted 5 => loss 5
    missing(5,a)
    reject("EVIDENCE_USED"){missing(5,a,key:"again")}                                      # new key, same evidence, remainder left
    assert_equal [45,5],[StockSlice.find(3).on_hand_qty,VCheckRemaining.find(@check).fail_qty]
    clean
  end

  def test_missing_rejections_change_nothing
    missing_setup
    pending=reg_missing(0)
    cancelled=approved_missing; Store.cancel(cancelled,actor_id:7,permission:PERM)
    ok=approved_missing
    reject("EVIDENCE_STATE"){missing(5,pending)}
    reject("EVIDENCE_STATE"){missing(5,cancelled)}
    reject("EVIDENCE_REQUIRED"){missing(5,12345)}
    reject("EVIDENCE_REQUIRED"){missing(5,ok,evidence:nil)}                                # no source wired
    reject("MANAGER_REQUIRED"){missing(5,ok,approval:nil)}                                 # authority revoked at consumption
    reject("MANAGER_REQUIRED"){missing(5,ok,approval:->(*){8})}
    # tamper copies of the approved row to prove each scope/validity rule is checked at consumption
    copies=[]
    {"owner"=>"owner_id=2","lot"=>"lot_id=NULL","location"=>"location_id=2"}.each do |name,set|
      copy=approved_missing; copies << copy
      @db.execute("PRAGMA foreign_keys=OFF"); @db.execute("UPDATE count_evidence SET #{set} WHERE evidence_id=#{copy}")
      @db.execute("PRAGMA foreign_keys=ON")
      reject("EVIDENCE_SCOPE"){missing(5,copy,key:"T#{name}")}
    end
    assert_equal 0,CheckAction.count
    @db.execute("DELETE FROM count_evidence WHERE evidence_id IN (#{copies.join(',')})")   # tampered copies violate FKs on purpose
    missing(5,ok)
    clean
  end

  def test_missing_moved_after_observation_is_stale
    missing_setup
    id=approved_missing
    Executor.call("SHIP_CONFIRM",{request_key:"sh",source_id:"sh",effective_date:DAY,outbound_line_id:order_id,
      commitment_id:@picked,ship_qty:10},authorize:ALLOW)
    reject("EVIDENCE_STALE"){missing(5,id)}
    assert_equal "APPROVED",ev_row(id)["status"]
    clean
  end

  def test_missing_after_shipment_keeps_shipment_when_evidence_taken_after
    missing_setup
    Executor.call("SHIP_CONFIRM",{request_key:"sh",source_id:"sh",effective_date:DAY,outbound_line_id:order_id,
      commitment_id:@picked,ship_qty:45},authorize:ALLOW)
    id=approved_missing                                                                   # observed after shipment: staging 5, none found
    missing(5,id)
    assert_equal [0,0,45],[StockSlice.find(3).on_hand_qty,StockCommitment.find(@picked).open_qty,ShipmentLine.sum(:ship_qty)]
    clean
  end

  # --- SHORTAGE_COUNT on stored evidence + cross-use --------------------------------------------------------
  def test_shortage_count_consumes_against_parent_event_for_all_outcomes
    [[20,"normal, nothing lost"],[10,"loss equals hold"],[15,"partial loss"]].each do |counted,label|
      setup; shortage_setup
      id=approved_count(counted)
      r=count(id,counted)
      row=ev_row(id)
      assert_equal "SHORTAGE_COUNT",WorkEvent.find(row["consumed_event_id"]).event_type,label
      assert_equal counted,StockSlice.find(2).on_hand_qty,label
      assert_equal counted==20 ? 0 : 1,WorkEvent.where(event_type:"ADJUST_OUT").count,label
      assert_equal r,count(id,counted),label                                              # resend
      reject("NOT_OPEN_SHORTAGE"){count(id,counted,key:"again")}                          # hold already closed by the first count
      clean
    end
  end

  def test_shortage_count_above_the_book_or_other_than_approved_keeps_the_evidence
    shortage_setup
    id=approved_count(15)
    reject("EVIDENCE_QTY"){count(id,9,key:"low")}                                          # ADR-DEV-028: in range now, but not the approved count
    reject("COUNT_VARIANCE"){count(id,21,key:"high")}                                      # surplus
    assert_equal "APPROVED",ev_row(id)["status"]
    reject("EVIDENCE_QTY"){reg_count(21)}                                                  # cannot even be registered
    reject("EVIDENCE_QTY"){count(id,16,key:"mismatch")}                                    # request differs from approved count
    count(id,15)
    clean
  end

  def test_cross_use_with_dispositions_and_legacy_numbers
    missing_setup(fail_qty:10)
    m=approved_missing(5)
    # a MISSING evidence is not a disposition basis for another action
    %w[PASS DAMAGE WRONG_PICK].each{|a| reject("EVIDENCE_PURPOSE"){missing(5,m,key:"x#{a}",disposition:a)}}
    # legacy number: used earlier by a plain disposition
    missing(1,19,key:"legacy",disposition:"DAMAGE",approval:->(*){7},evidence:nil)
    assert Store.legacy_use?(19)
    @db.execute("PRAGMA foreign_keys=OFF")
    @db.execute("INSERT INTO count_evidence SELECT 19,issuer,'LEG',evidence_type,purpose_code,warehouse_id,owner_id,product_id,lot_id,location_id,slice_id,hold_id,outbound_line_id,commitment_id,check_id,ledger_mark,book_milli,counted_milli,approved_loss_milli,counted_by,counted_at,status,approved_by,NULL,approved_at,consumed_event_id,consumed_at FROM count_evidence WHERE evidence_id=#{m}")
    @db.execute("PRAGMA foreign_keys=ON")
    reject("EVIDENCE_PURPOSE"){missing(4,19,key:"legacy2",disposition:"DAMAGE")}            # registered number, wrong use
    reject("EVIDENCE_USED"){missing(5,19,key:"legacy3")}                                   # past use of the same number blocks it
    clean
  end

  def test_shortage_evidence_cannot_dispose_and_missing_evidence_cannot_count
    shortage_setup
    @check=@lab.issue("OUTBOUND_CHECK",{request_key:"qc",warehouse_id:1,owner_id:1,
      lines:[{commitment_id:@picked,pass_qty:65,fail_qty:5}]})["line_ids"].first
    s=approved_count(20)
    m=approved_missing
    reject("EVIDENCE_PURPOSE"){missing(5,s,key:"a")}                                      # count evidence cannot dispose
    reject("EVIDENCE_PURPOSE"){count(m,20,key:"b")}                                       # missing evidence cannot count
    count(s,20)
    missing(5,m)
    clean
  end

  def test_registered_number_without_evidence_source_is_refused
    shortage_setup
    id=approved_count(20)
    reject("EVIDENCE_REQUIRED"){count(id,20,evidence:nil)}                                 # legacy path cannot use a stored number
    count(id,20)
    clean
  end

  # Reviewer M2: a PASS disposition changes the failed remainder without any ledger event.
  def test_missing_book_quantity_rechecked_after_pass_disposition
    missing_setup
    id=approved_missing(2)                                   # book 5, counted 2 => loss 3
    Executor.call("CHECK_DISPOSE",{request_key:"pass",source_id:"pass",effective_date:DAY,outbound_line_id:order_id,
      check_id:@check,evidence_id:777,disposition:"PASS",dispose_qty:2},authorize:ALLOW,approval:->(*){7})
    reject("EVIDENCE_QTY"){missing(3,id)}                    # remainder is 3 now, evidence says book 5
    assert_equal "APPROVED",ev_row(id)["status"]
    clean
  end

  # Reviewer M1(b): consume! called with a stale view must change nothing and name the reason.
  def test_consume_with_stale_view_changes_nothing
    missing_setup(fail_qty:10)
    id=approved_missing(5)
    r=missing(5,id)
    args={purpose:"MISSING",event_id:r["event_id"],command_id:WorkEvent.find(r["event_id"]).command_id,event_type:"CHECK_DISPOSE",
      slice_id:3,approver_id:7,hold_id:nil,check_id:@check,loss_milli:5000,counted_milli:0}
    before=snapshot
    assert_equal "EVIDENCE_USED",assert_raises(Error){Store.consume!(id,**args)}.message
    assert_equal before,snapshot
    pending=reg_missing(0); approve(pending); Store.cancel(pending,actor_id:7,permission:PERM)
    assert_equal "EVIDENCE_STATE",assert_raises(Error){Store.consume!(pending,**args)}.message
    assert_equal "CANCELLED",ev_row(pending)["status"]
    clean
  end

  # --- failure injection ---------------------------------------------------------------------------------
  def test_forced_failure_after_consumption_and_after_ledger_rolls_back
    missing_setup
    id=approved_missing
    ["UPDATE count_evidence SET status='CONSUMED'",'INSERT INTO "stock_ledger"'].each do |marker|
      hook=->(*args){raise Error,"FAULT" if args.last[:sql].include?(marker)}
      reject("FAULT"){ActiveSupport::Notifications.subscribed(hook,"sql.active_record"){missing(5,id)}}
      assert_equal "APPROVED",ev_row(id)["status"]
      assert_equal 0,CheckAction.count
    end
    missing(5,id)
    assert_equal ["CONSUMED",45],[ev_row(id)["status"],StockSlice.find(3).on_hand_qty]
    clean
  end

  def test_forced_failure_shortage_count
    shortage_setup
    id=approved_count(15)
    ["UPDATE count_evidence SET status='CONSUMED'",'INSERT INTO "stock_ledger"'].each do |marker|
      hook=->(*args){raise Error,"FAULT" if args.last[:sql].include?(marker)}
      reject("FAULT"){ActiveSupport::Notifications.subscribed(hook,"sql.active_record"){count(id,15)}}
    end
    count(id,15)
    assert_equal [15,"CONSUMED"],[StockSlice.find(2).on_hand_qty,ev_row(id)["status"]]
    clean
  end

  # --- ADR-DEV-011: registered and approved stored evidence is mandatory (SHORTAGE_COUNT and MISSING) --------
  ANY_APPROVER=->(*){7}   # an approval callback that would have approved the old, evidence-less path
  UNREGISTERED=424242

  def stored_double(id,**over) = ->(*){Store.lookup(id)&.merge(over)}

  def test_sc01a_shortage_count_needs_a_wired_registered_number
    shortage_setup
    ok=approved_count(20)
    reject("EVIDENCE_REQUIRED"){count(UNREGISTERED,20,evidence:nil,approval:ANY_APPROVER)}     # not wired, not registered
    reject("EVIDENCE_REQUIRED"){count(ok,20,evidence:nil,approval:ANY_APPROVER)}               # registered, not wired
    reject("EVIDENCE_REQUIRED"){count(UNREGISTERED,20,approval:ANY_APPROVER)}                  # wired, not registered
    reject("EVIDENCE_REQUIRED"){count(ok,20,evidence:->(*){nil},approval:ANY_APPROVER)}
    reject("EVIDENCE_REQUIRED"){count(ok,20,evidence:->(*){{}},approval:ANY_APPROVER)}
    reject("EVIDENCE_REQUIRED"){count(ok,20,evidence:->(*){raise "lookup down"},approval:ANY_APPROVER)}
    assert_equal [20,"APPROVED"],[StockSlice.find(2).on_hand_qty,ev_row(ok)["status"]]
    count(ok,20)
    clean
  end

  def test_sc01b_shortage_count_forged_or_unusable_evidence
    shortage_setup
    ok=approved_count(20)
    pending=reg_count(20)
    cancelled=approved_count(20); Store.cancel(cancelled,actor_id:7,permission:PERM)
    stored=Store.lookup(ok)
    reject("EVIDENCE_REQUIRED"){count(ok,20,evidence:stored_double(ok,persistent:false))}                # copy of a real row, not persistent
    reject("EVIDENCE_REQUIRED"){count(UNREGISTERED,20,evidence:->(*){stored.merge(evidence_id:UNREGISTERED)})}  # persistent flag, no row
    reject("EVIDENCE_PURPOSE"){count(ok,20,evidence:stored_double(ok,purpose:"MISSING"))}                # forged purpose
    reject("EVIDENCE_REQUIRED"){count(ok,20,evidence:stored_double(ok,approver_id:8))}                   # forged approver
    reject("EVIDENCE_REQUIRED"){count(pending,20,evidence:stored_double(pending,status:"APPROVED",approver_id:7,
      approved_loss_milli:10000,qty:"10"))}                                                              # forged state
    reject("EVIDENCE_STATE"){count(pending,20)}
    reject("EVIDENCE_STATE"){count(cancelled,20)}
    reject("MANAGER_REQUIRED"){count(ok,20,approval:->(*){8})}
    reject("MANAGER_REQUIRED"){count(ok,20,approval:nil)}
    assert_equal ["APPROVED",20],[ev_row(ok)["status"],StockSlice.find(2).on_hand_qty]
    count(ok,20)
    clean
  end

  def test_sc01c_shortage_count_scope_and_position_checks
    shortage_setup
    copies={}
    {"owner"=>"owner_id=2","lot"=>"lot_id=NULL","location"=>"location_id=1"}.each do |name,set|
      copies[name]=approved_count(20)
      @db.execute("PRAGMA foreign_keys=OFF"); @db.execute("UPDATE count_evidence SET #{set} WHERE evidence_id=#{copies[name]}")
      @db.execute("PRAGMA foreign_keys=ON")
      reject("EVIDENCE_SCOPE"){count(copies[name],20,key:"T#{name}")}
    end
    stale=approved_count(20)
    @db.execute("UPDATE count_evidence SET ledger_mark=(SELECT min(event_id) FROM work_event) WHERE evidence_id=#{stale}")
    reject("EVIDENCE_STALE"){count(stale,20,key:"Tstale")}
    @db.execute("DELETE FROM count_evidence WHERE evidence_id IN (#{(copies.values+[stale]).join(',')})")
    count(approved_count(20),20)
    clean
  end

  def test_sc02_valid_evidence_does_not_override_range_rejection
    shortage_setup
    zero=approved_count(0)
    ten=approved_count(10)
    reject("EVIDENCE_QTY"){count(ten,9,key:"nine")}           # in range (ADR-DEV-028), but not the approved count
    reject("COUNT_VARIANCE"){count(ten,21,key:"high")}
    assert_equal ["APPROVED","APPROVED"],[ev_row(zero)["status"],ev_row(ten)["status"]]
    count(ten,10)
    assert_equal [10,"CONSUMED"],[StockSlice.find(2).on_hand_qty,ev_row(ten)["status"]]
    clean
  end

  # ADR-DEV-028: more is missing than was reported. Book 20, reported 10; the approved count is what stays.
  def test_a_count_below_the_reported_shortage_is_posted_after_approval
    [[9,11],["9.999","10.001"],[0,20]].each do |counted,loss|
      setup; shortage_setup
      id=reg_count(counted)
      reject("EVIDENCE_STATE"){count(id,counted,key:"early")}                             # not before the approval
      approve(id)
      r=count(id,counted)
      assert_equal BigDecimal(loss.to_s),BigDecimal(r["loss_qty"])
      assert_equal BigDecimal(counted.to_s),StockSlice.find(2).on_hand_qty
      assert_equal BigDecimal(counted.to_s),free.round(3)
      assert_equal [1,-BigDecimal(loss.to_s)],[WorkEvent.where(event_type:"ADJUST_OUT").count,StockLedger.last.on_hand_delta.round(3)]
      assert_equal "CONSUMED",ev_row(id)["status"]
      before=snapshot
      assert_equal r,count(id,counted)
      assert_equal before,snapshot
      clean
    end
  end

  # What other work holds in the slice stays covered: 4 on a plain hold, so 4 is the lowest count until the hold is released.
  def test_a_count_below_the_other_holds_of_the_slice_is_refused
    @lab.run(12)
    @lab.step(13,task_line_id:task_id,pick_qty:70)
    other=@lab.issue("STOCK_HOLD",{request_key:"H4",source_id:"H4",effective_date:DAY,slice_id:2,hold_qty:4,hold_reason:"REVIEW"})["hold_id"]
    @hold=Executor.call("PICK_SHORTAGE",{request_key:"S",source_id:"S",effective_date:DAY,outbound_line_id:order_id,
      task_line_id:task_id,short_qty:10},authorize:ALLOW)["hold_id"]
    low=approved_count("3.999")
    reject("COUNT_VARIANCE"){count(low,"3.999")}
    assert_equal "APPROVED",ev_row(low)["status"]
    @lab.issue("RELEASE_HOLD",{request_key:"R4",source_id:"R4",effective_date:DAY,hold_id:other})
    count(low,"3.999")
    assert_equal BigDecimal("3.999"),StockSlice.find(2).on_hand_qty
    clean
  end

  def test_a_count_equal_to_the_other_holds_of_the_slice_is_accepted
    @lab.run(12)
    @lab.step(13,task_line_id:task_id,pick_qty:70)
    @lab.issue("STOCK_HOLD",{request_key:"H4",source_id:"H4",effective_date:DAY,slice_id:2,hold_qty:"4.001",hold_reason:"REVIEW"})
    @hold=Executor.call("PICK_SHORTAGE",{request_key:"S",source_id:"S",effective_date:DAY,outbound_line_id:order_id,
      task_line_id:task_id,short_qty:10},authorize:ALLOW)["hold_id"]
    count(approved_count("4.001"),"4.001")
    assert_equal [BigDecimal("4.001"),0],[StockSlice.find(2).on_hand_qty,free.round(3)]
    clean
  end

  def test_sc03_resend_replays_without_evidence_and_keeps_permission_check
    shortage_setup
    id=approved_count(15)
    first=count(id,15)
    before=snapshot
    assert_equal first,count(id,15,evidence:nil,approval:nil)       # replay needs no callbacks and consumes nothing
    assert_equal before,snapshot
    reject("REQUEST_CONFLICT"){count(id,16)}
    denied=->(*){false}
    reject("DENIED"){Executor.call("SHORTAGE_COUNT",{request_key:"C#{id}",source_id:"C#{id}",effective_date:DAY,hold_id:@hold,
      evidence_id:id,counted_qty:15},authorize:denied,approval:APPROVER,evidence:@src)}
    @db.execute("UPDATE command_receipt SET result_data=NULL WHERE request_key='C#{id}'")
    reject("INCOMPLETE"){count(id,15)}
    clean
  end

  def test_me01_missing_rejects_unwired_unregistered_and_forged_evidence
    missing_setup
    ok=approved_missing
    stored=Store.lookup(ok)
    reject("EVIDENCE_REQUIRED"){missing(5,UNREGISTERED,evidence:nil,approval:ANY_APPROVER)}
    reject("EVIDENCE_REQUIRED"){missing(5,ok,evidence:nil,approval:ANY_APPROVER)}
    reject("EVIDENCE_REQUIRED"){missing(5,UNREGISTERED,approval:ANY_APPROVER)}
    reject("EVIDENCE_REQUIRED"){missing(5,ok,evidence:->(*){raise "lookup down"})}
    reject("EVIDENCE_REQUIRED"){missing(5,ok,evidence:stored_double(ok,persistent:false))}
    reject("EVIDENCE_REQUIRED"){missing(5,UNREGISTERED,evidence:->(*){stored.merge(evidence_id:UNREGISTERED)})}
    reject("EVIDENCE_PURPOSE"){missing(5,ok,evidence:stored_double(ok,purpose:"SHORTAGE_COUNT"))}
    reject("EVIDENCE_REQUIRED"){missing(5,ok,evidence:stored_double(ok,qty:"4",approved_loss_milli:4000))}
    assert_equal [50,0],[StockSlice.find(3).on_hand_qty,CheckAction.where(action:"MISSING").count]
    missing(5,ok)
    clean
  end

  def test_me02_missing_second_evidence_after_remainder_changed
    missing_setup(fail_qty: 10)
    a=approved_missing(5)
    missing(5,a)
    reject("EVIDENCE_USED"){missing(5,a,key:"again")}
    b=approved_missing(0)                                     # re-observed: remaining 5, none found
    missing(5,b,key:"second")
    assert_equal [40,0],[StockSlice.find(3).on_hand_qty,VCheckRemaining.find(@check).fail_qty]
    assert_equal [["CONSUMED"],["CONSUMED"]],[[ev_row(a)["status"]],[ev_row(b)["status"]]]
    clean
  end
end
