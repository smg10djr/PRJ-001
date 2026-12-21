require "minitest/autorun"
require_relative "full_setup"

# LITE-01: WarehouseReports#pending_inbound_by_line (planned minus confirmed receipt quantity per inbound line).
class PendingInboundTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  ALLOW=->(_,s){s[:owner_id]==1 && s[:warehouse_id]==1}

  def setup
    boot_lab
    @common={warehouse_id:1,owner_id:1}
    @n=0
  end

  def teardown
    refresh_models
  end

  def issue(code,key,items,**extra)
    Executor.call(code,@common.merge(request_key:key,lines:items).merge(extra),authorize:ALLOW).fetch("line_ids")
  end

  def report(**scope) = WarehouseReports.new(**{warehouse_id:1,owner_id:1}.merge(scope))

  # Registers one inbound line per plan quantity; `upto` is :plan, :arrival or :inspection.
  # Returns [[inbound_line_id, arrival_line_id, inspection_id], ...].
  def register(plans,upto: :inspection)
    k=(@n+=1)
    ids=issue("INBOUND_REGISTER","P#{k}",plans.map{|q| {product_id:1,plan_base_qty:q}},doc_no:"P#{k}")
    return ids.map{|i| [i]} if upto==:plan
    rows=ids.zip(plans).map{|i,q| {inbound_line_id:i,actual_product_id:1,lot_id:nil,arrived_base_qty:q}}
    arrivals=issue("ARRIVAL_REGISTER","A#{k}",rows,doc_no:"A#{k}",dock_location_id:1)
    return ids.zip(arrivals).map{|i,a| [i,a]} if upto==:arrival
    inspections=issue("INSPECTION_REGISTER","I#{k}",arrivals.zip(plans).map{|a,q| {arrival_line_id:a,portion_no:1,pass_qty:q,fail_qty:0}})
    ids.zip(arrivals,inspections)
  end

  def confirm(entries,qtys)
    k=(@n+=1)
    rows=entries.zip(qtys).map{|(_,a,i),q| {arrival_line_id:a,inspection_id:i,confirmed_qty:q}}
    Executor.call("RECEIPT_CONFIRM",{request_key:"R#{k}",source_id:"R#{k}",effective_date:"2026-12-15",lines:rows},authorize:ALLOW)
  end

  def snapshot
    @db.tables.sort.to_h{|t| [t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end

  def sql_count
    n=0
    sub=ActiveSupport::Notifications.subscribe("sql.active_record"){|*,p| n+=1 unless p[:name]=="SCHEMA" || p[:sql]=~/\A\s*(BEGIN|COMMIT|SAVEPOINT|RELEASE|ROLLBACK)/i}
    yield
    n
  ensure
    ActiveSupport::Notifications.unsubscribe(sub)
  end

  def test_t1_partial_receipt
    e=register([100]); confirm(e,[70])
    assert_equal({e[0][0]=>BigDecimal("30")},report.pending_inbound_by_line)
  end

  def test_t2_unconfirmed_lines_are_fully_pending
    planned=register([100],upto: :plan)
    arrived=register([60],upto: :inspection)
    assert_equal BigDecimal("100"),report.pending_inbound_by_line.fetch(planned[0][0])
    assert_equal BigDecimal("60"),report.pending_inbound_by_line.fetch(arrived[0][0])
  end

  def test_t3_split_receipts_are_summed
    e=register([100]); confirm(e,[40]); confirm(e,[30])
    assert_equal BigDecimal("30"),report.pending_inbound_by_line.fetch(e[0][0])
  end

  def test_t4_fully_received_line_is_omitted
    e=register([100]); confirm(e,[100])
    refute report.pending_inbound_by_line.key?(e[0][0])
  end

  def test_t5_multiple_lines
    e=register([100,50],upto: :inspection)
    confirm([e[0]],[70])
    assert_equal({e[0][0]=>BigDecimal("30"),e[1][0]=>BigDecimal("50")},report.pending_inbound_by_line)
  end

  def test_t6_other_scope_is_isolated
    e=register([100]); confirm(e,[70])
    assert_equal({},report(warehouse_id:2).pending_inbound_by_line)
    assert_equal({},report(owner_id:2).pending_inbound_by_line)
  end

  def test_t7_invalid_ids_rejected
    [{owner_id:nil},{warehouse_id:0},{owner_id:-1},{warehouse_id:"1"}].each do |bad|
      assert_raises(Error){report(**bad)}
    end
  end

  def test_t8_read_only_and_constant_sql
    e=register([100]); confirm(e,[70])
    before=snapshot
    one=sql_count{report.pending_inbound_by_line}
    assert_equal before,snapshot
    register([10,20,30,40],upto: :inspection)
    five=sql_count{report.pending_inbound_by_line}
    assert_equal one,five
  end

  def test_t9_existing_report_unchanged
    e=register([100]); r=confirm(e,[70])
    assert_equal 70,report.totals[:received]
    refute_empty r
  end

  def test_negative_pending_is_not_reported
    e=register([100]); confirm(e,[70])
    @db.execute("UPDATE inbound_line SET plan_base_qty = 50 WHERE inbound_line_id = #{e[0][0]}") rescue skip("plan cannot be lowered in this schema")
    refute report.pending_inbound_by_line.key?(e[0][0])
  end
end