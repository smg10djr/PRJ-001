import psycopg
DSN="host=127.0.0.1 port=55437 user=postgres dbname=prj001_sv07_review"
c=psycopg.connect(DSN,autocommit=True)
def q(sql,*a): return c.execute(sql,a).fetchall()
def run(sql): c.execute(sql)
c.execute("begin")
run("""
delete from stock_discrepancy; delete from stock_daily; delete from stock_monthly; delete from stock_ledger; delete from work_event; delete from command_receipt;
delete from stock_hold; delete from stock_commitment; delete from outbound_line; delete from outbound_order; delete from be_period; delete from stock_slice; delete from stock_avail_ctrl; delete from location; delete from product; delete from warehouse;
insert into warehouse values(1); insert into party values(1) on conflict do nothing; insert into product values(1);
insert into location values(1,1,'STORAGE'),(2,1,'STAGING'),(3,1,'RECEIVING'),(4,1,'STORAGE'),(5,1,'STORAGE');
insert into stock_avail_ctrl values(1,1,1,2);
insert into be_period(business_day,status) select d::date,'OPEN' from generate_series(date '2028-03-01',date '2028-03-31',interval '1 day') d;
-- Feb 2028 closed month with stamps (fixture) and one carried slice s5
insert into be_period(business_day,status) select d::date,'OPEN' from generate_series(date '2028-02-01',date '2028-02-29',interval '1 day') d;
insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,allocated_qty,first_business_day) values
 (1,1,1,1,1,'AVAILABLE',10,1,'2028-03-01'),(2,1,1,1,2,'AVAILABLE',1,1,'2028-03-01'),(3,1,1,1,3,'AVAILABLE',4,0,'2028-03-01'),(4,1,1,1,4,'AVAILABLE',3,0,'2028-03-02'),(5,1,1,1,5,'AVAILABLE',7,0,'2028-01-15');
insert into stock_monthly(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision) values('2028-02-01',5,7,0,0,0,0,0,0,7,0,0,1);
update be_period set status='CLOSED',day_verified_at=now(),day_rows=0,day_digest=sha256('f') where business_day between '2028-02-01' and '2028-02-29';
update be_period set month_verified_at=now(),month_rows=1,month_digest=sha256('m') where business_day='2028-02-29';
insert into outbound_order values(1,1,1,1,'o1','T',1,'OPEN'); insert into outbound_line values(1,1,1,1,1,1,10,0,0);
insert into stock_commitment values(1,1,1,1,1,null,'UNALLOCATED',2),(2,1,1,1,1,1,'ALLOCATED',1),(3,1,1,1,1,2,'PICKED',1);
insert into stock_hold values(1,1,3,'T',now());
insert into command_receipt select i,'T','r'||i,'h' from generate_series(1,12) i;
insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,hold_id,hold_qty_delta)
 select i,i,'e'||i,'h',t,d::date,h,hd from (values
 (1,'RECEIPT','2028-03-01',null,null),(2,'RECEIPT','2028-03-01',null,null),(3,'RESERVE','2028-03-01',null,null),(4,'ALLOCATE','2028-03-01',null,null),
 (5,'PICK','2028-03-01',null,null),(6,'PUTAWAY','2028-03-01',null,null),(7,'HOLD','2028-03-01',1,3),(8,'ADJUST_OUT','2028-03-01',null,null),
 (9,'RECEIPT','2028-03-02',null,null),(10,'ADJUST_OUT','2028-03-02',null,null),(11,'RELEASE_HOLD','2028-03-02',1,-3),(12,'RECEIPT','2028-03-02',null,null)) v(i,t,d,h,hd);
insert into stock_ledger(event_id,leg_no,slice_id,commitment_id,on_hand_delta,commitment_delta,reason_code,commitment_recorded_at) values
 (1,1,1,null,10,0,null,null),(2,1,3,null,6,0,null,null),(3,1,null,1,0,4,'R',now()),(4,1,null,1,0,-2,'R',now()),(4,2,1,2,0,2,'R',now()),
 (5,1,1,2,-1,-1,null,now()),(5,2,2,3,1,1,null,now()),(6,1,3,null,-2,0,null,null),(6,2,1,null,2,0,null,null),(8,1,1,null,-1,0,null,null),
 (9,1,2,null,5,0,null,null),(10,1,2,null,-5,0,null,null),(12,1,4,null,3,0,null,null);
""")
def show(label,rows): print(label); [print("   ",r) for r in rows]
print("D1 rows:",q("select sv07x.close_day('2028-03-01')"))
show("D1 daily:",q("select slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty from stock_daily where business_day='2028-03-01' order by 1"))
print("D2 rows:",q("select sv07x.close_day('2028-03-02')"))
show("D2 daily:",q("select slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty from stock_daily where business_day='2028-03-02' order by 1"))
# gap test: closing D5 before D3 must block
try: run("savepoint a"); q("select sv07x.close_day('2028-03-05')")
except psycopg.Error as e: print("close D5 before D3/D4 ->",str(e).splitlines()[0]); run("rollback to a")
for d in range(3,32): q("select sv07x.close_day(%s)", f"2028-03-{d:02d}")
print("empty days stamped: rows=0 for",q("select count(*) from be_period where business_day between '2028-03-03' and '2028-03-31' and day_rows=0")[0][0],"days")
print("month rows:",q("select sv07x.close_month('2028-03-01')"))
show("monthly:",q("select slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty from stock_monthly where business_ym='2028-03-01' order by 1"))
show("TIE monthly closing vs live stock_slice (expect 0 diffs):",q("""select m.slice_id,m.closing_qty,s.on_hand_qty,m.allocated_qty,s.allocated_qty,m.hold_qty,coalesce(h.q,0) from stock_monthly m join stock_slice s using(slice_id)
  left join (select slice_id,sum(hold_qty) q from stock_hold where released_at is null group by 1) h using(slice_id) where m.business_ym='2028-03-01'
  and (m.closing_qty<>s.on_hand_qty or m.allocated_qty<>s.allocated_qty or m.hold_qty<>coalesce(h.q,0))"""))
show("independent ledger recompute vs monthly flows (expect 0 diffs):",q("""with x as (select l.slice_id,sum(l.on_hand_delta) net from stock_ledger l join work_event e using(event_id) where e.effective_date between '2028-03-01' and '2028-03-31' and l.slice_id is not null group by 1)
 select m.slice_id from stock_monthly m left join x using(slice_id) where m.business_ym='2028-03-01' and m.closing_qty<>m.opening_qty+coalesce(x.net,0)"""))
# tamper tests on the closed state
def tamper(label,sql,expect):
    run("savepoint t")
    try:
        run(sql)
        try: q("select sv07x.close_month('2028-03-01')"); res="NOT DETECTED (month close succeeded)"
        except psycopg.Error as e: res="DETECTED: "+str(e).splitlines()[0]
    except psycopg.Error as e: res="blocked at tamper: "+str(e).splitlines()[0]
    run("rollback to t"); print(f"{label}\n    -> {res}   [expected {expect}]")
tamper("T-a delete one daily row of D1","delete from stock_daily where business_day='2028-03-01' and slice_id=2","DETECTED")
tamper("T-b offsetting edit inside daily row (receipt+1, closing+1; CHECK still holds)","update stock_daily set receipt_qty=receipt_qty+1,closing_qty=closing_qty+1 where business_day='2028-03-01' and slice_id=3","DETECTED by digest")
tamper("T-c edit daily row AND stamp rows/digest consistently (privileged actor)","update stock_daily set receipt_qty=receipt_qty+1,closing_qty=closing_qty+1 where business_day='2028-03-01' and slice_id=3; update be_period set day_digest=(select h from sv07x.fp('DAY','2028-03-01',day_rev,'stock_daily where business_day=''2028-03-01''')) where business_day='2028-03-01'","NOT detectable by digest")
tamper("T-d ledger tamper after close: leg +1 and offsetting leg -1 on same event (daily untouched)","update stock_ledger set on_hand_delta=on_hand_delta+1 where event_id=6 and leg_no=2; update stock_ledger set on_hand_delta=on_hand_delta-1 where event_id=6 and leg_no=1","NOT detected by month close (needs ledger recompute/event fingerprint)")
tamper("T-e revision mismatch on a row (rev 99)","update stock_daily set revision=99 where business_day='2028-03-01' and slice_id=1","DETECTED")
tamper("T-f day stamp cleared on D10","update be_period set day_verified_at=null,day_rows=null,day_digest=null where business_day='2028-03-10'","DETECTED")
# retro correction: second version of same (day,slice) impossible
run("savepoint r")
try: run("insert into stock_daily select business_day,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,2,now() from stock_daily where business_day='2028-03-01' and slice_id=1"); print("retro: two versions stored")
except psycopg.Error as e: print("retro-correction keep old+new version in same PK ->",e.sqlstate,"(23505 => old version lost on rewrite)")
run("rollback to r")
# new-slice-without-first_business_day-in-month  & missing opening
run("savepoint n")
run("insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,first_business_day) values(6,1,1,1,1,'DAMAGED',0,'2028-01-20')")
run("insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values(13,1,'e13','h','RECEIPT','2028-03-02')")
run("insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta) values(13,1,6,1)")
run("update be_period set status='OPEN',day_verified_at=null,day_rows=null,day_digest=null where business_day='2028-03-02'")
try: q("select sv07x.close_day('2028-03-02')")
except psycopg.Error as e: print("old slice (first day Jan) w/o Feb monthly row and w/o Mar daily -> close aborts:",str(e).splitlines()[0][:90])
run("rollback to n")
# unmapped event type
run("savepoint u")
run("insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values(14,1,'e14','h','REVERSE','2028-03-02')") if False else None
run("update work_event set event_type='SHIP_X' where event_id=9")
run("update be_period set status='OPEN',day_verified_at=null,day_rows=null,day_digest=null where business_day='2028-03-02'")
try: q("select sv07x.close_day('2028-03-02')")
except psycopg.Error as e: print("unmapped event type -> abort:",str(e).splitlines()[0])
run("rollback to u")
c.execute("rollback")
print("(whole scenario rolled back)")
