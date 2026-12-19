# SV-07 V1.1 independent functional / concurrency tests (PG19, private instance). Reference impl = ref_v11.sql (SQL model, NOT the engine).
import psycopg, threading, time, sys
PORT=int(sys.argv[1]) if len(sys.argv)>1 else 55438
DB=sys.argv[2] if len(sys.argv)>2 else "prj001_sv07_r1"
HOST="127.0.0.1" if PORT!=5433 else "localhost"
DSN=f"host={HOST} port={PORT} user=postgres dbname={DB}"
def conn(): return psycopg.connect(DSN,autocommit=True)
c=conn()
def q(sql,*a): return c.execute(sql,a).fetchall()
def run(sql): c.execute(sql)
def tl(sql,ms=1500):
    x=conn(); x.execute("begin"); x.execute(f"set local lock_timeout='{ms}ms'"); t=time.time()
    try: x.execute(sql); r="NOT BLOCKED"
    except psycopg.errors.LockNotAvailable: r="BLOCKED"
    el=round(time.time()-t,2); x.execute("rollback"); x.close(); return r,el
def reset():
    run("""truncate stock_daily,stock_monthly,stock_discrepancy;
    delete from stock_ledger; delete from work_event; delete from command_receipt; delete from stock_hold; delete from stock_commitment; delete from outbound_line; delete from outbound_order;
    delete from be_period; delete from stock_slice; delete from stock_avail_ctrl; delete from location; delete from product; delete from warehouse;
    insert into warehouse values(1); insert into party values(1) on conflict do nothing; insert into product values(1);
    insert into location values(1,1,'STORAGE'),(2,1,'STAGING'),(3,1,'RECEIVING'),(4,1,'STORAGE'),(5,1,'STORAGE');
    insert into stock_avail_ctrl values(1,1,1,0);
    insert into be_period(business_day,status) select d::date,'OPEN' from generate_series(date '2028-02-01',date '2028-03-31',interval '1 day') d;
    insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,allocated_qty,first_business_day) values
     (1,1,1,1,1,'AVAILABLE',100,0,'2028-03-01'),(2,1,1,1,2,'AVAILABLE',50,0,'2028-03-01'),(5,1,1,1,5,'AVAILABLE',7,0,NULL);
    insert into command_receipt select i,'T','r'||i,'h' from generate_series(1,40) i;
    insert into stock_monthly(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision) values('2028-02-01',5,7,0,0,0,0,0,0,7,0,0,1);
    update be_period set status='CLOSED',day_verified_at=now(),day_rows=0,day_digest=decode('00000000000000000000000000000000','hex') where business_day between '2028-02-01' and '2028-02-29';
    update be_period set month_verified_at=now(),month_rows=1,month_digest=decode('00000000000000000000000000000000','hex') where business_day='2028-02-29';""")
def ev(i,t,d,legs):
    run(f"insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values({i},{i},'e{i}','h','{t}','{d}')")
    for n,(s,h) in enumerate(legs,1): run(f"insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta) values({i},{n},{s},{h})")
P=lambda *a: print(*a)
# ---- A. lock behaviour (F-01 / F-03)
reset(); a=conn(); a.execute("begin"); a.execute("insert into stock_daily select '2028-03-01',1,0,0,0,0,0,0,0,0,0,0,1")
P("A1 closer holds uncommitted stock_daily row of slice 1; engine-style FOR UPDATE on slice 1 ->",*tl("select 1 from stock_slice where slice_id=1 for update"))
a.execute("rollback"); a.close()
A=conn(); B=conn(); A.execute("begin"); B.execute("begin"); res={}
A.execute("insert into stock_daily select '2028-03-01',2,0,0,0,0,0,0,0,0,0,0,1"); B.execute("select 1 from stock_slice where slice_id=1 for update")
def ca():
    try: A.execute("insert into stock_daily select '2028-03-01',1,0,0,0,0,0,0,0,0,0,0,1"); res['A']='ok'
    except psycopg.Error as e: res['A']=e.sqlstate
def cb():
    time.sleep(.3)
    try: B.execute("select 1 from stock_slice where slice_id=2 for update"); res['B']='ok'
    except psycopg.Error as e: res['B']=e.sqlstate
t1=threading.Thread(target=ca); t2=threading.Thread(target=cb); t1.start(); t2.start(); t1.join(6); t2.join(6)
P("A2 reverse-order slice locking (V1.0 reproduced 40P01) ->",res)
for x in (A,B): x.execute("rollback")
gate=conn(); gate.execute("begin"); gate.execute("select 1 from be_period where business_day='2028-03-05' for update")
P("A3 closer holds only gate row D=03-05: command for D ->",*tl("select 1 from be_period where business_day='2028-03-05' for update"),"| command for D+1 ->",*tl("select 1 from be_period where business_day='2028-03-06' for update"),"| slice FOR UPDATE ->",*tl("select 1 from stock_slice where slice_id=1 for update"))
out={}
def waiter():
    w=conn(); w.execute("begin"); out['s']=w.execute("select status from be_period where business_day='2028-03-05' for update").fetchone()[0]; w.execute("rollback")
t=threading.Thread(target=waiter); t.start(); time.sleep(.5); gate.execute("update be_period set status='CLOSED' where business_day='2028-03-05'"); gate.execute("commit"); t.join(5)
P("A4 new command for D waiting behind closer sees status after commit ->",out,"(engine guard then rejects CLOSED)")
# ---- B. ties / single statement snapshot
reset(); ev(1,'RECEIPT','2028-03-01',[(1,100)]); ev(2,'RECEIPT','2028-03-01',[(2,50)])
run("update stock_slice set on_hand_qty=100 where slice_id=1")
P("B1 close D1 rows:",q("select sv07r.close_day('2028-03-01')")[0][0])
TIE="""with future as (select l.slice_id,sum(l.on_hand_delta) h,sum(l.commitment_delta) a from work_event e join stock_ledger l using(event_id) where e.effective_date>'2028-03-01' and l.slice_id is not null group by 1)
select count(*) from stock_daily d join stock_slice s using(slice_id) left join future f using(slice_id) where d.business_day='2028-03-01' and (d.closing_qty,d.allocated_qty)<>(s.on_hand_qty-coalesce(f.h,0),s.allocated_qty-coalesce(f.a,0))"""
def post_d1():
    time.sleep(.8); x=conn(); x.execute("begin")
    x.execute("insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values(10,10,'e10','h','RECEIPT','2028-03-02')")
    x.execute("insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta) values(10,1,1,30)"); x.execute("update stock_slice set on_hand_qty=on_hand_qty+30 where slice_id=1"); x.execute("commit")
th=threading.Thread(target=post_d1); th.start()
r=c.execute("with delay as materialized (select pg_sleep(2)), "+TIE[5:].replace("select count(*) from stock_daily d","select count(*) from delay, stock_daily d",1)).fetchone()[0]; th.join()
P("B2 D+1 receipt (+30) committed DURING the single-statement tie check -> mismatches:",r,"(0 expected; after the commit live=130, future=30 -> still 100)")
run("update stock_slice set on_hand_qty=100 where slice_id=1"); run("delete from stock_ledger where event_id=10"); run("delete from work_event where event_id=10")
def post_d1b():
    time.sleep(.8); x=conn(); x.execute("begin")
    x.execute("insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values(10,10,'e10','h','RECEIPT','2028-03-02')")
    x.execute("insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta) values(10,1,1,30)"); x.execute("update stock_slice set on_hand_qty=on_hand_qty+30 where slice_id=1"); x.execute("commit")
th=threading.Thread(target=post_d1b); th.start()
live=c.execute("select on_hand_qty from stock_slice where slice_id=1").fetchone()[0]; time.sleep(2); fut=c.execute("select coalesce(sum(on_hand_delta),0) from stock_ledger l join work_event e using(event_id) where e.effective_date>'2028-03-01' and slice_id=1").fetchone()[0]; th.join()
P("B3 NEGATIVE CONTROL two separate statements: live",live,"- later",fut,"=",live-fut,"vs closing 100 -> false alarm (shows why one statement is required)")
# ---- C. set checks (F-01 FK removal)
reset(); ev(1,'RECEIPT','2028-03-01',[(1,100)]); ev(2,'RECEIPT','2028-03-01',[(2,50)])
def tryc(label,sql,what):
    run("savepoint x") if False else None
    c.execute("begin")
    try:
        run(sql); 
        try: q(what); res="NOT DETECTED"
        except psycopg.Error as e: res="DETECTED: "+str(e).splitlines()[0][:80]
    except psycopg.Error as e: res="blocked at tamper: "+str(e).splitlines()[0][:80]
    c.execute("rollback"); P(label,"->",res)
c.execute("begin")
for d in range(1,32): run(f"select sv07r.close_day('2028-03-{d:02d}')")
run("insert into stock_daily select '2028-03-01',999,0,0,0,0,0,0,0,0,0,0,1")
try: q("select sv07r.close_month('2028-03-01')"); P("C1 orphan slice 999 row added to a CLOSED day (no FK) -> NOT DETECTED")
except psycopg.Error as e: P("C1 orphan slice 999 row added to a CLOSED day (no FK) -> month close:",str(e).splitlines()[0][:70])
c.execute("rollback")
# extra / missing slice in monthly: build full month, then tamper monthly set via direct SQL and re-run set check query 2
c.execute("begin")
for d in range(1,32): run(f"select sv07r.close_day('2028-03-{d:02d}')") if True else None
P("C2 month rows",q("select sv07r.close_month('2028-03-01')")[0][0])
CHK2="""with scope_keys as (select slice_id from stock_slice where first_business_day is null or first_business_day<='2028-03-31'), stored as (select slice_id from stock_monthly where business_ym='2028-03-01')
select count(*) from ((select slice_id from scope_keys except select slice_id from stored) union all (select slice_id from stored except select slice_id from scope_keys)) z"""
P("C2b set check on valid month:",q(CHK2)[0][0])
run("delete from stock_monthly where business_ym='2028-03-01' and slice_id=2"); P("C3 monthly missing slice 2 ->",q(CHK2)[0][0],"diff key")
run("insert into stock_monthly select '2028-03-01',777,0,0,0,0,0,0,0,0,0,0,1,now()") if False else run("insert into stock_monthly(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision) values('2028-03-01',777,0,0,0,0,0,0,0,0,0,0,1)")
P("C4 monthly extra orphan 777 + missing 2 ->",q(CHK2)[0][0],"diff keys")
c.execute("rollback")
# ---- D. new slice rules (D-8)
reset(); run("insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,first_business_day) values(6,1,1,1,4,'AVAILABLE',3,'2028-03-02')")
ev(1,'RECEIPT','2028-03-01',[(1,100)]); ev(2,'RECEIPT','2028-03-01',[(2,50)]); run("select sv07r.close_day('2028-03-01')")
ev(3,'RECEIPT','2028-03-02',[(6,3)]); P("D1 new slice created 03-02 gets opening 0:",q("select sv07r.close_day('2028-03-02')")[0][0],"row; opening",q("select opening_qty from stock_daily where slice_id=6")[0][0])
reset(); run("insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,first_business_day) values(7,1,1,1,4,'AVAILABLE',5,NULL)")
ev(1,'RECEIPT','2028-03-01',[(7,5)])
try: q("select sv07r.close_day('2028-03-01')")
except psycopg.Error as e: P("D2 migrated slice (NULL day) without prior-month row -> abort:",str(e).splitlines()[0][:80])
reset(); ev(1,'RECEIPT','2028-03-01',[(5,3)]); run("update stock_slice set on_hand_qty=10 where slice_id=5"); P("D3 migrated slice 5 with Feb row (7): close ->",q("select sv07r.close_day('2028-03-01')")[0][0],"opening",q("select opening_qty from stock_daily where slice_id=5")[0][0])
# ---- E. past immutable + current-day adjustment + idempotent re-run
reset(); ev(1,'RECEIPT','2028-03-01',[(1,100)]); ev(2,'RECEIPT','2028-03-01',[(2,50)]); q("select sv07r.close_day('2028-03-01')")
before=q("select sv07r.sums('stock_daily where business_day=''2028-03-01''')")[0][0]; st=q("select day_rows,day_digest from be_period where business_day='2028-03-01'")
P("E1 re-run close_day on CLOSED day -> returns existing rows without touching:",q("select sv07r.close_day('2028-03-01')")[0][0],"unchanged:",before==q("select sv07r.sums('stock_daily where business_day=''2028-03-01''')")[0][0] and st==q("select day_rows,day_digest from be_period where business_day='2028-03-01'"))
run("update stock_daily set receipt_qty=receipt_qty+1,closing_qty=closing_qty+1 where business_day='2028-03-01' and slice_id=1")
try: q("select sv07r.close_day('2028-03-01')")
except psycopg.Error as e: P("E2 re-run after tamper of CLOSED day ->",str(e).splitlines()[0])
run("update stock_daily set receipt_qty=receipt_qty-1,closing_qty=closing_qty-1 where business_day='2028-03-01' and slice_id=1")
for d in range(2,3): q("select sv07r.close_day('2028-03-02')")
ev(20,'ADJUST_IN','2028-03-03',[(1,3)]); run("update stock_slice set on_hand_qty=103 where slice_id=1")   # approved correction on current open day
q("select sv07r.close_day('2028-03-03')")
P("E3 correction on 03-03: D1/D2 closing slice1 =",q("select closing_qty from stock_daily where business_day='2028-03-01' and slice_id=1")[0][0],"; D3 opening/adjust_in/closing =",q("select opening_qty,adjust_in_qty,closing_qty from stock_daily where business_day='2028-03-03' and slice_id=1")[0])
try: run("insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values(21,21,'e20','h','ADJUST_IN','2028-03-03')")
except psycopg.Error as e: P("E4 resend same correction (source_key e20) ->",e.sqlstate,"(unique source_key => single application)")
# ---- F. fingerprint candidates
reset(); 
run("insert into be_period(business_day,status) values('2030-01-01','OPEN') on conflict do nothing")
run("insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,first_business_day) values(3,1,1,1,3,'AVAILABLE',0,'2028-03-01')")
ev(1,'RECEIPT','2028-03-01',[(1,10)]); ev(2,'RECEIPT','2028-03-01',[(2,20)]); ev(3,'RECEIPT','2028-03-01',[(3,30)]); run('update stock_slice set on_hand_qty=10 where slice_id=1'); run('update stock_slice set on_hand_qty=20 where slice_id=2'); run('update stock_slice set on_hand_qty=30 where slice_id=3'); q("select sv07r.close_day('2028-03-01')")
W="stock_daily where business_day='2028-03-01'"
def fp(): return (q("select sv07r.sums(%s)",W)[0][0], q("select h from sv07r.h16(%s)",W)[0][0].hex(), q("select sv07r.sha_ser(%s)",W)[0][0].hex())
base=fp()
def mut(label,sql):
    c.execute("begin"); run(sql); f=fp(); c.execute("rollback")
    P("F",label,"| sums:", "same" if f[0]==base[0] else "DIFF","| h16:","same" if f[1]==base[1] else "DIFF","| sha256:","same" if f[2]==base[2] else "DIFF")
mut("swap closing/receipt quantities between slice1 and slice2 (totals equal)","update stock_daily set receipt_qty=case slice_id when 1 then 20 when 2 then 10 else receipt_qty end,closing_qty=case slice_id when 1 then 20 when 2 then 10 else closing_qty end where business_day='2028-03-01' and slice_id in (1,2)")
mut("offset +1 on slice1 and -1 on slice2","update stock_daily set receipt_qty=receipt_qty+case slice_id when 1 then 1 else -1 end,closing_qty=closing_qty+case slice_id when 1 then 1 else -1 end where business_day='2028-03-01' and slice_id in (1,2)")
mut("single value change","update stock_daily set allocated_qty=0,hold_qty=1 where business_day='2028-03-01' and slice_id=3")
mut("row deleted + equal-sum row added (slice 3 key moved to 4)","update stock_daily set slice_id=4 where business_day='2028-03-01' and slice_id=3")
mut("revision changed","update stock_daily set revision=2 where business_day='2028-03-01' and slice_id=3")
# ---- G. discrepancy
reset(); run("insert into wms_user(user_id,issuer,subject,status,created_at) values(1,'T','a','ACTIVE',1) on conflict do nothing")
INS="insert into stock_discrepancy(scope,period_end,revision,rule_code,target,slice_id,expected_qty,actual_qty,evidence,last_run_id) values('DAY','2028-03-01',1,'R1','SLICE',1,1,2,'{\"a\":1}','%s')"
run(INS%"11111111-1111-1111-1111-111111111111")
UP="insert into stock_discrepancy(scope,period_end,revision,rule_code,target,slice_id,expected_qty,actual_qty,evidence,last_run_id) values('DAY','2028-03-01',1,'R1','SLICE',1,1,3,'{\"a\":2}','%s') on conflict (scope,period_end,rule_code,target,slice_id,commitment_id,warehouse_id,owner_id,product_id) where status='OPEN' do update set occurrence_count=stock_discrepancy.occurrence_count+1,last_seen_at=clock_timestamp(),last_run_id=excluded.last_run_id where stock_discrepancy.last_run_id<>excluded.last_run_id"
try:
    run(UP%"22222222-2222-2222-2222-222222222222"); run(UP%"22222222-2222-2222-2222-222222222222"); run(UP%"33333333-3333-3333-3333-333333333333")
    P("G1 new observation x2 same run id + 1 new run id -> occurrence_count:",q("select occurrence_count,evidence,expected_qty,actual_qty from stock_discrepancy")[0])
except psycopg.Error as e: P("G1 upsert failed",e.sqlstate,str(e)[:100])
P("G2 delayed resend of run id 22222222 (older) -> count after:",(run(UP%"22222222-2222-2222-2222-222222222222"),q("select occurrence_count from stock_discrepancy")[0][0])[1],"(last_run_id compares only the immediate predecessor => double count; engine-level idempotency needed, as the design states)")
for label,sql in [("G3 resolve without approver","update stock_discrepancy set status='RESOLVED',resolved_at=clock_timestamp(),approval_ref='x'"),
                  ("G4 resolve with approver id 99 not in wms_user","update stock_discrepancy set status='RESOLVED',resolved_at=clock_timestamp(),approval_ref='x',approved_by=99")]:
    try: run(sql); P(label,"-> ACCEPTED")
    except psycopg.Error as e: P(label,"->",e.sqlstate)
run("update stock_discrepancy set status='RESOLVED',resolved_at=clock_timestamp(),approval_ref='ok',approved_by=1")
try: run("update stock_discrepancy set evidence='{\"a\":999}'"); P("G5 edit evidence of RESOLVED row -> ACCEPTED by DDL (no trigger allowed: needs role/privilege separation: REVOKE UPDATE on resolved rows is not expressible; use column-level GRANT or app-only writer)")
except psycopg.Error as e: P("G5 ->",e.sqlstate)
run(INS%"44444444-4444-4444-4444-444444444444"); P("G6 after RESOLVED a new OPEN for same key allowed:",q("select count(*) from stock_discrepancy where status='OPEN'")[0][0])
# ---- H. unmapped / damage
reset(); ev(1,'RECEIPT','2028-03-01',[(1,100)]); run("update work_event set event_type='REVERSE' where event_id=1") if False else run("update work_event set event_type='SHIP_X' where event_id=1")
try: q("select sv07r.close_day('2028-03-01')")
except psycopg.Error as e: P("H1 unmapped event type ->",str(e).splitlines()[0])
print("DONE")
