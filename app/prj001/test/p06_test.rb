require "minitest/autorun"
require "tmpdir"
require "timeout"
require_relative "full_setup"
require_relative "../../labs/p03_04/daily"

# PRJ-001-P06. Each test uses a disposable database. All business writes go through Executor.
class P06Test < Minitest::Test
  include FullSetup
  include BusinessEngine
  include DailyReconcile
  DAY="2026-12-15"
  NEXT_DAY="2026-12-16"
  ACCESS=->(_,s){s[:warehouse_id]==1 && s[:owner_id]==1 && s.fetch(:product_id,1)==1}
  # PASS/DAMAGE dispositions still use the plain approval number 19; count evidence carries its stored approver (7).
  APPROVE=->(_,s,f){ 7 if ACCESS.call(nil,s) && (f["evidence_id"]==19 || f["approver_id"]==7) }

  def setup
    @day=DAY
    @dir=Dir.mktmpdir("p06")
    ActiveRecord::Base.establish_connection(adapter:"sqlite3",database:File.join(@dir,"test.db"),pool:4,timeout:0)
    @db=ActiveRecord::Base.connection
    @db.execute("PRAGMA journal_mode=WAL")
    %w[01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007 15_count_evidence 16_auth].each{|f| sql(f)}
    refresh_models
    @lab=FullLab.new
  end

  def teardown
    refresh_models
    raw=@db.raw_connection
    ActiveRecord::Base.connection_pool.disconnect!
    raw.close unless raw.closed? # Windows: disconnect! can leave the handle open after BusyException
    FileUtils.remove_entry(@dir)
  end

  def snapshot
    @db.tables.sort.to_h{|t| [t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end

  def refused(reason,&block)
    before=snapshot
    assert_equal reason,assert_raises(BusinessEngine::Error,&block).message
    assert_equal before,snapshot
  end

  def verify_stock(hand,open_qty,free,shipped)
    assert_equal [hand,open_qty,free,shipped],[StockSlice.sum(:on_hand_qty),StockCommitment.sum(:open_qty),
      VAvailability.find_by!(warehouse_id:1,owner_id:1,product_id:1).raw_available,ShipmentLine.sum(:ship_qty)]
    assert_equal [hand,open_qty,shipped],[StockLedger.sum(:on_hand_delta),
      StockLedger.sum(:commitment_delta),ShipCheckUse.sum(:use_qty)]
    assert_equal shipped,OutboundLine.sum(:issued_qty)
    %w[v_invariant_errors v_ship_errors v_inbound_errors v_restriction_errors].each do |view|
      assert_empty @db.select_rows("SELECT * FROM #{view}"),view
    end
    assert_empty @db.select_rows("PRAGMA foreign_key_check")
    assert_empty @db.select_rows(<<~SQL)
      SELECT l.event_id FROM stock_ledger l JOIN stock_commitment c USING(commitment_id)
      WHERE c.slice_id IS NOT l.slice_id
    SQL
    assert_empty @db.select_rows(<<~SQL)
      SELECT c.commitment_id FROM stock_commitment c JOIN v_check_remaining v USING(commitment_id)
      WHERE v.status='ACTIVE' GROUP BY c.commitment_id
      HAVING round(sum(v.remaining_qty+v.fail_qty)-c.open_qty,3)>0
    SQL
  end

  def doc(code,key,**fields)
    Executor.call(code,{request_key:key,warehouse_id:1,owner_id:1}.merge(fields),authorize:ACCESS,business_day:@day)
  end

  def run_cmd(code,key,**fields)
    Executor.call(code,{request_key:key,source_id:key,effective_date:@day}.merge(fields),
      authorize:ACCESS,business_day:@day,approval:APPROVE,evidence:BusinessEngine::CountEvidenceStore.source)
  end

  def order(key)
    doc("OUTBOUND_REGISTER",key,ship_to_party_id:2,ext_order_no:key,split_no:1,
      lines:[{product_id:1,request_qty:80}])["line_ids"].first
  end

  def receive(key,qty)
    arrival=doc("ARRIVAL_REGISTER","A#{key}",doc_no:"A#{key}",dock_location_id:1,
      lines:[{inbound_line_id:nil,actual_product_id:1,lot_id:1,arrived_base_qty:qty}])["line_ids"].first
    inspection=doc("INSPECTION_REGISTER","I#{key}",lines:[{arrival_line_id:arrival,portion_no:1,
      pass_qty:qty,fail_qty:0}])["line_ids"].first
    r=run_cmd("RECEIPT_CONFIRM","R#{key}",arrival_line_id:arrival,inspection_id:inspection,confirmed_qty:qty)
    t=doc("PUTAWAY_TASK_CREATE","T#{key}",assigned_user_id:1,task_no:"T#{key}",
      lines:[{receipt_line_id:r["receipt_line_id"],from_slice_id:1,to_location_id:2,request_qty:qty}])
    run_cmd("PUTAWAY_EXECUTE","M#{key}",task_line_id:t["line_ids"].first,move_qty:qty)
  end

  def check(key,id,pass,fail_qty=0)
    doc("OUTBOUND_CHECK",key,lines:[{commitment_id:id,pass_qty:pass,fail_qty:fail_qty}])["line_ids"].first
  end

  def test_01_replay_whole_chain_after_close
    @lab.run
    assert_equal [21,28,78,11,14],[@lab.trace.size,@lab.tables.size,@lab.tables.values.sum,WorkEvent.count,StockLedger.count]
    verify_stock(10,0,10,80)
    BePeriod.update_all(status:"CLOSED")
    before=snapshot
    (1..20).each{|n| assert_equal @lab.results[n],@lab.execute_step(n),"step #{n}"}
    assert_equal before,snapshot
  end

  def test_02_shortage_count_repick_reinspection_return_and_cancel
    @lab.run(12)
    line=@lab.results[9]["line_ids"].first
    task=@lab.results[12]["line_ids"].first
    picked=@lab.step(13,task_line_id:task,pick_qty:70)["commitment_id"]
    shortage=run_cmd("PICK_SHORTAGE","short",outbound_line_id:line,task_line_id:task,short_qty:10)
    verify_stock(90,70,0,0)
    run_cmd("SHORTAGE_ASSIGN","owner",outbound_line_id:line,case_id:shortage["case_id"],assignee_id:7)
    count_id=BusinessEngine::CountEvidenceStore.register(purpose:"SHORTAGE_COUNT",issuer:"CNT",source_ref:"P06-02",
      hold_id:shortage["hold_id"],counted_qty:10,counted_by:5)
    BusinessEngine::CountEvidenceStore.approve(count_id,approver_id:7,permission:PERM)
    run_cmd("SHORTAGE_COUNT","count",hold_id:shortage["hold_id"],counted_qty:10,evidence_id:count_id)
    assert_equal "CONSUMED",evidence_status(count_id)["status"]
    verify_stock(80,70,10,0)
    run_cmd("STOCK_RESERVE","reserve",outbound_line_id:line,reserve_qty:10)
    alloc=run_cmd("STOCK_ALLOCATE","allocate",outbound_line_id:line,slice_id:2,allocate_qty:10)
    row=VShortageStatus.find(shortage["case_id"])
    assert_equal [0,0,7],row.values_at(:unresolved_qty,:investigation_open,:assignee_id)
    new_task=@lab.task("PICK",alloc["commitment_id"],[10],"again",2,3)["line_ids"].first
    assert_equal picked,run_cmd("PICK_EXECUTE","repick",task_line_id:new_task,pick_qty:10)["commitment_id"]
    verify_stock(80,80,0,0)
    qc=check("inspect",picked,75,5)
    run_cmd("SHIP_CONFIRM","ship1",outbound_line_id:line,commitment_id:picked,ship_qty:60)
    refused("FAIL_QUARANTINE"){run_cmd("PICK_RETURN","invalid",outbound_line_id:line,commitment_id:picked,slice_id:2,return_qty:16)}
    run_cmd("CHECK_DISPOSE","pass",outbound_line_id:line,check_id:qc,evidence_id:19,disposition:"PASS",dispose_qty:5)
    run_cmd("PICK_RETURN","back",outbound_line_id:line,commitment_id:picked,slice_id:2,return_qty:5)
    run_cmd("OUTBOUND_CANCEL","reduce",outbound_line_id:line,cancel_qty:5)
    verify_stock(20,15,5,60)
    last=-> {run_cmd("SHIP_CONFIRM","ship2",outbound_line_id:line,commitment_id:picked,ship_qty:15)}
    first=last.call
    before=snapshot
    assert_equal first,last.call
    assert_equal before,snapshot
    assert_equal [75,5],OutboundLine.find(line).values_at(:issued_qty,:cancelled_qty)
    assert_equal [0,0],VCheckRemaining.find(qc).values_at(:remaining_qty,:fail_qty)
    verify_stock(5,0,5,75)
  end

  def test_03_two_lines_and_second_leg_failure
    @lab.run(11)
    id=@lab.results[11]["commitment_id"]
    refused("ASSIGNED_LIMIT"){@lab.task("PICK",id,[50,31],"two",2,3)}
    a,b=@lab.task("PICK",id,[50,30],"two",2,3)["line_ids"]
    first=run_cmd("PICK_EXECUTE","first",task_line_id:a,pick_qty:50)
    writes=0
    hook=lambda do |*args|
      next unless args.last[:sql].include?('INSERT INTO "stock_ledger"')
      writes+=1
      raise BusinessEngine::Error,"AFTER_SECOND_LEG" if writes==2
    end
    second=-> {run_cmd("PICK_EXECUTE","second",task_line_id:b,pick_qty:30)}
    refused("AFTER_SECOND_LEG"){ActiveSupport::Notifications.subscribed(hook,"sql.active_record",&second)}
    assert_equal 2,writes
    assert_equal 50,StockSlice.find(3).on_hand_qty
    assert_equal first["commitment_id"],second.call["commitment_id"]
    assert_equal 80,StockSlice.find(3).on_hand_qty
    verify_stock(90,80,10,0)
  end

  def test_04_cross_order_and_unpicked
    @lab.run(13)
    id=@lab.results[9]["line_ids"].first
    picked=@lab.results[13]["commitment_id"]
    check("ok",picked,50)
    other=order("second")
    refused("SHIP_BASIS"){run_cmd("SHIP_CONFIRM","cross",outbound_line_id:other,commitment_id:picked,ship_qty:5)}
    refused("NOT_PICKED"){run_cmd("SHIP_CONFIRM","early",outbound_line_id:id,commitment_id:@lab.results[11]["commitment_id"],ship_qty:1)}
    verify_stock(90,80,10,0)
  end

  def test_05_daily_discrepancy_registration_only
    install_lab_tables
    @lab.run(8)
    receive("extra",10)
    verify_stock(100,0,100,0)
    BePeriod.update_all(status:"CLOSED")
    close_day(DAY,Time.current.utc.iso8601,initial:true)
    @day=NEXT_DAY
    BePeriod.create!(business_day:@day,status:"OPEN")
    receive("tomorrow",50)
    id=order("order")
    run_cmd("STOCK_RESERVE","r",outbound_line_id:id,reserve_qty:30)
    alloc=run_cmd("STOCK_ALLOCATE","a",outbound_line_id:id,slice_id:2,allocate_qty:30)
    task=doc("PICK_TASK_CREATE","t",assigned_user_id:1,task_no:"t",
      lines:[{commitment_id:alloc["commitment_id"],from_slice_id:2,to_location_id:3,request_qty:30}])
    picked=run_cmd("PICK_EXECUTE","p",task_line_id:task["line_ids"].first,pick_qty:30)["commitment_id"]
    check("i",picked,30)
    run_cmd("SHIP_CONFIRM","s",outbound_line_id:id,commitment_id:picked,ship_qty:30)
    verify_stock(120,0,120,30)
    assert_equal "OK",reconcile(@day,DAY)[:status]
    # Simulate a damaged balance in the disposable DB, never a correction action.
    @db.execute("UPDATE stock_slice SET on_hand_qty=115 WHERE slice_id=2")
    before=stock_digest
    2.times do
      result=audit_and_register(@day,DAY,"2026-12-16 23:59:59",request_key:"audit")
      assert_equal "MISMATCH",result[:status]
    end
    assert_equal [[100,20,120,115,5,"OPEN"]],@db.select_rows(
      "SELECT opening,day_delta,expected,actual,expected-actual,status FROM lab_discrepancy")
    assert_equal before,stock_digest
  end

  # Pause A after its first ledger INSERT. B must not see A's uncommitted changes.
  # SQLite WAL has one writer. Retry B explicitly only after A has committed.
  def collide(first,second)
    ready,release=Queue.new,Queue.new
    before=snapshot
    worker=Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do |db|
        owner=Thread.current
        seen=false
        hook=lambda do |*args|
          next unless Thread.current==owner && !seen && args.last[:sql].include?('INSERT INTO "stock_ledger"')
          seen=true
          ready << db.raw_connection.object_id
          Timeout.timeout(15){release.pop}
        end
        ActiveSupport::Notifications.subscribed(hook,"sql.active_record",&first)
      end
    rescue StandardError => e
      ready << e
      raise
    end
    begin
      marker=Timeout.timeout(15){ready.pop}
      raise marker if marker.is_a?(Exception)
      refute_equal @db.raw_connection.object_id,marker
      assert_equal before,snapshot
      err=assert_raises(ActiveRecord::StatementInvalid,&second)
      assert_kind_of SQLite3::BusyException,err.cause
      refute @db.transaction_open?
      assert_equal before,snapshot
    ensure
      release << true
      Timeout.timeout(18){worker.join}
    end
    worker.value
  end

  def test_06_two_reservations_of_80_against_100
    @lab.run(9)
    receive("extra",10)
    a=@lab.results[9]["line_ids"].first
    b=order("other")
    verify_stock(100,0,100,0)
    first=-> {run_cmd("STOCK_RESERVE","A",outbound_line_id:a,reserve_qty:80)}
    second=-> {run_cmd("STOCK_RESERVE","B",outbound_line_id:b,reserve_qty:80)}
    result=collide(first,second)
    refused("AVAILABLE",&second)
    assert_equal result,first.call
    assert_equal [[a,80]],StockCommitment.pluck(:outbound_line_id,:open_qty)
    verify_stock(100,80,20,0)
  end

  def test_07_two_picks_create_one_new_stage_and_one_claim
    @lab.run(11)
    Location.create!(location_id:4,warehouse_id:1,location_type:"STAGING",allocatable:"N")
    a,b=@lab.task("PICK",@lab.results[11]["commitment_id"],[50,30],"parallel",2,4)["line_ids"]
    refute StockSlice.exists?(location_id:4)
    first=-> {run_cmd("PICK_EXECUTE","A",task_line_id:a,pick_qty:50)}
    second=-> {run_cmd("PICK_EXECUTE","B",task_line_id:b,pick_qty:30)}
    result=collide(first,second)
    assert_equal result["commitment_id"],second.call["commitment_id"]
    assert_equal [[80,80]],StockSlice.where(location_id:4).pluck(:on_hand_qty,:allocated_qty)
    assert_equal [[result["commitment_id"],80]],StockCommitment.where(commitment_stage:"PICKED").pluck(:commitment_id,:open_qty)
    verify_stock(90,80,10,0)
  end

  def test_08_foreign_owner_and_product_cannot_receive_allocation
    @lab.run(10)
    Product.create!(product_id:2,product_code:"ALT",base_uom:"EA",name:"ALT")
    [[2,1],[1,2]].each_with_index do |(owner,product),i|
      scope={warehouse_id:1,owner_id:owner,product_id:product}
      StockAvailCtrl.create!(**scope)
      StockSlice.create!(**scope,slice_id:91+i,location_id:2,stock_status:"AVAILABLE")
      before=snapshot
      assert_raises(ActiveRecord::RecordNotFound) do
        run_cmd("STOCK_ALLOCATE","foreign#{i}",outbound_line_id:@lab.results[9]["line_ids"].first,
          slice_id:91+i,allocate_qty:1)
      end
      assert_equal before,snapshot
    end
    # EX-007 expects exactly three slices. Check the expanded fixture by key instead.
    @lab.execute_step(11)
    assert_equal [[2,80]],StockCommitment.where("open_qty>0").pluck(:slice_id,:open_qty)
    assert_equal [[91,0],[92,0]],StockSlice.where(slice_id:[91,92]).order(:slice_id).pluck(:slice_id,:allocated_qty)
    verify_stock(90,80,10,0)
  end

  # ---- P06-B: the same count evidence requested from two connections is consumed once ----
  # ADR-DEV-011: the evidence is stored and approved in COUNT_EVIDENCE and read through CountEvidenceStore.source.
  def missing_setup
    @lab.run(13)
    line=@lab.results[9]["line_ids"].first
    picked=@lab.results[13]["commitment_id"]
    chk=check("qc",picked,40,10)
    store=BusinessEngine::CountEvidenceStore
    id=store.register(purpose:"MISSING",issuer:"CNT",source_ref:"M09",check_id:chk,counted_qty:5,counted_by:5)   # book 10, found 5
    store.approve(id,approver_id:7,permission:PERM)
    cmd=->(key) do
      Executor.call("CHECK_DISPOSE",{request_key:key,source_id:key,effective_date:@day,outbound_line_id:line,
        check_id:chk,evidence_id:id,disposition:"MISSING",dispose_qty:5},authorize:ACCESS,business_day:@day,
        approval:->(_,s,f){7 if f["approver_id"]==7},evidence:store.source)
    end
    [cmd,chk,id]
  end

  def test_09_same_evidence_two_requests_consumed_once
    cmd,chk,id=missing_setup
    first=-> {cmd.call("A")}
    second=-> {cmd.call("B")}
    result=collide(first,second)
    refused("EVIDENCE_USED",&second)                                # after A commits: B is refused, not applied twice
    assert_equal result,first.call                                  # resend of A returns the first answer
    assert_equal [[id,5]],CheckAction.where(action:"MISSING").pluck(:evidence_id,:qty)
    assert_equal [45,5],[StockSlice.find(3).on_hand_qty,VCheckRemaining.find(chk).fail_qty]
    %w[v_invariant_errors v_ship_errors v_inbound_errors v_restriction_errors].each do |view|
      assert_empty @db.select_rows("SELECT * FROM #{view}"),view
    end
  end

  def test_10_same_request_retried_during_collision_returns_first_result
    cmd,chk,id=missing_setup
    same=-> {cmd.call("A")}
    result=collide(same,same)                                       # the second attempt hits SQLite BUSY
    assert_equal result,same.call                                   # explicit retry after commit: replay
    assert_equal 1,CheckAction.where(action:"MISSING",evidence_id:id).count
    assert_equal 45,StockSlice.find(3).on_hand_qty
  end
  # ---- P06-B-02: stored evidence (COUNT_EVIDENCE) under two real connections. SQLite write contention only. ----
  PERM=->(_a,actor,_s){actor==7}
  def stored_setup
    @lab.run(13)
    line=@lab.results[9]["line_ids"].first
    picked=@lab.results[13]["commitment_id"]
    chk=check("qc2",picked,40,10)
    id=BusinessEngine::CountEvidenceStore.register(purpose:"MISSING",issuer:"CNT",source_ref:"C1",check_id:chk,counted_qty:5,counted_by:5)
    BusinessEngine::CountEvidenceStore.approve(id,approver_id:7,permission:PERM)
    cmd=->(key) do
      Executor.call("CHECK_DISPOSE",{request_key:key,source_id:key,effective_date:@day,outbound_line_id:line,
        check_id:chk,evidence_id:id,disposition:"MISSING",dispose_qty:5},authorize:ACCESS,business_day:@day,
        approval:->(_,s,f){7 if f["approver_id"]==7},evidence:BusinessEngine::CountEvidenceStore.source)
    end
    [cmd,id]
  end
  def evidence_status(id) = @db.select_one("select status,consumed_event_id from count_evidence where evidence_id=#{id}")

  def test_11_stored_evidence_two_commands_consume_once
    cmd,id=stored_setup
    first=-> {cmd.call("A")}
    second=-> {cmd.call("B")}
    result=collide(first,second)
    refused("EVIDENCE_USED",&second)
    assert_equal result,first.call
    assert_equal ["CONSUMED",result["event_id"]],evidence_status(id).values_at("status","consumed_event_id")
    assert_equal 1,CheckAction.where(evidence_id:id).count
    assert_equal 45,StockSlice.find(3).on_hand_qty
  end

  def test_12_cancel_racing_consumption_cannot_overwrite
    cmd,id=stored_setup
    first=-> {cmd.call("A")}
    cancel=-> {BusinessEngine::CountEvidenceStore.cancel(id,actor_id:7,permission:PERM)}
    result=collide(first,cancel)                                    # cancel hits BUSY while consumption is in flight
    refused("EVIDENCE_STATE",&cancel)                               # after commit: nothing left to cancel
    assert_equal "CONSUMED",evidence_status(id)["status"]
    assert_equal result,first.call
  end

  def test_13_cancel_first_blocks_consumption
    cmd,id=stored_setup
    BusinessEngine::CountEvidenceStore.cancel(id,actor_id:7,permission:PERM)
    refused("EVIDENCE_STATE"){cmd.call("A")}
    assert_equal 50,StockSlice.find(3).on_hand_qty
  end

  # ---- ADR-DEV-011 / SC-03b: SHORTAGE_COUNT on stored evidence under two real connections ----
  def shortage_stored_setup
    @lab.run(12)
    line=@lab.results[9]["line_ids"].first
    task=@lab.results[12]["line_ids"].first
    @lab.step(13,task_line_id:task,pick_qty:70)
    hold=run_cmd("PICK_SHORTAGE","short",outbound_line_id:line,task_line_id:task,short_qty:10)["hold_id"]
    store=BusinessEngine::CountEvidenceStore
    id=store.register(purpose:"SHORTAGE_COUNT",issuer:"CNT",source_ref:"P06-14",hold_id:hold,counted_qty:10,counted_by:5)
    store.approve(id,approver_id:7,permission:PERM)
    cmd=->(key){run_cmd("SHORTAGE_COUNT",key,hold_id:hold,counted_qty:10,evidence_id:id)}
    [cmd,id,hold]
  end

  def test_14_shortage_count_two_commands_consume_once
    cmd,id,hold=shortage_stored_setup
    first=-> {cmd.call("A")}
    second=-> {cmd.call("B")}
    result=collide(first,second)
    refused("NOT_OPEN_SHORTAGE",&second)                            # the hold is closed once A committed
    assert_equal result,first.call                                  # resend of A returns the first answer
    row=evidence_status(id)
    assert_equal ["CONSUMED",result["event_id"]],row.values_at("status","consumed_event_id")
    assert_equal "SHORTAGE_COUNT",WorkEvent.find(row["consumed_event_id"]).event_type
    assert_equal [10,1],[StockSlice.find(2).on_hand_qty,WorkEvent.where(event_type:"ADJUST_OUT").count]
    assert_equal 1,@db.select_value("select count(*) from count_evidence where status='CONSUMED'").to_i
  end

  def test_15_shortage_count_cancel_racing_consumption_cannot_overwrite
    cmd,id,hold=shortage_stored_setup
    first=-> {cmd.call("A")}
    cancel=-> {BusinessEngine::CountEvidenceStore.cancel(id,actor_id:7,permission:PERM)}
    result=collide(first,cancel)
    refused("EVIDENCE_STATE",&cancel)
    assert_equal "CONSUMED",evidence_status(id)["status"]
    assert_equal result,first.call
  end

  def test_16_shortage_count_cancel_first_blocks_consumption
    cmd,id,hold=shortage_stored_setup
    BusinessEngine::CountEvidenceStore.cancel(id,actor_id:7,permission:PERM)
    refused("EVIDENCE_STATE"){cmd.call("A")}
    assert_equal [20,"CANCELLED"],[StockSlice.find(2).on_hand_qty,evidence_status(id)["status"]]
  end
end
