# Independent counter-example tests (each case runs in its own rolled-back transaction)
import psycopg, sys
DSN="host=127.0.0.1 port=55437 user=postgres dbname=prj001_sv07_review"
c=psycopg.connect(DSN,autocommit=True)
SETUP="""
insert into warehouse values(1) on conflict do nothing; insert into party values(1),(2) on conflict do nothing; insert into product values(1) on conflict do nothing;
insert into location values(1,1,'STORAGE'),(2,1,'STAGING') on conflict do nothing;
insert into stock_avail_ctrl values(1,1,1,0),(1,2,1,0) on conflict do nothing;
insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,first_business_day)
 values(1,1,1,1,1,'AVAILABLE',12,'2028-01-15'),(2,1,1,1,2,'AVAILABLE',0,'2028-02-10');
insert into be_period(business_day,status) select date '2028-02-01'+i,'OPEN' from generate_series(0,28)i;
insert into be_period(business_day,status) select date '2028-01-01'+i,'OPEN' from generate_series(0,30)i;
"""
D="insert into stock_daily(business_day,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision) values "
M="insert into stock_monthly(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision) values "
cases=[
("CE01 engine-style slice INSERT without first_business_day (business_engine.rb:339)",
 "insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty,allocated_qty) values(9,1,1,1,1,null,'AVAILABLE',0,0)", "REJECT 23502 expected (breaks A7 engine)"),
("CE02 daily row for a day that is still OPEN",
 D+"('2028-02-10',1,12,0,0,0,0,0,0,12,0,0,1)", "ACCEPT? (no state guard)"),
("CE03 daily row with revision != be_period.day_rev",
 D+"('2028-02-10',1,12,0,0,0,0,0,0,12,0,0,99)", "ACCEPT? (revision unbound)"),
("CE04 daily row for slice before its first_business_day (slice 2 first=2028-02-10, day 02-05)",
 D+"('2028-02-05',2,0,0,0,0,0,0,0,0,0,0,1)", "ACCEPT? (no cross-table check)"),
("CE05 hold_qty > closing_qty and allocated+hold > closing",
 D+"('2028-02-10',1,12,0,0,0,0,0,0,12,10,10,1)", "ACCEPT? (hold/alloc overlap)"),
("CE06 hold_qty far above closing",
 D+"('2028-02-10',1,12,0,0,0,0,0,0,12,0,500,1)", "ACCEPT?"),
("CE07 Infinity quantity",
 D+"('2028-02-10',1,'Infinity',0,0,0,0,0,0,'Infinity',0,0,1)", "REJECT expected"),
("CE08 monthly opening unrelated to previous month closing (continuity)",
 "select 1 where false", "n/a"),
("CE09 monthly row w/o any be_period month-end stamp + month not closed",
 M+"('2028-02-01',1,0,5,0,0,0,0,0,5,0,0,1)", "ACCEPT? (no stamp requirement)"),
("CE10 monthly row for Jan using slice created in Feb (first_business_day 2028-02-10)",
 M+"('2028-01-01',2,0,0,0,0,0,0,0,0,0,0,1)", "ACCEPT? (month membership not checked)"),
("CE11 reopen CLOSED day with stamps still set -> status OPEN",
 "update be_period set status='CLOSED',day_verified_at=now(),day_rows=0,day_digest=sha256('x') where business_day='2028-02-10'; update be_period set status='OPEN' where business_day='2028-02-10'", "REJECT 23514 expected"),
("CE12 day_rows claims 5 while stock_daily has 0 rows (stamp not tied to content)",
 "update be_period set status='CLOSED',day_verified_at=now(),day_rows=5,day_digest=sha256('x') where business_day='2028-02-10'", "ACCEPT? (DB can't verify)"),
("CE13 stamp month on a non-month-end day with CLOSED",
 "update be_period set status='CLOSED',day_verified_at=now(),day_rows=0,day_digest=sha256('x'),month_verified_at=now(),month_rows=0,month_digest=sha256('x') where business_day='2028-02-10'", "REJECT 23514 expected"),
("CE14 delete be_period row that daily/monthly rows reference",
 D+"('2028-02-10',1,12,0,0,0,0,0,0,12,0,0,1); delete from be_period where business_day='2028-02-10'", "REJECT 23503 expected"),
("CE15 delete stock_slice that has daily rows",
 D+"('2028-02-10',1,12,0,0,0,0,0,0,12,0,0,1); delete from stock_slice where slice_id=1", "REJECT 23503 expected"),
("CE16 TRUNCATE stock_daily as owner (no guard, no FK from other tables)",
 D+"('2028-02-10',1,12,0,0,0,0,0,0,12,0,0,1); truncate stock_daily", "ACCEPT? (no tamper guard)"),
("CE17 discrepancy OPEN dup w/ different revision & evidence",
 "insert into stock_discrepancy(scope,period_end,revision,rule_code,target,slice_id,expected_qty,actual_qty,evidence) values('DAY','2028-02-10',1,'R1','SLICE',1,1,2,'{\"a\":1}'); insert into stock_discrepancy(scope,period_end,revision,rule_code,target,slice_id,expected_qty,actual_qty,evidence) values('DAY','2028-02-10',2,'R1','SLICE',1,1,3,'{\"a\":2}')", "REJECT 23505 (blocks new observation)"),
("CE18 discrepancy PERIOD target for a day not in be_period",
 "insert into stock_discrepancy(scope,period_end,revision,rule_code,target,evidence) values('DAY','2030-01-01',1,'PERIOD_MISSING','PERIOD','{\"day\":\"2030-01-01\"}')", "ACCEPT expected"),
("CE19 discrepancy resolved w/o correction event, any approval text",
 "insert into stock_discrepancy(scope,period_end,revision,rule_code,target,slice_id,expected_qty,actual_qty,evidence) values('DAY','2028-02-10',1,'R1','SLICE',1,1,2,'{\"a\":1}'); update stock_discrepancy set status='RESOLVED',approval_ref=' x',resolved_at=clock_timestamp()", "ACCEPT? (no approver identity)"),
("CE20 discrepancy RESOLVED row edited afterwards (evidence overwritten)",
 "insert into stock_discrepancy(scope,period_end,revision,rule_code,target,slice_id,expected_qty,actual_qty,evidence) values('DAY','2028-02-10',1,'R1','SLICE',1,1,2,'{\"a\":1}'); update stock_discrepancy set evidence='{\"a\":999}'", "ACCEPT? (evidence mutable)"),
("CE21 month_end FK: monthly for Feb when be_period lacks 2028-02-29",
 "delete from be_period where business_day='2028-02-29'; "+M+"('2028-02-01',1,0,5,0,0,0,0,0,5,0,0,1)", "REJECT 23503 expected"),
("CE22 NUMERIC(18,3) overflow on monthly sum",
 M+"('2028-02-01',1,0,999999999999999.999,0,0,0,0,0,999999999999999.999,0,0,1)", "ACCEPT at limit"),
]
for name,sql,exp in cases:
    if sql.startswith("select 1 where false"): continue
    c.execute("begin")
    try:
        c.execute(SETUP)
        res="ACCEPT"
        try:
            for st in [s for s in sql.split("; ") if s.strip()]:
                c.execute(st)
        except psycopg.Error as e:
            res="REJECT "+(e.sqlstate or "?")+" "+str(e).splitlines()[0][:70]
        print(f"{name}\n    -> {res}   [expect: {exp}]")
    finally:
        c.execute("rollback")
