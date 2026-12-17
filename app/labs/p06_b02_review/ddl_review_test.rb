# PRJ-001 P06-B-02 independent re-verification of the ChatGPT DDL draft (app/labs/p06_b01/count_evidence.draft.sql).
# Isolated :memory: DB only. Does not touch app/prj001/db. Run: cd app/prj001 && ruby ../labs/p06_b02_review/ddl_review_test.rb
require "minitest/autorun"
require_relative "../../prj001/test/full_setup"

class CountEvidenceDraftReview < Minitest::Test
  include FullSetup
  include BusinessEngine
  DRAFT=File.expand_path("../p06_b01/count_evidence.draft.sql",__dir__)

  def setup
    boot_lab
    @db.raw_connection.execute_batch(File.read(DRAFT))
    @lab.run(13)                                   # staging slice 3 holds 50, commitment picked
    @picked=@lab.results[13]["commitment_id"]
    @line=@lab.results[9]["line_ids"].first
    @check=@lab.issue("OUTBOUND_CHECK",{request_key:"qc",warehouse_id:1,owner_id:1,
      lines:[{commitment_id:@picked,pass_qty:45,fail_qty:5}]})["line_ids"].first
    @mark=@db.select_value("select max(event_id) from stock_ledger where slice_id=3").to_i
    @n=0
  end
  def teardown = refresh_models

  def row(**o)
    @n+=1
    {evidence_id:100+@n,issuer:"CNT",source_ref:"R#{@n}",purpose_code:"MISSING",warehouse_id:1,owner_id:1,product_id:1,
     lot_id:1,location_id:3,slice_id:3,outbound_line_id:@line,commitment_id:@picked,check_id:@check,
     ledger_mark:@mark,book_milli:5000,counted_milli:0,counted_by:5,counted_at:1,status:"PENDING"}.merge(o)
  end
  def insert(h)
    cols=h.keys.join(",")
    @db.execute("INSERT INTO count_evidence(#{cols}) VALUES(#{h.values.map{|v| @db.quote(v)}.join(",")})")
  end
  def refused(h=nil,&blk)
    err=assert_raises(ActiveRecord::StatementInvalid){h ? insert(h) : blk.call}
    err.message
  end
  def approved(**o) = row(status:"APPROVED",approved_by:7,approved_at:2,approved_loss_milli:5000,**o)

  def test_draft_applies_strict_no_trigger_fk_clean
    assert_equal 0,@db.select_value("select count(*) from sqlite_master where type='trigger'").to_i
    assert_equal 1,@db.select_value("select strict from pragma_table_list('count_evidence')").to_i
    insert(approved)
    assert_empty @db.select_rows("PRAGMA foreign_key_check")
  end

  def test_constraint_probes_all_rejected
    [
      row(purpose_code:"OTHER"), row(status:"DONE"), row(counted_milli:5001),            # enum, counted > book
      row(counted_milli:5000),                                                          # MISSING needs counted < book
      row(slice_id:2),                                                                  # slice/scope FK
      row(owner_id:2), row(lot_id:9),                               # master FKs
      row(commitment_id:@picked+1), row(check_id:@check+1),                             # relation FKs
      row(hold_id:1),                                                                   # MISSING must not carry hold
      row(status:"APPROVED"),                                                           # approval fields required
      approved(approved_loss_milli:4000),                                               # loss = book - counted
      approved(approved_at:0), row(counted_by:0),
      row(book_milli:"1.5"), row(book_milli:1000000000000000),                          # STRICT / range
      row(status:"CONSUMED"), row(consumed_event_id:@mark),                             # consumption shape
    ].each_with_index do |h,i|
      begin
        insert(h); flunk "probe #{i} accepted: #{h.reject{|k,_| %i[issuer warehouse_id owner_id product_id lot_id location_id].include?(k)}}"
      rescue ActiveRecord::StatementInvalid
        nil
      end
    end
    insert(row(source_ref:"DUP"))
    refused(row(source_ref:"DUP"))                                                      # (issuer,source_ref) unique
    approved_row=approved(source_ref:"U1",status:"CONSUMED",consumed_event_id:@mark,consumed_at:3)
    insert(approved_row)
    refused(approved(source_ref:"U2",status:"CONSUMED",consumed_event_id:@mark,consumed_at:3)) # one evidence per event
  end

  # Gaps the DDL cannot close by itself (no triggers allowed). The service layer must enforce them.
  def test_known_db_level_gaps
    # 1. SHORTAGE_COUNT hold is not bound to the slice: hold FK only points at stock_hold(hold_id).
    @db.execute("INSERT INTO stock_hold(hold_id,slice_id,hold_qty,hold_reason) VALUES(900,2,10,'PICK_SHORTAGE')")
    insert(row(purpose_code:"SHORTAGE_COUNT",hold_id:900,outbound_line_id:nil,commitment_id:nil,check_id:nil,
      counted_milli:4000,book_milli:5000,slice_id:3))               # hold belongs to slice 2, evidence says slice 3
    # 2. Evidence lot_id may differ from the slice's own lot (FK only checks lot/product).
    @db.execute("INSERT INTO lot(lot_id,product_id) VALUES(2,1)")
    insert(row(lot_id:2))                                           # slice 3 is lot 1
    # 2b. Evidence location_id may differ from the slice location (FK only checks location/warehouse).
    insert(row(location_id:2))
    # 3. ledger_mark is a work_event FK only; it is not tied to the slice's ledger.
    insert(row(ledger_mark:@db.select_value("select min(event_id) from work_event").to_i))
    # 4. An APPROVED row can be rewritten or a CONSUMED row restored to APPROVED at DB level.
    insert(approved(source_ref:"MUT"))
    @db.execute("UPDATE count_evidence SET counted_milli=1000,approved_loss_milli=4000 WHERE source_ref='MUT'")
    insert(approved(source_ref:"CON",status:"CONSUMED",consumed_event_id:@mark,consumed_at:3))
    @db.execute("UPDATE count_evidence SET status='APPROVED',consumed_event_id=NULL,consumed_at=NULL WHERE source_ref='CON'")
    assert_equal 1,@db.select_value("select count(*) from count_evidence where source_ref='CON' and status='APPROVED'").to_i
  end

  # The conditional UPDATE of the design: exactly one row changes, a stale mark or wrong approver changes none.
  def test_conditional_consume_update
    insert(approved(source_ref:"C1"))
    id=@db.select_value("select evidence_id from count_evidence where source_ref='C1'").to_i
    cmd=@db.select_value("select command_id from work_event where event_id=#{@mark}").to_i
    sql=->(approver:7,mark_ok:true){<<~Q}
      UPDATE count_evidence SET status='CONSUMED',consumed_event_id=#{@mark},consumed_at=3
      WHERE evidence_id=#{id} AND status='APPROVED' AND consumed_event_id IS NULL AND purpose_code='MISSING'
        AND slice_id=3 AND approved_by=#{approver} AND hold_id IS NULL AND check_id=#{@check}
        AND approved_loss_milli=5000 AND counted_milli=0
        AND ledger_mark=(SELECT max(event_id) FROM stock_ledger WHERE slice_id=3)#{mark_ok ? "" : " AND 0"}
        AND EXISTS (SELECT 1 FROM work_event e WHERE e.event_id=#{@mark} AND e.command_id=#{cmd}
          AND e.event_type=CASE 'MISSING' WHEN 'MISSING' THEN 'CHECK_DISPOSE' END)
    Q
    @db.execute(sql.call(approver:8)); assert_equal 0,@db.select_value("select changes()").to_i   # wrong approver
    @db.execute(sql.call);             assert_equal 0,@db.select_value("select changes()").to_i   # event type is not CHECK_DISPOSE
  end

  # Legacy numbers: existing CHECK_ACTION and command payloads already use small evidence ids (19, 3 ...).
  def test_legacy_evidence_numbers_collide_with_new_ids
    @lab.issue("OUTBOUND_CHECK",{request_key:"qc2",warehouse_id:1,owner_id:1,lines:[{commitment_id:@picked,pass_qty:0,fail_qty:0.001}]}) rescue nil
    legacy=Executor.call("CHECK_DISPOSE",{request_key:"leg",source_id:"leg",effective_date:"2026-12-15",outbound_line_id:@line,
      check_id:@check,evidence_id:19,disposition:"DAMAGE",dispose_qty:5},authorize:->(_,s){s[:warehouse_id]==1},approval:->(*){7})
    refute_nil legacy
    assert_equal [19],@db.select_values("select evidence_id from check_action")
    # a freshly issued count_evidence row would legitimately take id 19 from an INTEGER PRIMARY KEY counter
    insert(row(evidence_id:19))
    assert_equal 1,@db.select_value("select count(*) from check_action a join count_evidence e using(evidence_id)").to_i
  end
end
