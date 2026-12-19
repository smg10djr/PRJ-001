# Day-close / month-close executor (V1.1 reading, SQL set-based) with per-step timing and WAL. usage: p_closer.py day 2026-12-15 | month 2026-12-01
import psycopg, sys, time, json
PORT=55438; DB=sys.argv[3] if len(sys.argv)>3 else "prj001_sv07_r1_perf"
c=psycopg.connect(f"host=127.0.0.1 port={PORT} user=postgres dbname={DB}",autocommit=True)
mode,arg=sys.argv[1],sys.argv[2]
def lsn(): return c.execute("select pg_current_wal_lsn()").fetchone()[0]
def wal(a,b): return float(c.execute("select pg_wal_lsn_diff(%s,%s)",(b,a)).fetchone()[0])
out={}
def step(name,sql,params=()):
    t=time.time(); l0=lsn(); cur=c.execute(sql,params); r=None
    try: r=cur.fetchall()
    except psycopg.ProgrammingError: pass
    out[name]={"sec":round(time.time()-t,2),"wal_mb":round(wal(l0,lsn())/1e6,1),"res":str(r)[:80] if r else None}
t0=time.time(); L0=lsn()
if mode=="day":
    d=arg; ms=d[:8]+"01"; import datetime; pm=(datetime.date.fromisoformat(ms).replace(day=1)-datetime.timedelta(days=1)).replace(day=1).isoformat()
    c.execute("begin"); c.execute("set local work_mem='96MB'")
    step("gate D row FOR UPDATE","select business_day from be_period where business_day=%s for update",(d,))
    step("build+insert stock_daily","""insert into stock_daily(business_day,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
 with flow as (select l.slice_id,
   sum(l.on_hand_delta) filter (where e.event_type='RECEIPT' and l.on_hand_delta>0) receipt,
   sum(-l.on_hand_delta) filter (where e.event_type='SHIP' and l.on_hand_delta<0) shipment,
   sum(l.on_hand_delta) filter (where e.event_type in ('PUTAWAY','PICK','PICK_RETURN') and l.on_hand_delta>0) move_in,
   sum(-l.on_hand_delta) filter (where e.event_type in ('PUTAWAY','PICK','PICK_RETURN') and l.on_hand_delta<0) move_out,
   sum(l.on_hand_delta) filter (where e.event_type in ('SHORTAGE_COUNT','CHECK_DISPOSE','ADJUST_IN') and l.on_hand_delta>0) adj_in,
   sum(-l.on_hand_delta) filter (where e.event_type in ('ADJUST_OUT','SHORTAGE_COUNT','CHECK_DISPOSE') and l.on_hand_delta<0) adj_out,
   coalesce(sum(l.commitment_delta),0) alloc_delta
  from work_event e join stock_ledger l on l.event_id=e.event_id where e.effective_date=%(d)s and l.slice_id is not null group by l.slice_id)
 select %(d)s,f.slice_id,coalesce(pd.closing_qty,m.closing_qty,case when s.first_business_day>=%(ms)s then 0 end),coalesce(receipt,0),coalesce(shipment,0),coalesce(move_in,0),coalesce(move_out,0),coalesce(adj_in,0),coalesce(adj_out,0),
  coalesce(pd.closing_qty,m.closing_qty,0)+coalesce(receipt,0)-coalesce(shipment,0)+coalesce(move_in,0)-coalesce(move_out,0)+coalesce(adj_in,0)-coalesce(adj_out,0),
  coalesce(pd.allocated_qty,m.allocated_qty,0)+alloc_delta,coalesce(pd.hold_qty,m.hold_qty,0),1
 from flow f join stock_slice s on s.slice_id=f.slice_id
 left join lateral (select x.closing_qty,x.allocated_qty,x.hold_qty from stock_daily x where x.slice_id=f.slice_id and x.business_day>=%(ms)s and x.business_day<%(d)s order by x.business_day desc limit 1) pd on true
 left join stock_monthly m on m.business_ym=%(pm)s and m.slice_id=f.slice_id""".replace("%(d)s","'"+d+"'::date").replace("%(ms)s","'"+ms+"'::date").replace("%(pm)s","'"+pm+"'::date"))
    step("tie check (live - later ledger), single statement","""with future as (select l.slice_id,sum(l.on_hand_delta) h,sum(l.commitment_delta) a from work_event e join stock_ledger l using(event_id) where e.effective_date>%s::date and l.slice_id is not null group by 1)
 select count(*) from stock_daily d join stock_slice s using(slice_id) left join future f using(slice_id) where d.business_day=%s::date and (d.closing_qty,d.allocated_qty)<>(s.on_hand_qty-coalesce(f.h,0),s.allocated_qty-coalesce(f.a,0))""",(d,d))
    step("key-set check both ways (ledger/hold keys vs daily)","""select count(*) from ((select l.slice_id from work_event e join stock_ledger l using(event_id) where e.effective_date=%s::date and l.slice_id is not null and (l.on_hand_delta<>0 or l.commitment_delta<>0) except select slice_id from stock_daily where business_day=%s::date)
 union all (select slice_id from stock_daily where business_day=%s::date except select l.slice_id from work_event e join stock_ledger l using(event_id) where e.effective_date=%s::date and l.slice_id is not null and (l.on_hand_delta<>0 or l.commitment_delta<>0))) z""",(d,d,d,d))
    step("candidate h16 digest + count + sums","""select count(*),sum(hashtextextended(r,0)::numeric),sum(hashtextextended(r,1)::numeric),sum(closing_qty) from (select concat_ws('|',slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision) r,closing_qty from stock_daily where business_day=%s::date) x""",(d,))
    step("(comparison) serial SHA-256 digest","select encode(sha256(convert_to(string_agg(concat_ws('|',slice_id,(opening_qty*1000)::bigint,(receipt_qty*1000)::bigint,(shipment_qty*1000)::bigint,(move_in_qty*1000)::bigint,(move_out_qty*1000)::bigint,(adjust_in_qty*1000)::bigint,(adjust_out_qty*1000)::bigint,(closing_qty*1000)::bigint,(allocated_qty*1000)::bigint,(hold_qty*1000)::bigint),E'\\n' order by slice_id),'UTF8')),'hex') from stock_daily where business_day=%s::date",(d,))
    step("stamp be_period + COMMIT","update be_period set status='CLOSED',day_verified_at=now(),day_rows=(select count(*) from stock_daily where business_day=%s::date),day_digest=decode(repeat('ab',16),'hex') where business_day=%s::date",(d,d))
    t=time.time(); c.execute("commit"); out["commit"]={"sec":round(time.time()-t,3)}
else:
    ms=arg; import datetime
    me=((datetime.date.fromisoformat(ms).replace(day=28)+datetime.timedelta(days=4)).replace(day=1)-datetime.timedelta(days=1)).isoformat()
    pm=(datetime.date.fromisoformat(ms)-datetime.timedelta(days=1)).replace(day=1).isoformat()
    c.execute("begin"); c.execute("set local work_mem='256MB'"); c.execute("set local max_parallel_workers_per_gather=0")
    if len(sys.argv)>4 and sys.argv[4]=="hint":
        for g in ("enable_indexscan","enable_mergejoin","enable_indexonlyscan","enable_bitmapscan"): c.execute(f"set local {g}=off")
    step("gate month-end row","select business_day from be_period where business_day=%s for update",(me,))
    step("month insert (full 5M snapshot)","""insert into stock_monthly(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
 with agg as (select slice_id,sum(receipt_qty) r,sum(shipment_qty) s,sum(move_in_qty) mi,sum(move_out_qty) mo,sum(adjust_in_qty) ai,sum(adjust_out_qty) ao from stock_daily where business_day between %(ms)s::date and %(me)s::date group by 1),
 last as (select distinct on (slice_id) slice_id,allocated_qty,hold_qty from stock_daily where business_day between %(ms)s::date and %(me)s::date order by slice_id,business_day desc)
 select %(ms)s::date,s.slice_id,coalesce(p.closing_qty,case when s.first_business_day>=%(ms)s::date then 0 end),coalesce(a.r,0),coalesce(a.s,0),coalesce(a.mi,0),coalesce(a.mo,0),coalesce(a.ai,0),coalesce(a.ao,0),
  coalesce(p.closing_qty,0)+coalesce(a.r,0)-coalesce(a.s,0)+coalesce(a.mi,0)-coalesce(a.mo,0)+coalesce(a.ai,0)-coalesce(a.ao,0),coalesce(l.allocated_qty,p.allocated_qty,0),coalesce(l.hold_qty,p.hold_qty,0),1
 from stock_slice s left join stock_monthly p on p.business_ym=%(pm)s::date and p.slice_id=s.slice_id left join agg a on a.slice_id=s.slice_id left join last l on l.slice_id=s.slice_id
 where s.first_business_day is null or s.first_business_day<=%(me)s::date""".replace("%(ms)s","'"+ms+"'").replace("%(me)s","'"+me+"'").replace("%(pm)s","'"+pm+"'"))
    step("month key-set check both ways","""select count(*) from ((select slice_id from stock_slice where first_business_day is null or first_business_day<=%s::date except select slice_id from stock_monthly where business_ym=%s::date)
 union all (select slice_id from stock_monthly where business_ym=%s::date except select slice_id from stock_slice where first_business_day is null or first_business_day<=%s::date)) z""",(me,ms,ms,me))
    step("flow totals daily vs monthly","""select (select sum(receipt_qty)+sum(move_in_qty) from stock_daily where business_day between %s::date and %s::date),(select sum(receipt_qty)+sum(move_in_qty) from stock_monthly where business_ym=%s::date)""",(ms,me,ms))
    step("candidate h16 over monthly rows","select count(*),sum(hashtextextended(r,0)::numeric),sum(hashtextextended(r,1)::numeric) from (select concat_ws('|',slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision) r from stock_monthly where business_ym=%s::date) x",(ms,))
    t=time.time(); c.execute("commit"); out["commit"]={"sec":round(time.time()-t,3)}
out["total_sec"]=round(time.time()-t0,1); out["wal_total_mb"]=round(wal(L0,lsn())/1e6,1)
print(json.dumps(out,ensure_ascii=False,indent=1))
