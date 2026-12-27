require_relative "restrictions_test"
require_relative "period_test"
require_relative "business_days_test"
require_relative "receipt_document_test"
require_relative "outbound_policy_test"
require_relative "shortage_reopen_test"
require_relative "count_evidence_test"
require_relative "pending_inbound_test"
require_relative "unshipped_outbound_test"
require_relative "harness_guard_test"

class A7Test < Minitest::Test
  include FullSetup
  include BusinessEngine
  def setup
    boot_lab
  end
  def teardown
    refresh_models
  end

  def test_two_views_and_single_journal
    @lab.run
    assert_equal 14, StockLedger.count
    assert_equal 11, VStockLedger.count
    assert_equal 9, VStockCommitmentTxn.count
    assert_equal 6, StockLedger.where("on_hand_delta<>0 AND commitment_delta<>0").count
    refute @db.table_exists?(:stock_commitment_txn)
    assert_equal 9, StockLedger.where.not(commitment_recorded_at:nil).count
    assert_equal 2, StockLedger.where(slice_id:nil).count
    assert_empty @db.select_rows("PRAGMA foreign_key_check")
  end

  def test_inbound_header_and_times
    @lab.run
    refute_includes ArrivalLine.column_names,"warehouse_id"
    refute_includes ArrivalLine.column_names,"dock_location_id"
    refute_includes Arrival.column_names,"owner_id"
    refute_includes Receipt.column_names,"inbound_id"
    assert_equal [1,1,1], [ArrivalLine.first.warehouse_id,ArrivalLine.first.dock_location_id,ArrivalLine.first.owner_id]
    refute_nil Arrival.first.arrived_at
    refute_nil Receipt.first.confirmed_at
    assert Shipment.all.all?(&:confirmed_at)
    assert_equal ReceiptLine.first.id,CustodyMovement.find_by!(move_type:"ACCEPT").receipt_line_id
  end

  def test_unique_active_revision
    @lab.run(3)
    i=Inspection.first
    attrs=i.attributes.merge("inspection_id"=>99999,"revision_no"=>2)
    assert_equal 1,i.revision_no
    assert_raises(ActiveRecord::RecordNotUnique){Inspection.create!(attrs)}
    i.update!(status:"VOID")
    assert_raises(ActiveRecord::RecordNotUnique){Inspection.create!(attrs.merge("revision_no"=>1))}
    assert_equal 2,Inspection.create!(attrs).revision_no
  end

  def test_cross_arrival_is_forbidden
    @lab.run(4)
    other=ArrivalLine.create!(ArrivalLine.first.attributes.merge("arrival_line_id"=>99999,"line_no"=>2))
    move=CustodyMovement.find_by!(move_type:"ACCEPT")
    assert_raises(ActiveRecord::InvalidForeignKey){move.update!(arrival_line_id:other.id)}
    assert_raises(ActiveRecord::StatementInvalid){move.reload.update!(receipt_line_id:nil)}
    assert_raises(ActiveRecord::InvalidForeignKey){ReceiptLine.first.update!(arrival_line_id:other.id)}
  end

  def test_empty_and_undated_legs
    @lab.run(10)
    assert_raises(ActiveRecord::StatementInvalid){StockLedger.where(commitment_id:nil).update_all(on_hand_delta:0)}
    assert_raises(ActiveRecord::StatementInvalid){StockLedger.where(slice_id:nil).update_all(commitment_recorded_at:nil)}
    assert_raises(ActiveRecord::InvalidForeignKey){StockLedger.where(slice_id:nil).update_all(commitment_id:99999)}
  end

  def test_null_slice_diagnostic
    @lab.run(11)
    assigned=StockCommitment.find_by!(commitment_stage:"ALLOCATED")
    executor=Executor.new
    event=WorkEvent.find_by!(event_type:"ALLOCATE")
    executor.instance_variable_set(:@event,event)
    executor.instance_variable_set(:@rights,true)
    error=assert_raises(Error) do
      executor.send(:apply_stock_change,event_id:event.id,leg_no:3,slice_id:nil,
        commitment_id:assigned.id,on_hand_delta:0,commitment_delta:1)
    end
    assert_equal "CLAIM_SLICE",error.message
    StockLedger.where(commitment_id:assigned.id).update_all(slice_id:nil)
    assert_match(/A7 check 4/,assert_raises(RuntimeError){@lab.compare_step(11)}.message)
  end
  def test_inbound_checks_detect_accepted_quantity_mismatch
    @lab.run(4)
    CustodyMovement.where(move_type:"ACCEPT").update_all(qty:89)
    assert_equal ["RECEIPT_BASIS"],@db.select_values("SELECT rule_code FROM v_inbound_errors")
  end
end
