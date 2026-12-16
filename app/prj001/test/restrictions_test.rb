require_relative "shipping_test"
require_relative "full_setup"

class RestrictionsTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  def setup
    boot_lab
  end
  def teardown
    refresh_models
  end
  def snapshot
    @db.tables.sort.to_h{|t|[t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end
  def reject(reason)
    before=snapshot
    e=assert_raises(Error){yield}
    assert_equal reason,e.message
    assert_equal before,snapshot
  end
  def hold(**extra)
    @lab.issue("STOCK_HOLD",{request_key:"H",source_id:"H",slice_id:2,hold_qty:5,
      hold_reason:"RECALL_REVIEW",effective_date:"2026-12-15"}.merge(extra))
  end
  def release(id,**extra)
    @lab.issue("RELEASE_HOLD",{request_key:"R",source_id:"R",hold_id:id,effective_date:"2026-12-15"}.merge(extra))
  end
  def send_back(key,*amounts)
    aid=@lab.results[2]["line_ids"].first
    @lab.issue("CUSTODY_RETURN",{request_key:key,warehouse_id:1,owner_id:1,
      lines:amounts.map{|q|{arrival_line_id:aid,return_qty:q}}})
  end
  def test_complete
    @lab.run
    assert_equal 21,@lab.trace.length
    assert_equal 28,@lab.tables.size
    assert_equal 78,@lab.tables.values.sum
    assert_equal [11,11,14,9,1,9],[CommandReceipt,WorkEvent,StockLedger,VStockCommitmentTxn,StockHold,BeDocRequest].map(&:count)
    assert_equal 10,VAvailability.first.raw_available
    assert_equal WorkEvent.find_by!(event_type:"RELEASE_HOLD").posted_at,StockHold.first.released_at
    assert_equal [5,-5],WorkEvent.where.not(hold_id:nil).order(:event_id).pluck(:hold_qty_delta)
    assert_equal @lab.results[16],@lab.execute_step(16)
    assert_equal @lab.results[20],@lab.execute_step(20)
    assert_equal @lab.results[5],@lab.execute_step(5)
    reject("ALREADY_RELEASED"){release(StockHold.first.id)}
    assert_equal 0,StockLedger.where(event_id:WorkEvent.where.not(hold_id:nil).select(:event_id)).count
  end
  def test_return
    @lab.run(4)
    reject("FAIL_LIMIT"){send_back("a",4,7)}
    r=send_back("a",4)
    assert_equal r,send_back("a","4.000")
    reject("REQUEST_CONFLICT"){send_back("a",3)}
    reject("FAIL_LIMIT"){send_back("b",7)}
    send_back("b",6)
    assert_equal 90,StockSlice.find(1).on_hand_qty
    assert_equal 1,WorkEvent.count
    assert_equal 10,CustodyMovement.where(move_type:"RETURN").sum(:qty)
  end
  def test_no_disposition_without_failure
    @lab.run(2)
    reject("FAIL_LIMIT"){send_back("missing",1)}
  end
  def test_dock_short
    @lab.run(4)
    CustodyMovement.where(move_type:"ARRIVAL").update_all(qty:95)
    reject("CUSTODY"){send_back("short",10)}
  end
  def test_reservation_and_allocation
    @lab.run(10)
    reject("AVAILABLE"){hold(hold_qty:11)}
    @lab.run(11)
    reject("FREE_QTY"){hold(hold_qty:11)}
    reject("HOLD_LOCATION"){hold(slice_id:1)}
    reject("HOLD_REASON"){hold(hold_reason:"")}
    reject("QTY"){hold(hold_qty:0)}
    reject("PRECISION"){hold(hold_qty:"1.0001")}
  end
  def test_multi
    @lab.run(15)
    h=hold
    assert_equal h,hold
    reject("DUPLICATE_EVENT"){hold(request_key:"NEW")}
    reject("EVENT_CONFLICT"){hold(request_key:"NEW",hold_qty:3)}
    reject("REQUEST_CONFLICT"){hold(hold_qty:3)}
    other=hold(request_key:"H2",source_id:"H2",hold_qty:3)
    assert_equal 2,VAvailability.first.raw_available
    reject("FIELDS"){release(h["hold_id"],hold_qty:1)}
    release(h["hold_id"])
    assert_equal 7,VAvailability.first.raw_available
    release(other["hold_id"],request_key:"R2",source_id:"R2")
    assert_equal 10,VAvailability.first.raw_available
  end
  def test_rollback
    @lab.run(15)
    [[16,"BEFORE INSERT ON work_event WHEN NEW.event_type='HOLD'"],
     [16,"BEFORE UPDATE ON command_receipt"],
     [20,"BEFORE UPDATE ON stock_hold"],
     [20,"BEFORE UPDATE ON command_receipt"]].each do |n,hook|
      @lab.run(19) if n==20 && @lab.trace.size==16
      before=snapshot
      @db.execute("CREATE TRIGGER fault6 #{hook} BEGIN SELECT RAISE(ABORT,'fault6'); END")
      e=assert_raises(ActiveRecord::StatementInvalid){@lab.execute_step(n)}
      assert_match(/fault6/,e.message)
      assert_equal before,snapshot
      @db.execute("DROP TRIGGER fault6")
    end
    assert_equal 78,@lab.run.tables.values.sum
  end
  def test_reconciliation_catches_data_change
    @lab.run
    Product.where(product_id:1).update_all(name:"drift")
    assert_match(/PRODUCT/,assert_raises(RuntimeError){@lab.compare_tables}.message)
  end
  def test_history_guard
    @lab.run(16)
    WorkEvent.where(event_type:"HOLD").update_all(hold_qty_delta:4)
    reject("HOLD_HISTORY"){@lab.execute_step(20)}
    assert_equal 1,@db.select_value("select count(*) from v_restriction_errors")
  end
  def test_date
    @lab.run(16)
    BePeriod.create!(business_day:Date.new(2026,12,14),status:"OPEN")
    reject("RELEASE_DATE") do
      Executor.call("RELEASE_HOLD",{request_key:"R",source_id:"R",hold_id:StockHold.first.id,
        effective_date:"2026-12-14"},business_day:"2026-12-14",authorize: ->(*){true})
    end
  end
end
