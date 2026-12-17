require "minitest/autorun"
require_relative "verify"

class DailyIntegrityTest < Minitest::Test
  include DailyReconcile
  include BusinessEngine
  include FullSetup
  D1=DailyAudit::D1
  D2=DailyAudit::D2
  D3="2026-12-16"
  AT="2026-12-15 23:59:59"

  def setup
    fixture=DailyAudit.new
    fixture.setup_ex007
    @db=ActiveRecord::Base.connection
    @move=WorkEvent.find_by!(event_type:"PUTAWAY",source_key:"WMS:E02").id
  end

  def teardown
    refresh_models
  end

  def finish_day
    BePeriod.where(business_day:D2).update_all(status:"CLOSED")
  end

  def edit_pair
    @db.execute("UPDATE stock_ledger SET on_hand_delta=CASE slice_id WHEN 1 THEN -61 ELSE 61 END WHERE event_id=#{@move}")
  end

  def test_r1_balanced_rewrite_blocks_next_close
    edit_pair
    result=reconcile(D2,D1)
    assert_equal ["BASELINE_STALE",D1,["LEDGER_CHANGED"]],result.values_at(:status,:invalid_from,:reasons)
    assert_empty result[:findings]
    finish_day
    assert_match(/UNVERIFIED/,assert_raises(RuntimeError){close_day(D2,AT)}.message)
    assert_equal 1,@db.select_value("SELECT COUNT(*) FROM lab_close")
  end

  def test_r2_future_events
    %w[lab_close_slice lab_close_commit lab_close].each{|t| @db.execute("DELETE FROM #{t}")}
    assert_equal "LATER_EVENTS",assert_raises(RuntimeError){close_day(D1,DailyAudit::CLOSED_AT,initial:true)}.message
    assert_equal 0,@db.select_value("SELECT COUNT(*) FROM lab_close_slice")
  end

  def test_r3_retry_and_conflict
    @db.execute("UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=2")
    before=stock_digest
    result=audit_and_register(D2,D1,AT,request_key:"R3")
    assert_equal "MISMATCH",result[:status]
    assert_equal :replayed,register(D2,result,"2026-12-16 01:00:00",request_key:"R3")
    assert_equal 1,@db.select_value("SELECT COUNT(*) FROM lab_discrepancy")
    assert_equal 1,@db.select_value("SELECT COUNT(*) FROM lab_audit_run")
    assert_equal before,stock_digest
    @db.execute("UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=2")
    assert_equal "REQUEST_CONFLICT",assert_raises(RuntimeError){audit_and_register(D2,D1,AT,request_key:"R3")}.message
  end

  def test_r4_status_without_findings
    @db.execute("UPDATE stock_ledger SET on_hand_delta=61 WHERE event_id=#{@move} AND slice_id=2")
    audit_and_register(D2,D1,AT,request_key:"R4a")
    @db.execute("DELETE FROM lab_close")
    audit_and_register(D2,D1,AT,request_key:"R4b")
    assert_equal [["BASELINE_STALE",D1,0],["CLOSE_MISSING",nil,0]],
      @db.select_rows("SELECT status,invalid_from,finding_count FROM lab_audit_run ORDER BY request_key")
    assert_equal 0,@db.select_value("SELECT COUNT(*) FROM lab_discrepancy")
  end

  def test_r5_older_history
    finish_day
    close_day(D2,AT)
    assert_equal "OK",reconcile(D3,D2)[:status]
    edit_pair
    assert_equal ["BASELINE_STALE",D1],reconcile(D3,D2).values_at(:status,:invalid_from)
  end

  def test_r6_zero_row_with_no_history
    boot_lab
    install_lab_tables
    BePeriod.create!(business_day:D1,status:"CLOSED")
    close_day(D1,DailyAudit::CLOSED_AT,initial:true)
    @db.execute("DELETE FROM lab_close_slice WHERE slice_id=1")
    assert_equal ["BASELINE_STALE",["DETAIL_CHANGED"]],reconcile(D2,D1).values_at(:status,:reasons)
    @db.execute("INSERT INTO lab_close_slice VALUES ('#{D1}',999,0)")
    assert_equal "BASELINE_STALE",reconcile(D2,D1,scope: :changed)[:status]
  end

  def test_lost_header_cannot_restart_the_chain
    finish_day
    @db.execute("DELETE FROM lab_close")
    assert_equal "CLOSE_MISSING",assert_raises(RuntimeError){close_day(D2,AT)}.message
    assert_equal "ALREADY_INITIALIZED",assert_raises(RuntimeError){close_day(D2,AT,initial:true)}.message
  end

  def test_period_and_close_rollback
    assert_equal "PERIOD_NOT_CLOSED",assert_raises(RuntimeError){close_day(D2,AT)}.message
    finish_day
    # Pre-existing detail forces a constraint error after the slice insert.
    @db.execute("INSERT INTO lab_close_commit SELECT '#{D2}',commitment_id,0 FROM stock_commitment LIMIT 1")
    assert_raises(ActiveRecord::RecordNotUnique){close_day(D2,AT)}
    assert_equal 0,@db.select_value("SELECT COUNT(*) FROM lab_close_slice WHERE business_day='#{D2}'")
    assert_equal 1,@db.select_value("SELECT COUNT(*) FROM lab_close")
  end

  def test_register_rollback_on_invalid_detail
    result=reconcile(D2,D1)
    result[:findings]=[["SLICE",1,"MISMATCH",0,0,0,1],["SLICE",2,nil,0,0,0,1]]
    assert_raises(ActiveRecord::NotNullViolation){register(D2,result,AT,request_key:"rollback")}
    %w[lab_audit_run lab_discrepancy].each{|t| assert_equal 0,@db.select_value("SELECT COUNT(*) FROM #{t}")}
  end
end
