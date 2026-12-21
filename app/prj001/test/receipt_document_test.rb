require "minitest/autorun"
require_relative "full_setup"

class ReceiptDocumentTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  CODE="RECEIPT_CONFIRM"
  ALLOW=->(_,s){s[:owner_id]==1 && s[:warehouse_id]==1}
  def setup
    boot_lab
    @common={warehouse_id:1,owner_id:1}
  end

  def teardown
    refresh_models
  end

  def issue(code,key,items,**extra)
    Executor.call(code,@common.merge(request_key:key,lines:items).merge(extra),authorize:ALLOW).fetch("line_ids")
  end

  def prepare(key,products,qty)
    ids=issue("INBOUND_REGISTER","P#{key}",products.map{|p| {product_id:p,plan_base_qty:qty}},doc_no:"P#{key}")
    rows=products.each_with_index.map do |p,i|
      {inbound_line_id:ids[i],actual_product_id:p,lot_id:nil,arrived_base_qty:qty}
    end
    arrivals=issue("ARRIVAL_REGISTER","A#{key}",rows,doc_no:"A#{key}",dock_location_id:1)
    inspections=issue("INSPECTION_REGISTER","I#{key}",arrivals.map do |id|
      {arrival_line_id:id,portion_no:1,pass_qty:qty,fail_qty:0}
    end)
    arrivals.zip(inspections).map{|a,i| {arrival_line_id:a,inspection_id:i,confirmed_qty:qty}}
  end

  def doc(key,rows)
    {request_key:key,source_id:key,effective_date:"2026-12-15",lines:rows}
  end

  def call(input)
    Executor.call(CODE,input,authorize:ALLOW)
  end

  def batch(*docs)
    Executor.batch(CODE,docs,authorize:ALLOW)
  end

  def snapshot
    @db.tables.sort.to_h{|t| [t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end

  def reject(reason)
    before=snapshot
    assert_equal reason,assert_raises(Error){yield}.message
    assert_equal before,snapshot
  end

  def test_ex8_06_two_products_one_receipt
    Product.create!(product_id:2)
    StockAvailCtrl.create!(**@common,product_id:2)
    rows=prepare("X",[2,1],40)
    rows.first[:confirmed_qty]=30
    input=doc("X",rows)
    reject("DENIED"){Executor.call(CODE,input,authorize: ->(_,s){s[:product_id]==2})}
    result=call(input)
    assert_equal [1,1,2,2,2],[CommandReceipt.count,Receipt.count,ReceiptLine.count,WorkEvent.count,StockLedger.count]
    assert_equal 70,CustodyMovement.where(move_type:"ACCEPT").sum(:qty)
    assert_equal({result["receipt_id"] => 70}, WarehouseReports.new(warehouse_id: 1, owner_id: 1).received_by_receipt)
    assert_empty WarehouseReports.new(warehouse_id: 2, owner_id: 1).received_by_receipt
    assert_empty WarehouseReports.new(warehouse_id: 1, owner_id: 2).received_by_receipt
    assert_raises(Error) { WarehouseReports.new(warehouse_id: 1, owner_id: nil) }
    assert_equal [40,30],StockSlice.where(lot_id:nil).order(:product_id).pluck(:on_hand_qty)
    assert_equal [1,2],result["lines"].map{|r| r["line_no"]}
    result["lines"].each_with_index do |r,i|
      line=ReceiptLine.find(r["receipt_line_id"])
      assert_equal [result["receipt_id"],i+1,rows[i][:inspection_id],r["event_id"]],
        line.values_at(:receipt_id,:line_no,:inspection_id,:event_id)
      assert_equal CommandReceipt.first.id,WorkEvent.find(line.event_id).command_id
      assert_equal [[line.slice_id,line.confirmed_qty]],StockLedger.where(event_id:line.event_id).pluck(:slice_id,:on_hand_delta)
      assert_equal [line.confirmed_qty],CustodyMovement.where(receipt_line_id:line.id).pluck(:qty)
    end
    assert_empty @db.select_rows("SELECT * FROM v_inbound_errors")
    assert_empty @db.select_rows("SELECT * FROM v_invariant_errors")
    before=snapshot
    assert_equal result,call(input)
    assert_equal before,snapshot
    reject("REQUEST_CONFLICT"){call(input.merge(lines:rows.reverse))}
    reject("EVENT_CONFLICT"){call(doc("X",[rows.first,rows.last.merge(confirmed_qty:39)]).merge(request_key:"other"))}
    tasks=ReceiptLine.order(:line_no).map do |line|
      {from_slice_id:line.slice_id,to_location_id:2,receipt_line_id:line.id,request_qty:line.confirmed_qty.to_i}
    end
    ids=issue("PUTAWAY_TASK_CREATE","T",tasks,task_no:"T",assigned_user_id:1)
    ids.each_with_index do |id,index|
      Executor.call("PUTAWAY_EXECUTE",{request_key:"M#{index}",source_id:"M#{index}",
        effective_date:"2026-12-15",task_line_id:id,move_qty:tasks[index][:request_qty]},authorize:ALLOW)
    end
    assert_equal 0,StockSlice.where(location_id:1).sum(:on_hand_qty)
    assert_equal 70,StockSlice.where(location_id:2).sum(:on_hand_qty)
    assert_empty @db.select_rows("SELECT * FROM v_invariant_errors")
    BePeriod.update_all(status:"CLOSED")
    assert_equal result,call(input)
    reject("CLOSED"){call(doc("Y",rows))}
  end

  def test_ex8_08_continue_and_retry
    a=doc("A",prepare("A",[1]*30,1))
    b=doc("B",prepare("B",[1]*40,1))
    c=doc("C",prepare("C",[1]*30,1))
    broken=b.merge(lines:b[:lines].dup)
    broken[:lines][20]=b[:lines][20].merge(confirmed_qty:2)
    response=batch(a,broken,c)
    assert_equal %w[OK FAILED OK],response.map{|r| r["status"]}
    assert_equal ["B",2,21,"PASS_LIMIT"],response[1].values_at("request_key","position","line_no","error")
    assert_equal %w[A C],CommandReceipt.order(:command_id).pluck(:request_key)
    assert_equal [2,60,60,60,60],[Receipt.count,ReceiptLine.count,WorkEvent.count,StockLedger.count,CustodyMovement.where(move_type:"ACCEPT").count]
    assert_equal 60,StockSlice.sum(:on_hand_qty)
    assert_equal 0,ReceiptLine.where(inspection_id:b[:lines].map{|r| r[:inspection_id]}).count
    assert_equal 0,WorkEvent.where("source_key LIKE 'WMS:B%'").count
    saved=CommandReceipt.order(:command_id).pluck(:command_id,:result_data)
    assert_equal "OK",batch(b).first["status"]
    assert_equal saved,CommandReceipt.where(request_key:%w[A C]).order(:command_id).pluck(:command_id,:result_data)
    assert_equal [3,3,100,100,100,100],[CommandReceipt.count,Receipt.count,ReceiptLine.count,WorkEvent.count,StockLedger.count,StockSlice.sum(:on_hand_qty)]
    before=snapshot
    assert_equal %w[OK OK OK],batch(a,b,c).map{|r| r["status"]}
    assert_equal before,snapshot
    assert_empty @db.select_rows("SELECT * FROM v_inbound_errors")
  end

  def test_after_21st_insert_rolls_back_and_continues
    row=prepare("F",[1],100).first.merge(confirmed_qty:1)
    count=0
    on_insert=lambda do |*args|
      next unless args.last[:sql].match?(/INSERT INTO "stock_ledger"/i)
      count+=1
      raise Error,"FAULT" if count==51
    end
    response=ActiveSupport::Notifications.subscribed(on_insert,"sql.active_record") do
      batch(doc("A",[row]*30),doc("B",[row]*40),doc("C",[row]*30))
    end
    assert_equal %w[OK FAILED OK],response.map{|r|r["status"]}
    assert_equal [21,"FAULT"],response[1].values_at("line_no","error")
    assert_equal 81,count
    assert_equal %w[A C],CommandReceipt.order(:command_id).pluck(:request_key)
    assert_equal [2,60,60,60,60,60],[Receipt.count,ReceiptLine.count,WorkEvent.count,StockLedger.count,
      CustodyMovement.where(move_type:"ACCEPT").count,StockSlice.sum(:on_hand_qty)]
    assert_empty @db.select_rows("PRAGMA foreign_key_check")
  end

  def test_multi_inspection_shared_custody_and_limits
    @lab.run(2)
    a=ArrivalLine.first
    ids=issue("INSPECTION_REGISTER","I", [1,2].map{|n| {arrival_line_id:a.id,portion_no:n,pass_qty:50,fail_qty:0}})
    rows=ids.map{|id| {arrival_line_id:a.id,inspection_id:id,confirmed_qty:50}}
    move=CustodyMovement.find_by!(move_type:"ARRIVAL")
    move.update!(qty:90)
    reject("CUSTODY"){call(doc("C",rows))}
    move.update!(qty:100)
    result=call(doc("C",rows))
    assert_equal 2,result["lines"].size
    assert_equal 100,StockSlice.sum(:on_hand_qty)
    reject("PASS_LIMIT"){call(doc("D",[rows.first]))}
    reject("DUPLICATE_EVENT"){call(doc("C",rows).merge(request_key:"copy"))}
  end

  def test_batch_rejects_outer_transaction_and_missing_control
    input=doc("A",prepare("A",[1],5))
    @db.transaction { assert_equal "OUTER_TRANSACTION",assert_raises(Error){batch(input)}.message }
    # A missing control on another product must not block this document.
    Product.create!(product_id:2)
    bad=doc("B",prepare("B",[2],5))
    response=batch(bad,nil,input)
    assert_equal ["CTRL_MISSING","FIELDS",nil],response.map{|r|r["error"]}
    assert_equal %w[FAILED FAILED OK],response.map{|r|r["status"]}
    assert_equal ["A"],CommandReceipt.pluck(:request_key)
  end

  def test_mixed_plan_duplicate_and_invalid_data
    a=prepare("A",[1],10).first
    b=prepare("B",[1],10).first
    reject("MIXED_PLAN"){call(doc("A",[a,b]))}
    reject("BASIS"){call(doc("A",[a.merge(inspection_id:b[:inspection_id])]))}
    reject("PASS_LIMIT"){call(doc("A",[a,a]))}
    reject("LINES"){call(doc("A",[]))}
    reject("LINES"){call(doc("A",[a]*101))}
    reject("PRECISION"){call(doc("A",[a.merge(confirmed_qty:"0.0001")]))}
    reject("FIELDS"){call(doc("A",[a.merge(line_no:1)]))}
    input=doc("A",[a.merge(confirmed_qty:"0.100"),a.merge(confirmed_qty:"0.2")])
    result=call(input)
    assert_equal BigDecimal("0.3"),StockSlice.sum(:on_hand_qty)
    assert_equal result,call(input.merge(lines:[a.merge(confirmed_qty:"0.1"),a.merge(confirmed_qty:"0.200")]))
    reject("DUPLICATE_EVENT"){call(input.merge(request_key:"copy"))}
  end
end
