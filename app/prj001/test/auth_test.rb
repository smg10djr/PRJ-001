require "minitest/autorun"
require "minitest/mock"
require "tmpdir"
require_relative "full_setup"

# AUTH-04 stage B (ADR-DEV-014 D8/D9). Engine contract only: a recording fake policy, no Rails, no real identity.
# EB01~EB09 of docs/40-tasks/PRJ-001-AUTH-04.md section 3.4.
class AuthTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  DAY="2026-12-15"
  K={warehouse_id:1,owner_id:1,product_id:1}.freeze
  Store=CountEvidenceStore

  # Records every hook call. `fail_success`/`deny_replay` make the matching hook raise DENIED/BOOM.
  class Rec
    attr_reader :log
    def initialize(allow: true, fail_success: false, deny_replay: false)
      @log=[]; @allow=allow; @fail_success=fail_success; @deny_replay=deny_replay
    end
    def call(code,scope) = (@log << [:call,code,scope]; @allow)
    def begin_attempt!(code,resource,scopes) = @log << [:begin,code,resource,scopes]
    def authorize_replay!(resource,row,scopes)
      @log << [:authorize_replay,resource,row.class.name.split("::").last,scopes]
      raise BusinessEngine::Error,"DENIED" if @deny_replay
    end
    def record_replay!(resource,row) = @log << [:record_replay,resource,row.class.name.split("::").last]
    def record_success!(resource,row,scopes)
      @log << [:success,resource,row.class.name.split("::").last,scopes]
      raise BusinessEngine::Error,"BOOM" if @fail_success
    end
    def names = @log.map(&:first)
  end

  def setup
    boot_lab
    load_auth
  end
  def teardown = refresh_models

  def load_auth
    %w[15_count_evidence 16_auth].each{|f| @db.raw_connection.execute_batch(File.read(File.join(__dir__,"../db/#{f}.sql")))}
  end
  def snapshot
    @db.tables.sort.to_h{|t| [t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end
  def order_id = @lab.results[9]["line_ids"].first
  def task_id = @lab.results[12]["line_ids"].first

  def shortage_setup
    @lab.run(12)
    @picked=@lab.step(13,task_line_id:task_id,pick_qty:70)["commitment_id"]
    @shortage_args={request_key:"S",source_id:"S",effective_date:DAY,outbound_line_id:order_id,task_line_id:task_id,short_qty:10}
  end
  def shortage(policy,**over)
    Executor.call("PICK_SHORTAGE",@shortage_args.merge(over),authorize:policy)
  end

  def test_eb01_new_command_order
    shortage_setup
    p=Rec.new
    shortage(p)
    assert_equal [:call,:begin,:success],p.names
    assert_equal 1,p.names.count(:success)
    assert_equal 0,p.names.count(:authorize_replay)
    assert_equal [:begin,"PICK_SHORTAGE",:command,[K]],p.log[1]
    assert_equal [:success,:command,"CommandReceipt",[K]],p.log[2]
  end

  def test_eb02_record_success_failure_rolls_everything_back
    shortage_setup
    before=snapshot
    err=assert_raises(Error){shortage(Rec.new(fail_success: true))}
    assert_equal "BOOM",err.message
    assert_equal before,snapshot
    %w[command_receipt work_event stock_ledger stock_slice count_evidence].each do |t|
      assert_equal before[t],snapshot[t],t
    end
  end

  def test_eb03_replay_sequence_and_no_stock_change
    shortage_setup
    first=shortage(Rec.new)
    before=snapshot
    p=Rec.new
    assert_equal first,shortage(p)
    assert_equal [:call,:begin,:authorize_replay,:record_replay],p.names
    assert_equal before,snapshot
  end

  def test_eb04_denied_replay_hides_hash_comparison
    shortage_setup
    shortage(Rec.new)
    before=snapshot
    err=assert_raises(Error){shortage(Rec.new(deny_replay: true),short_qty:5)}
    assert_equal "DENIED",err.message
    assert_equal before,snapshot
    # control: with an allowing policy the same changed body is the ordinary conflict
    assert_equal "REQUEST_CONFLICT",assert_raises(Error){shortage(Rec.new,short_qty:5)}.message
  end

  def test_eb05_request_key_race_replays_in_a_new_transaction
    skip_memory=Dir.mktmpdir("auth04")
    file=File.join(skip_memory,"race.db")
    ActiveRecord::Base.establish_connection(adapter:"sqlite3",database:file)
    @db=ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007].each{|f|sql(f)}
    refresh_models
    @lab=FullLab.new
    load_auth
    shortage_setup
    first=shortage(Rec.new)
    original=CommandReceipt.method(:find_by)
    calls=0
    hide_first=->(*a,**k){(calls+=1)==1 ? nil : original.call(*a,**k)}
    p=Rec.new
    before=snapshot
    result=CommandReceipt.stub(:find_by,hide_first){shortage(p)}
    assert_equal first,result
    # first transaction: begin only (create! hit the unique key); then a NEW transaction runs the replay sequence
    assert_equal [:call,:begin,:begin,:authorize_replay,:record_replay],p.names
    assert_equal 0,p.names.count(:success)
    assert_equal before,snapshot
    assert_equal false,@db.transaction_open?
  ensure
    ActiveRecord::Base.connection_pool.disconnect!
    FileUtils.remove_entry(skip_memory) if skip_memory && Dir.exist?(skip_memory)
  end

  def test_eb06_documents_and_receipt_pass_resource_and_scopes
    ids={}
    pol=->{Rec.new}
    scope={warehouse_id:1,owner_id:1}
    p=pol.call
    plan=Executor.call("INBOUND_REGISTER",{warehouse_id:1,owner_id:1,request_key:"P1",doc_no:"P1",source_party_id:3,
      lines:[{product_id:1,plan_base_qty:100}]},authorize:p)
    ids[:inbound]=plan["line_ids"].first
    assert_equal [:call,:begin,:success],p.names
    assert_equal [:begin,"INBOUND_REGISTER",:document,[scope]],p.log[1]
    assert_equal [:success,:document,"BeDocRequest",[scope]],p.log[2]

    p=pol.call
    arr=Executor.call("ARRIVAL_REGISTER",{warehouse_id:1,owner_id:1,request_key:"A1",doc_no:"A1",dock_location_id:1,
      lines:[{inbound_line_id:ids[:inbound],actual_product_id:1,lot_id:nil,arrived_base_qty:100}]},authorize:p)
    assert_equal [[:begin,"ARRIVAL_REGISTER",:document,[scope]],[:success,:document,"BeDocRequest",[scope]]],p.log.values_at(1,2)

    p=pol.call
    ins=Executor.call("INSPECTION_REGISTER",{warehouse_id:1,owner_id:1,request_key:"I1",
      lines:[{arrival_line_id:arr["line_ids"].first,portion_no:1,pass_qty:100,fail_qty:0}]},authorize:p)
    assert_equal [[:begin,"INSPECTION_REGISTER",:document,[scope]],[:success,:document,"BeDocRequest",[scope]]],p.log.values_at(1,2)

    p=pol.call
    Executor.call("OUTBOUND_REGISTER",{warehouse_id:1,owner_id:1,request_key:"O1",ship_to_party_id:2,ext_order_no:"SO1",
      split_no:1,lines:[{product_id:1,request_qty:10}]},authorize:p)
    assert_equal [[:begin,"OUTBOUND_REGISTER",:document,[scope]],[:success,:document,"BeDocRequest",[scope]]],p.log.values_at(1,2)

    # ReceiptDocument: one policy object, one success per document, scopes are the unique scope pairs
    row={arrival_line_id:arr["line_ids"].first,inspection_id:ins["line_ids"].first}
    docs=[{request_key:"R1",source_id:"R1",effective_date:DAY,lines:[row.merge(confirmed_qty:40)]},
          {request_key:"R2",source_id:"R2",effective_date:DAY,lines:[row.merge(confirmed_qty:60)]}]
    p=pol.call
    out=Executor.batch("RECEIPT_CONFIRM",docs,authorize:p)
    assert_equal %w[OK OK],out.map{|r| r["status"]}
    assert_equal 2,p.names.count(:success)
    assert_equal 2,p.names.count(:begin)
    rc_scope=p.log.find{|e| e[0]==:success}[3]
    assert_equal [K],rc_scope
    assert_equal [:command],p.log.select{|e| e[0]==:success}.map{|e| e[1]}.uniq
  end

  def test_eb07_lambda_is_wrapped_as_legacy
    fn=->(_,_){true}
    w=ExecutionPolicy.wrap(fn)
    assert_instance_of ExecutionPolicy::Legacy,w
    assert w.legacy?
    assert_equal true,w.call("X",{})
    assert_nil w.begin_attempt!("X",:command,[])
    assert_nil w.record_success!(:command,nil,[])
    rec=Rec.new
    assert_same rec,ExecutionPolicy.wrap(rec)
    assert_equal "POLICY",assert_raises(Error){ExecutionPolicy.wrap(Object.new)}.message
    shortage_setup
    r1=shortage(fn)
    assert_equal r1,shortage(fn)
    assert_equal "REQUEST_CONFLICT",assert_raises(Error){shortage(fn,short_qty:5)}.message
    assert_equal "DENIED",assert_raises(Error){shortage(->(_,_){false},request_key:"S2",source_id:"S2")}.message
  end

  # --- grant-bound approval (D8) -------------------------------------------------------------------------
  def users_and_grants
    now=1_765_000_000_000
    [5,7,9].each{|u| @db.execute("INSERT INTO wms_user(user_id,issuer,subject,status,created_at) VALUES(#{u},'urn:t','s#{u}','ACTIVE',#{now})")}
    @db.execute("INSERT INTO scope_grant(grant_id,user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) VALUES(1,7,1,1,'SUPERVISOR',#{now},9)")
    @db.execute("INSERT INTO scope_grant(grant_id,user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) VALUES(2,7,1,1,'CANCELLER',#{now},9)")
  end
  def approved_evidence
    @lab.run(12)
    @picked=@lab.step(13,task_line_id:task_id,pick_qty:70)["commitment_id"]
    @hold=Executor.call("PICK_SHORTAGE",@shortage_args=({request_key:"S",source_id:"S",effective_date:DAY,outbound_line_id:order_id,
      task_line_id:task_id,short_qty:10}),authorize:->(_,_){true})["hold_id"]
    users_and_grants
    id=Store.register(purpose:"SHORTAGE_COUNT",issuer:"CNT",source_ref:"R1",hold_id:@hold,counted_qty:20,counted_by:5)
    Store.approve(id,approver_id:7,permission:->(*){true},grant_id:1)
    id
  end
  def count(id,approval)
    Executor.call("SHORTAGE_COUNT",{request_key:"C#{id}",source_id:"C#{id}",effective_date:DAY,hold_id:@hold,evidence_id:id,counted_qty:20},
      authorize:->(_,_){true},approval:approval,evidence:Store.source)
  end

  def test_eb08_approved_grant_mismatch_blocks_consumption
    id=approved_evidence
    assert_equal 1,@db.select_value("select approved_grant_id from count_evidence where evidence_id=#{id}")
    assert_equal 1,Store.lookup(id)[:approved_grant_id]
    # the row is changed between the engine's read and the consuming UPDATE
    swap=->(_code,_scope,_facts){@db.execute("UPDATE count_evidence SET approved_grant_id=2 WHERE evidence_id=#{id}");7}
    before=snapshot
    assert_equal "EVIDENCE_STATE",assert_raises(Error){count(id,swap)}.message
    assert_equal before,snapshot
    assert_equal ["APPROVED",nil],@db.select_rows("select status,consumed_event_id from count_evidence where evidence_id=#{id}").first
    # control: the unchanged grant is consumed exactly once
    count(id,->(_,_,_){7})
    assert_equal ["CONSUMED",1],@db.select_rows("select status,approved_grant_id from count_evidence where evidence_id=#{id}").first
  end

  def test_eb08b_approval_receives_command_id
    id=approved_evidence
    seen=nil
    count(id,->(_c,_s,facts){seen=facts["command_id"];7})
    assert_kind_of Integer,seen
    assert_equal seen,@db.select_value("select command_id from command_receipt where request_key='C#{id}'")
  end

  def test_eb09_permission_db_error_is_not_a_refusal
    @lab.run(12)
    @picked=@lab.step(13,task_line_id:task_id,pick_qty:70)["commitment_id"]
    hold=Executor.call("PICK_SHORTAGE",{request_key:"S",source_id:"S",effective_date:DAY,outbound_line_id:order_id,
      task_line_id:task_id,short_qty:10},authorize:->(_,_){true})["hold_id"]
    id=Store.register(purpose:"SHORTAGE_COUNT",issuer:"CNT",source_ref:"R1",hold_id:hold,counted_qty:20,counted_by:5)
    busy=->(*){raise ActiveRecord::StatementInvalid,"database is locked"}
    assert_raises(ActiveRecord::StatementInvalid){Store.approve(id,approver_id:7,permission:busy)}
    assert_equal "PENDING",@db.select_value("select status from count_evidence where evidence_id=#{id}")
    boom=->(*){raise "x"}
    assert_equal "MANAGER_REQUIRED",assert_raises(Error){Store.approve(id,approver_id:7,permission:boom)}.message
    assert_equal "PENDING",@db.select_value("select status from count_evidence where evidence_id=#{id}")
  end
end
