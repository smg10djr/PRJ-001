require_relative "ex001_test"
require_relative "ship_lab"

# LITE-02: WarehouseReports#unshipped_by_order_line (request minus shipped minus cancelled per outbound line).
class UnshippedOutboundTest < Minitest::Test
  include LabSchema
  include ShipLab

  def setup
    ActiveRecord::Base.establish_connection(adapter:"sqlite3",database:":memory:")
    @db=ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_masters 07_documents 10_shipping].each{|f|sql(f)}
    [ArrivalLine,Inspection].each(&:reset_column_information)
    @n=0
  end
  def teardown
    [ArrivalLine,Inspection].each(&:reset_column_information)
  end

  def report(w=1,o=1) = WarehouseReports.new(warehouse_id:w,owner_id:o)
  def unshipped(w=1,o=1) = report(w,o).unshipped_by_order_line
  def snapshot
    @db.tables.sort.to_h{|t|[t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end
  def sql_count
    n=0
    sub=ActiveSupport::Notifications.subscribe("sql.active_record"){|*,p| n+=1 unless p[:name]=="SCHEMA" || p[:sql]=~/\A\s*(BEGIN|COMMIT|SAVEPOINT|RELEASE|ROLLBACK)/i}
    yield
    n
  ensure
    ActiveSupport::Notifications.unsubscribe(sub)
  end

  # Direct fixture rows: an extra outbound line (optionally in another warehouse/owner, with its own order).
  def add_line(request_qty,w:1,o:1)
    n=(@n+=1)
    @db.execute("INSERT OR IGNORE INTO warehouse (warehouse_id) VALUES (#{w})")
    @db.execute("INSERT OR IGNORE INTO party (party_id) VALUES (#{o})")
    @db.execute("INSERT OR IGNORE INTO stock_avail_ctrl (warehouse_id,owner_id,product_id) VALUES (#{w},#{o},1)")
    @db.execute("INSERT INTO outbound_order (outbound_id,warehouse_id,owner_id,ship_to_party_id,ext_order_no,source_system,split_no,status) VALUES (#{900+n},#{w},#{o},2,'X#{n}','T',1,'REQUESTED')")
    @db.execute("INSERT INTO outbound_line (outbound_id,line_no,warehouse_id,owner_id,product_id,request_qty) VALUES (#{900+n},1,#{w},#{o},1,#{request_qty})")
    @db.select_value("SELECT outbound_line_id FROM outbound_line WHERE outbound_id=#{900+n}").to_i
  end

  def test_t1_partial_first_shipment
    partial # includes the first shipment of 30
    assert_equal({@ol=>BigDecimal("50")},unshipped)
  end

  def test_t2_before_shipping_is_full_request
    through_allocation
    assert_equal({@ol=>BigDecimal("80")},unshipped)
  end

  def test_t3_split_shipments_summed_then_omitted
    partial
    assert_equal({@ol=>BigDecimal("50")},unshipped) # shipped 30 so far
    ship(19)
    refute unshipped.key?(@ol)
    assert_equal({},unshipped)
  end

  # T4: a direct insert is possible (FKs only need the shipment, commitment and slice), so the real over-shipped state
  # is built: request 80, shipment_line total 85.
  def test_t4_over_shipped_is_omitted_not_negative
    exercise_ship
    slice=@db.select_value("SELECT slice_id FROM stock_commitment WHERE commitment_id=#{@c2}")
    @db.execute("INSERT INTO shipment_line (shipment_id,seq_no,outbound_id,outbound_line_id,commitment_id,slice_id,ship_qty) " \
      "SELECT shipment_id,99,outbound_id,outbound_line_id,commitment_id,slice_id,5 FROM shipment_line WHERE commitment_id=#{@c2} LIMIT 1")
    assert_equal 85,ShipmentLine.sum(:ship_qty)
    refute slice.nil?
    result=unshipped
    refute result.key?(@ol)
    assert result.values.none?{|v| v.negative?}
  end

  # T4 (cache): issued_qty is only a cache; the report uses the shipment_line source (request 80, shipped 30, cache 0).
  def test_t4_issued_qty_cache_is_not_trusted
    partial
    @db.execute("UPDATE outbound_line SET issued_qty=0 WHERE outbound_line_id=#{@ol}")
    assert_equal 30,ShipmentLine.sum(:ship_qty)
    assert_equal({@ol=>BigDecimal("50")},unshipped)
  end

  # T5: two lines of the SAME order: line 1 (80, shipped 30) and line 2 (50, nothing shipped).
  def test_t5_multiple_lines
    partial
    order=@db.select_value("SELECT outbound_id FROM outbound_line WHERE outbound_line_id=#{@ol}").to_i
    @db.execute("INSERT INTO outbound_line (outbound_id,line_no,warehouse_id,owner_id,product_id,request_qty) VALUES (#{order},2,1,1,1,50)")
    second=@db.select_value("SELECT outbound_line_id FROM outbound_line WHERE outbound_id=#{order} AND line_no=2").to_i
    refute_equal @ol,second
    assert_equal({@ol=>BigDecimal("50"),second=>BigDecimal("50")},unshipped)
    # A separate order's line is reported as well.
    third=add_line(50)
    assert_equal({@ol=>BigDecimal("50"),second=>BigDecimal("50"),third=>BigDecimal("50")},unshipped)
  end

  # T6: 0.333 + 0.333 shipped through the engine (SHIP_CONFIRM with distinct request keys) against request 1.000.
  def test_t6_decimal_quantities_are_exact
    through_allocation
    order = issue("OUTBOUND_REGISTER", {
      request_key: "DEC-ORDER", warehouse_id: 1, owner_id: 1, ship_to_party_id: 2,
      ext_order_no: "DEC", split_no: 1, lines: [{product_id: 1, request_qty: "1.000"}]
    })
    @ol = order.fetch("line_ids").first
    step(10, outbound_line_id: @ol, reserve_qty: 1, request_key: "DEC-R", source_id: "DEC-R")
    @c1 = step(11, outbound_line_id: @ol, allocate_qty: 1, request_key: "DEC-A", source_id: "DEC-A").fetch("commitment_id")
    new_pick([1])
    @c2 = pick(13, pick_qty: 1).fetch("commitment_id")
    inspect_out("DEC-CHECK", 1)
    ship(19,ship_qty:"0.333",request_key:"DEC1",source_id:"DEC1")
    ship(19,ship_qty:"0.333",request_key:"DEC2",source_id:"DEC2")
    shipments = ShipmentLine.where(outbound_line_id: @ol).order(:shipment_id)
    assert_equal [BigDecimal("0.333")] * 2, shipments.pluck(:ship_qty)
    assert_equal BigDecimal("0.666"), shipments.sum(:ship_qty)
    assert_equal BigDecimal("1.000"), OutboundLine.find(@ol).request_qty
    assert_equal 0, @db.select_value("SELECT COUNT(*) FROM v_invariant_errors")
    left=unshipped.fetch(@ol)
    assert_kind_of BigDecimal,left
    assert_equal BigDecimal("0.334"),left
  end

  def test_t7_scope_isolated
    partial
    other_w=add_line(77,w:2,o:1)
    other_o=add_line(66,w:1,o:2)
    assert_equal({@ol=>BigDecimal("50")},unshipped)
    assert_equal({other_w=>BigDecimal("77")},unshipped(2,1))
    assert_equal({other_o=>BigDecimal("66")},unshipped(1,2))
    @db.execute("DELETE FROM outbound_line WHERE outbound_line_id IN (#{other_w},#{other_o})")
    assert_equal({},unshipped(2,1))
    assert_equal({},unshipped(1,2))
  end

  def test_t8_invalid_ids_rejected
    [{warehouse_id:1,owner_id:nil},{warehouse_id:0,owner_id:1},{warehouse_id:1,owner_id:-1},{warehouse_id:"1",owner_id:1}].each do |bad|
      assert_raises(Error){WarehouseReports.new(**bad)}
    end
  end

  def test_t9_read_only_and_constant_sql
    partial
    before=snapshot
    one=sql_count{unshipped}
    assert_equal before,snapshot
    4.times{|i| add_line(10+i)}
    before_five = snapshot
    fixture_tables = %w[outbound_line outbound_order stock_avail_ctrl warehouse party]
    assert_equal before.except(*fixture_tables), before_five.except(*fixture_tables)
    five = sql_count { assert_equal 5, unshipped.size }
    assert_equal before_five, snapshot
    assert_equal one,five
    assert_equal 1,one # a single grouped SELECT per call
  end

  # T9 (query cache): with the cache on, every call still reaches the DB with its own SELECT.
  def test_t9_query_cache_is_bypassed
    partial
    selects=[]
    sub=ActiveSupport::Notifications.subscribe("sql.active_record"){|*,p| selects << p if p[:sql]=~/\A\s*SELECT/i && p[:name]!="SCHEMA"}
    results=[]
    ActiveRecord::Base.cache do
      2.times{results << unshipped}
      assert_equal({@ol=>BigDecimal("50")},results.last)
      ship(19) # data changes while the cache is on
      results << unshipped
    end
    assert_equal [{@ol=>BigDecimal("50")},{@ol=>BigDecimal("50")},{}],results
    reports=selects.select{|p| p[:sql].include?("unshipped_qty")}
    assert_equal 3,reports.size
    assert reports.none?{|p| p[:cached]},"query cache served a report SELECT"
  ensure
    ActiveSupport::Notifications.unsubscribe(sub)
  end

  def test_t10_existing_methods_unchanged
    partial
    r=report
    assert_equal({@ol=>BigDecimal("30")},r.shipped_by_order_line)
    assert_equal 30,r.totals[:shipped]
    # The seed holds one inbound line (plan 100, received 90); LITE-01 behaviour is plan minus confirmed receipts.
    assert_equal({1002=>BigDecimal("10")},r.pending_inbound_by_line)
    assert_equal 1002,@db.select_value("SELECT inbound_line_id FROM inbound_line").to_i
    assert_equal({1011=>BigDecimal("90")},r.received_by_receipt)
    assert_equal 90,r.totals[:received]
  end

  # T12: real OUTBOUND_CANCEL commands (same preparation as outbound_policy_test ex8_04): pick 30, check 30, ship 30,
  # then cumulative cancel 20 -> 30 left, cumulative 50 -> omitted.
  def test_t12_cancelled_quantity_is_subtracted
    through_allocation
    new_pick
    @c2=pick(13,pick_qty:30)["commitment_id"]
    inspect_out("CANCEL-CHK",30)
    ship(15)
    assert_equal({@ol=>BigDecimal("50")},unshipped)
    cancel=->(key,qty){issue("OUTBOUND_CANCEL",{request_key:key,source_id:key,effective_date:"2026-12-15",outbound_line_id:@ol,cancel_qty:qty})}
    cancel.("C1",20)
    assert_equal [30,20],OutboundLine.find(@ol).values_at(:issued_qty,:cancelled_qty)
    assert_equal({@ol=>BigDecimal("30")},unshipped)
    cancel.("C2",30)
    assert_equal [30,50],OutboundLine.find(@ol).values_at(:issued_qty,:cancelled_qty)
    refute unshipped.key?(@ol)
    assert_equal({},unshipped)
  end
end
