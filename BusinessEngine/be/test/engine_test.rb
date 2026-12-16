require "minitest/autorun"
require_relative "../lib/business_engine"
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")

class EngineTest < Minitest::Test
  include BusinessEngine
  CASES = YAML.safe_load_file(File.join(__dir__, "ex007.yml"))
  def sql(file)
    src = File.read(File.join(__dir__, "../db/#{file}.sql")).gsub(/--.*$/, "")
    src.gsub!(/CREATE SEQUENCE.*?;/i,"CREATE TABLE lab_seq (id INTEGER PRIMARY KEY AUTOINCREMENT); INSERT INTO lab_seq VALUES(999);")
    src.gsub!(/NUMBER\(18,3\)/i, "decimal(18,3)")
    src.gsub!(/NUMBER\(\d+\)/i,"integer")
    src.gsub!(/VARCHAR2\(\d+( CHAR)?\)/i,"text")
    src.gsub!(/TIMESTAMP\(6\)/i,"datetime")
    src.gsub!(/SYSTIMESTAMP/i,"CURRENT_TIMESTAMP")
    src.gsub!(/DATE '/,"'")
    src.gsub!(/\b[A-Z][A-Z_0-9]*\b(?!')/) { |w| w.downcase }
    @db.raw_connection.execute_batch(src)
  end
  def setup
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    @db = ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_seed].each { |f| sql(f) }
  end
  def run_step(n, changes={})
    c = CASES.fetch(n)
    Executor.call(c["code"], c["input"].merge(changes.stringify_keys), authorize: ->(_,k){ k[:owner_id] == 1 })
  end
  def snapshot
    [CustodyMovement.where(to_location_id: 1).sum(:qty)-CustodyMovement.where(from_location_id: 1).sum(:qty),
     StockSlice.find(1).on_hand_qty,StockSlice.find(2).on_hand_qty,
     @db.select_value("select raw_available from v_availability"),WorkEvent.count,StockLedger.count,
     WarehouseTaskLine.sum(:completed_qty)]
  end
  def bridge
    run_step(4)
    sql("04_bridge")
  end
  def reject_step(reason, n=4, **changes)
    before = dump_rows
    assert_equal reason, assert_raises(Error){ run_step(n,changes) }.message
    assert_equal before, dump_rows
  end
  def dump_rows
    @db.tables.sort.to_h { |t| [t,@db.select_rows("select * from #{@db.quote_table_name(t)} order by rowid")] }
  end
  def test_ex007
    [4,7,8].each do |n|
      sql("04_bridge") if n == 7
      result = run_step(n)
      assert_equal CASES[n]["expected"], snapshot
      assert_empty @db.select_rows("select * from v_invariant_errors")
      assert_equal result, JSON.parse(CommandReceipt.find_by!(request_key: CASES[n]["input"]["request_key"]).result_data)
      assert_equal [1,1, n==4 ? 2 : 3], [Receipt.count,ReceiptLine.count,CustodyMovement.count]
      assert_equal({7=>"IN_PROGRESS",8=>"DONE"}[n],WarehouseTask.first.status) unless n==4
      puts "STEP %02d %s" % [n,snapshot.map(&:to_i).inspect]
    end
    assert_equal [90,-60,60,-30,30], StockLedger.order(:event_id,:leg_no).pluck(:qty_delta)
    assert_equal 3, CommandReceipt.count
  end
  def test_retry
    r=run_step(4)
    before=dump_rows
    assert_equal r,run_step(4,confirmed_qty:"90.000")
    assert_equal before,dump_rows
    reject_step("REQUEST_CONFLICT",confirmed_qty:80)
    reject_step("DUPLICATE_EVENT",request_key:"Other")
    reject_step("EVENT_CONFLICT",request_key:"Other",confirmed_qty:80)
  end
  def test_precision
    reject_step("QTY",confirmed_qty:0)
    reject_step("PRECISION",confirmed_qty:"0.0001")
    reject_step("FIELDS",sql:"bad")
  end
  def test_split
    run_step(4,confirmed_qty:"30.125")
    reject_step("PASS_LIMIT",request_key:"b",source_id:"t",confirmed_qty:60)
    run_step(4,request_key:"b",source_id:"t",confirmed_qty:"59.875")
    assert_equal 90,StockSlice.find(1).on_hand_qty
  end
  def test_pass
    reject_step("PASS_LIMIT",confirmed_qty:100)
    Inspection.update_all(status:"VOID")
    reject_step("INACTIVE")
  end
  def test_custody
    CustodyMovement.update_all(qty:80)
    reject_step("CUSTODY")
  end
  def test_closed
    BePeriod.update_all(status:"CLOSED")
    reject_step("CLOSED")
  end
  def test_permission
    assert_raises(Error){ Executor.call(CASES[4]["code"],CASES[4]["input"],authorize: ->(*){false}) }
    assert_equal 0,CommandReceipt.count
  end
  def test_task
    bridge
    run_step(7)
    reject_step("TASK_LIMIT",8,move_qty:31)
    run_step(8)
    reject_step("TASK_STATUS",8,request_key:"b",source_id:"new")
  end
  def test_hold
    bridge
    StockHold.create!(hold_id:1,slice_id:1,hold_qty:31,hold_reason:"test")
    reject_step("FREE_QTY",7)
  end
  def test_new_slice
    StockSlice.where(slice_id:2).delete_all
    bridge
    run_step(7)
    assert_equal 60,StockSlice.find_by!(location_id:2).on_hand_qty
  end
  def test_fault
    [4,7].each do |n|
      bridge if n==7
      before=dump_rows
      @db.execute("CREATE TRIGGER stop_write BEFORE UPDATE ON stock_slice WHEN OLD.slice_id=#{n==4 ? 1 : 2} BEGIN SELECT RAISE(ABORT,'stop'); END")
      assert_raises(ActiveRecord::StatementInvalid){run_step(n)}
      assert_equal before,dump_rows
      @db.execute("DROP TRIGGER stop_write")
    end
  end
  def test_drift
    StockSlice.where(slice_id:1).update_all(on_hand_qty:1)
    reject_step("BALANCE")
  end
  def test_changed_plan
    path=File.join(__dir__,"../config/scenarios/receipt_confirm.yml")
    altered=File.binread(path).sub(", POST_STOCK","")
    File.stub(:binread,altered){ reject_step("UNAPPROVED") }
  end
  def test_wrong_location
    bridge
    WarehouseTaskLine.update_all(to_location_id:3)
    reject_step("DESTINATION",7)
  end
  def test_wrong_basis
    before = dump_rows
    assert_raises(ActiveRecord::RecordNotFound){run_step(4,inspection_id:2)}
    assert_equal before,dump_rows
  end
end
