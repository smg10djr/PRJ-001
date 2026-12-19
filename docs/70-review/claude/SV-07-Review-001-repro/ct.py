# Independent concurrency tests on the proposed DDL (A7 schema, PostgreSQL 18.1 private cluster)
import psycopg, threading, time, sys
DSN="host=127.0.0.1 port=55437 user=postgres dbname=prj001_sv07_review"
def conn(): return psycopg.connect(DSN,autocommit=True)
def fixture():
    c=conn()
    c.execute("""truncate stock_discrepancy,stock_daily,stock_monthly cascade;
delete from be_period; delete from stock_slice; delete from stock_avail_ctrl; delete from location; delete from product; delete from warehouse;""")
    c.execute("""insert into warehouse values(1); insert into product values(1);
insert into location values(1,1,'STORAGE'),(2,1,'STAGING');
insert into party values(1) on conflict do nothing; insert into stock_avail_ctrl values(1,1,1,0);
insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,stock_status,on_hand_qty,first_business_day)
 values(1,1,1,1,1,'AVAILABLE',12,'2028-01-15'),(2,1,1,1,2,'AVAILABLE',5,'2028-01-15');
insert into be_period(business_day,status) values('2028-02-10','OPEN'),('2028-02-11','OPEN');""")
    c.close()
D="insert into stock_daily(business_day,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision) values ('2028-02-10',%d,0,0,0,0,0,0,0,0,0,0,1)"
def timed_lock(sql,ms=1500):
    c=conn(); c.execute("begin"); c.execute(f"set local lock_timeout='{ms}ms'")
    t=time.time()
    try: c.execute(sql); r="NOT BLOCKED"
    except psycopg.errors.LockNotAvailable: r="BLOCKED (lock_timeout)"
    el=time.time()-t; c.execute("rollback"); c.close(); return r,round(el,2)
fixture()
# CT1
a=conn(); a.execute("begin"); a.execute(D%1)
print("CT1 closer INSERT stock_daily(slice 1) uncommitted; other session:")
for lab,sql in [("engine StockSlice.lock = FOR UPDATE","select 1 from stock_slice where slice_id=1 for update"),
                ("FOR NO KEY UPDATE","select 1 from stock_slice where slice_id=1 for no key update"),
                ("UPDATE on_hand_qty (engine STALE_BALANCE update)","update stock_slice set on_hand_qty=on_hand_qty+1 where slice_id=1"),
                ("FOR UPDATE other slice 2","select 1 from stock_slice where slice_id=2 for update")]:
    print("   ",lab,"->",*timed_lock(sql))
a.execute("rollback"); a.close()
# CT2 deadlock cycle
fixture()
res={}
A=conn(); B=conn()
A.execute("begin"); B.execute("begin"); A.execute("set local deadlock_timeout='1s'")
A.execute(D%2)                                        # closer: KEY SHARE on slice 2
B.execute("select 1 from stock_slice where slice_id=1 for update")   # command locks slice 1
def closer():
    try: A.execute(D%1); res['A']='ok'                # closer needs slice 1 -> waits for command
    except psycopg.Error as e: res['A']=e.sqlstate
def command():
    time.sleep(0.3)
    try: B.execute("select 1 from stock_slice where slice_id=2 for update"); res['B']='ok'   # command needs slice 2 (ascending id order) -> waits for closer
    except psycopg.Error as e: res['B']=e.sqlstate
ta=threading.Thread(target=closer); tb=threading.Thread(target=command); ta.start(); tb.start(); ta.join(8); tb.join(8)
print("CT2 closer inserts daily rows slice 2 then 1; engine locks slices 1 then 2 (ascending) ->",res,"(40P01 = deadlock)")
for x in (A,B):
    try: x.execute("rollback")
    except Exception: pass
# CT3 be_period lock modes
fixture()
cmd=conn(); cmd.execute("begin"); cmd.execute("select 1 from be_period where business_day='2028-02-11' for update")  # engine ensure_open_period!
r=timed_lock("lock table be_period in share row exclusive mode")
print("CT3a closer LOCK TABLE be_period SHARE ROW EXCLUSIVE while a command holds row FOR UPDATE ->",*r)
cmd.execute("rollback")
clo=conn(); clo.execute("begin"); clo.execute("lock table be_period in share row exclusive mode")
print("CT3b registrar INSERT be_period while closer holds SHARE ROW EXCLUSIVE ->",*timed_lock("insert into be_period(business_day,status) values('2028-02-12','OPEN')"))
print("CT3c command ensure_open_period! FOR UPDATE while closer holds SHARE ROW EXCLUSIVE only ->",*timed_lock("select 1 from be_period where business_day='2028-02-11' for update"))
clo.execute("select 1 from be_period where business_day='2028-02-10' for update")
print("CT3d command for D (closer holds row D FOR UPDATE) ->",*timed_lock("select 1 from be_period where business_day='2028-02-10' for update"))
print("CT3e command for D+1 while closer holds only row D ->",*timed_lock("select 1 from be_period where business_day='2028-02-11' for update"))
clo.execute("select 1 from be_period where business_day='2028-02-11' for update")
print("CT3f command for D+1 when closer ALSO locks D+1 ('관련 기간 행') ->",*timed_lock("select 1 from be_period where business_day='2028-02-11' for update"))
print("CT3g plain SELECT status of D+1 (reader) ->",*timed_lock("select status from be_period where business_day='2028-02-11'"))
clo.execute("rollback")
# CT4 command waiting on closing day then sees CLOSED
fixture()
clo=conn(); clo.execute("begin"); clo.execute("select 1 from be_period where business_day='2028-02-10' for update")
out={}
def waiter():
    c=conn(); c.execute("begin")
    r=c.execute("select status from be_period where business_day='2028-02-10' for update").fetchone(); out['status']=r[0]; c.execute("rollback")
t=threading.Thread(target=waiter); t.start(); time.sleep(0.5)
clo.execute("update be_period set status='CLOSED' where business_day='2028-02-10'"); clo.execute("commit"); t.join(5)
print("CT4 command waiting on row D sees status after closer commit ->",out,"(expect CLOSED => engine guard rejects)")
# CT5 month close SHARE on stock_daily vs day close insert of next month
fixture()
m=conn(); m.execute("begin"); m.execute("lock table stock_daily in share mode")
print("CT5 month closer SHARE on stock_daily; next day-close INSERT ->",*timed_lock(D%1))
print("CT5b month closer SHARE on stock_daily; reader SELECT ->",*timed_lock("select count(*) from stock_daily"))
m.execute("rollback")
