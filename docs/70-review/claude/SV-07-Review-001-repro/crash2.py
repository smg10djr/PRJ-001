import psycopg
DSN="host=127.0.0.1 port=55437 user=postgres dbname=prj001_sv07_review"
c2=psycopg.connect(DSN,autocommit=True)
r=c2.execute("select status,day_verified_at,day_rows from be_period where business_day='2028-04-01'").fetchone()
n=c2.execute("select count(*) from stock_daily").fetchone()[0]
print("after crash recovery (immediate stop, open uncommitted close tx): be_period =",r,"| stock_daily rows =",n)
t2=psycopg.connect(DSN,autocommit=False)
t2.execute("select 1 from be_period where business_day='2028-04-01' for update")
t2.execute("insert into stock_daily select '2028-04-01',1,0,0,0,0,0,0,0,0,0,0,1,now()")
t2.execute("update be_period set status='CLOSED',day_verified_at=now(),day_rows=1,day_digest=sha256('x') where business_day='2028-04-01'")
t2.commit(); t2.close()
print("after commit + dropped connection:",c2.execute("select status,day_rows from be_period where business_day='2028-04-01'").fetchone(),c2.execute("select count(*) from stock_daily").fetchone())
try: c2.execute("insert into stock_daily select '2028-04-01',1,0,0,0,0,0,0,0,0,0,0,1,now()")
except psycopg.Error as e: print("naive retry of same insert ->",e.sqlstate)
