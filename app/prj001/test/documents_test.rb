require_relative "engine_test"

class EngineTest
  def docs
    ActiveRecord::Base.establish_connection(adapter:"sqlite3",database:":memory:")
    @db=ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_masters 07_documents].each{|f|sql(f)}
    [ArrivalLine,Inspection].each(&:reset_column_information)
    @f=YAML.safe_load_file(File.join(__dir__,"requests.yml"))
  end
  def teardown
    [ArrivalLine,Inspection].each(&:reset_column_information)
  end
  def doc(key,code=nil,policy: ->(_,s){s=={warehouse_id:1,owner_id:1}})
    Executor.call(code || {"plan"=>"INBOUND_REGISTER","arrival"=>"ARRIVAL_REGISTER","inspection"=>"INSPECTION_REGISTER","revise"=>"INBOUND_REVISE"}.fetch(key),@f[key],authorize:policy)
  end
  def plan_and_arrive
    @f["arrival"]["lines"][0]["inbound_line_id"]=doc("plan")["line_ids"][0]
    @f["inspection"]["lines"][0]["arrival_line_id"]=doc("arrival")["line_ids"][0]
  end
  def no_change(reason)
    before=dump_rows
    assert_equal reason,assert_raises(Error){yield}.message
    assert_equal before,dump_rows
  end
  def test_connected
    docs
    plan_and_arrive
    i=doc("inspection")
    assert_equal [1,1,1,1,1,1],[InboundOrder,InboundLine,Arrival,ArrivalLine,Inspection,CustodyMovement].map(&:count)
    assert_equal [100,0,0,0,0,0,0],snapshot
    assert_equal 0,CommandReceipt.count
    r=run_step(4,arrival_line_id:ArrivalLine.first.id,inspection_id:i["line_ids"].first)
    assert_equal CASES[4]["expected"],snapshot
    assert_equal ArrivalLine.first.id,ReceiptLine.find(r["receipt_line_id"]).arrival_line_id
    assert_equal [3,1],[BeDocRequest.count,CommandReceipt.count]
    puts "01-04 PASS custody=10 S1=90 available=0"
    sql("08_bridge")
    run_step(7)
    run_step(8)
    sql("06_order")
    run_step(10)
    run_step(11)
    assert_equal CASES[11]["expected_rights"],rights
    assert_empty @db.select_rows("select * from v_invariant_errors")
  end
  def test_multi
    docs
    @f["plan"]["lines"]*=3
    p=doc("plan")
    assert_equal 3,p["line_ids"].uniq.size
    assert_equal [1,2,3],InboundLine.where(inbound_id:p["inbound_id"]).order(:line_no).pluck(:line_no)
    @f["arrival"]["lines"]=p["line_ids"].map{|id|@f["arrival"]["lines"].first.merge("inbound_line_id"=>id)}
    a=doc("arrival")
    assert_equal a["line_ids"],CustodyMovement.order(:custody_move_id).pluck(:arrival_line_id)
    assert_equal 300,CustodyMovement.sum(:qty)
    assert_equal 0,VStockLedger.count
  end
  def test_failure_on_second_line
    docs
    @f["plan"]["lines"]*=2
    @db.execute("CREATE TRIGGER fault BEFORE INSERT ON inbound_line WHEN NEW.line_no=2 BEGIN SELECT RAISE(ABORT,'stop'); END")
    before=dump_rows
    assert_raises(ActiveRecord::StatementInvalid){doc("plan")}
    assert_equal before,dump_rows
    @db.execute("DROP TRIGGER fault")
    assert_equal 2,doc("plan")["line_ids"].size
  end
  def test_repeat_and_permission
    docs
    result=doc("plan")
    @f["plan"]["lines"][0]["plan_base_qty"]="100.000"
    assert_equal result,doc("plan")
    no_change("DENIED"){doc("plan",policy:->(*){false})}
    @f["plan"]["lines"][0]["plan_base_qty"]=91
    no_change("REQUEST_CONFLICT"){doc("plan")}
  end
  def test_modify
    docs
    id=doc("plan")["line_ids"].first
    @f["revise"]={"request_key"=>"U1","warehouse_id"=>1,"owner_id"=>1,"lines"=>[{"inbound_line_id"=>id,"revision_no"=>1,"plan_base_qty"=>110}]}
    r=doc("revise")
    assert_equal r,doc("revise")
    assert_equal [110,2],InboundLine.find(id).values_at(:plan_base_qty,:revision_no)
    @f["revise"]["request_key"]="U2"
    no_change("STALE_REVISION"){doc("revise")}
    @f["arrival"]["lines"][0]["inbound_line_id"]=id
    doc("arrival")
    @f["revise"]["lines"][0]["revision_no"]=2
    no_change("ALREADY_ARRIVED"){doc("revise")}
  end
  def test_atomic_arrival
    docs
    id=doc("plan")["line_ids"].first
    @f["arrival"]["lines"][0]["inbound_line_id"]=id
    @f["arrival"]["lines"]*=2
    no_change("PLAN_LIMIT"){doc("arrival")}
    assert_equal 0,CustodyMovement.count
    @f["arrival"]["dock_location_id"]=2
    no_change("DOCK"){doc("arrival")}
  end
  def test_unplanned
    docs
    doc("arrival")
    assert_nil ArrivalLine.first.inbound_line_id
    assert_equal 100,CustodyMovement.sum(:qty)
  end
  def test_inspection_portions
    docs
    plan_and_arrive
    row=@f["inspection"]["lines"].first
    row.merge!("pass_qty"=>60,"fail_qty"=>0)
    @f["inspection"]["lines"]<<row.merge("portion_no"=>2,"pass_qty"=>31,"fail_qty"=>10)
    no_change("INSPECTION_LIMIT"){doc("inspection")}
    @f["inspection"]["lines"].last["pass_qty"]=30
    doc("inspection")
    assert_equal 90,Inspection.sum(:pass_qty)
    assert_equal 10,Inspection.sum(:fail_qty)
  end
  def test_bad_input
    docs
    @f["plan"]["lines"][0]["plan_base_qty"]="1.0001"
    no_change("PRECISION"){doc("plan")}
    @f["plan"]["lines"][0]["stock_status"]="AVAILABLE"
    no_change("LINE_FIELDS"){doc("plan")}
    @f["plan"]["lines"]=[]
    no_change("LINES"){doc("plan")}
  end
  def test_restricted
    docs
    p=YAML.safe_load_file(File.join(__dir__,"../config/documents/arrival_register.yml"))
    p["each"].pop
    assert_raises(Error){Documents.compile("ARRIVAL_REGISTER",p)}
    p=YAML.safe_load_file(File.join(__dir__,"../config/documents/inbound_revise.yml"))
    p["each"][0]["target"]="stock_slice"
    assert_raises(Error){Documents.compile("INBOUND_REVISE",p)}
    p["each"][0]["target"]="inbound_line"
    p["each"][0]["fields"]["product_id"]="item.product_id"
    assert_raises(Error){Documents.compile("INBOUND_REVISE",p)}
  end
  def test_new_code
    docs
    doc("plan","TRANSFER_PLAN_REGISTER")
    assert_equal "TRANSFER",InboundOrder.first.inbound_type
    assert_equal 1,InboundLine.count
  end
  def test_scope_and_basis
    docs
    id=doc("plan")["line_ids"].first
    @f["arrival"]["lines"].first["inbound_line_id"]=id
    @db.execute("insert into party values (2)")
    @f["arrival"]["owner_id"]=2
    no_change("SCOPE"){doc("arrival",policy:->(*){true})}
    @f["arrival"]["owner_id"]=1
    @db.execute("insert into product values (2)")
    @f["arrival"]["lines"].first["actual_product_id"]=2
    no_change("LOT"){doc("arrival")}
    @f["arrival"]["lines"].first["lot_id"]=nil
    no_change("PRODUCT_MISMATCH"){doc("arrival")}
  end
  def test_partitioned_deliveries
    docs
    id=doc("plan")["line_ids"].first
    @f["arrival"]["lines"].first.merge!("inbound_line_id"=>id,"arrived_base_qty"=>60)
    doc("arrival")
    @f["arrival"].merge!("doc_no"=>"AR2","request_key"=>"part2")
    no_change("PLAN_LIMIT"){doc("arrival")}
    @f["arrival"]["lines"].first["arrived_base_qty"]=40
    doc("arrival")
    assert_equal [2,100],[Arrival.count,CustodyMovement.sum(:qty)]
  end
end
