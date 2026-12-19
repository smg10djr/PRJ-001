# Mixed load: engine-shaped transactions (SQL emulation of business_engine lock order, NOT the Ruby engine) + a closer subprocess.
# usage: p_mixed.py <closer_cmd: day|month> <arg> <workers> <pre_s> <post_s> [hint]
import psycopg, threading, time, random, subprocess, sys, json, statistics, collections
PORT=55438; DB="prj001_sv07_r1_perf"; DSN=f"host=127.0.0.1 port={PORT} user=postgres dbname={DB}"
mode,arg,NW,PRE,POST=sys.argv[1],sys.argv[2],int(sys.argv[3]),float(sys.argv[4]),float(sys.argv[5]); hint=sys.argv[6:] 
TRADE_DAY="2026-12-16"
RUN=int(time.time())%90000+1000
stop=False; recs=[]; errs=collections.Counter(); lock=threading.Lock()
def worker(w):
    c=psycopg.connect(DSN,autocommit=True); n=0; rnd=random.Random(w)
    while not stop:
        n+=1; eid=RUN*10_000_000+w*1_000_000+n
        b=rnd.randrange(0,49999); x,y=rnd.sample(range(1,100),2); a=b*100+x; s2=b*100+y
        owner=1+(a-1)//500000; prod=1+((a-1)//100)%5000; lo,hi=sorted((a,s2))
        t=time.time()
        try:
            c.execute("begin")
            c.execute("insert into command_receipt(command_id,source_system,request_key,payload_hash) values(%s,'W',%s,'h')",(eid,f"w{eid}"))
            r=c.execute("select status from be_period where business_day=%s for update",(TRADE_DAY,)).fetchone()
            if r[0]!="OPEN": raise RuntimeError("CLOSED")
            c.execute("select 1 from stock_avail_ctrl where warehouse_id=1 and owner_id=%s and product_id=%s for update",(owner,prod))
            c.execute("select slice_id from stock_slice where slice_id in (%s,%s) order by slice_id for update",(lo,hi))
            c.execute("insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values(%s,%s,%s,'h','PUTAWAY',%s)",(eid,eid,f"we{eid}",TRADE_DAY))
            c.execute("insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta) values(%s,1,%s,-1),(%s,2,%s,1)",(eid,a,eid,s2))
            c.execute("update stock_slice set on_hand_qty=on_hand_qty-1 where slice_id=%s and on_hand_qty>=1",(a,))
            c.execute("update stock_slice set on_hand_qty=on_hand_qty+1 where slice_id=%s",(s2,))
            c.execute("commit"); ok=True
        except psycopg.Error as e:
            ok=False; 
            with lock: errs[e.sqlstate]+=1
            try: c.execute("rollback")
            except Exception: pass
        except RuntimeError:
            ok=False
            with lock: errs["CLOSED"]+=1
            c.execute("rollback")
        with lock: recs.append((t,time.time()-t,ok))
mon=psycopg.connect(DSN,autocommit=True)
def stat(): return mon.execute("select (select temp_bytes from pg_stat_database where datname=%s),(select wal_bytes from pg_stat_wal),(select count(*) from pg_stat_activity where wait_event_type='Lock')",(DB,)).fetchone()
waits=collections.Counter()
def sampler():
    m=psycopg.connect(DSN,autocommit=True)
    while not stop:
        for we,cnt in m.execute("select coalesce(wait_event_type||':'||wait_event,'cpu/none'),count(*) from pg_stat_activity where datname=%s and pid<>pg_backend_pid() and state='active' and query like '%%stock_slice%%' or query like '%%be_period%%' group by 1",(DB,)).fetchall():
            with lock: waits[we]+=cnt
        time.sleep(0.5)
ths=[threading.Thread(target=worker,args=(w,)) for w in range(NW)]
for t in ths: t.start()
smp=threading.Thread(target=sampler); smp.start()
time.sleep(PRE); T1=time.time(); S1=stat()
cmd=[sys.executable,"p_closer.py",mode,arg,DB]+hint
t=time.time(); p=subprocess.run(cmd,capture_output=True,text=True); T2=time.time(); S2=stat()
time.sleep(POST); stop=True
for t in ths: t.join()
smp.join(); T3=time.time()
def summ(a,b):
    L=[l for (t,l,ok) in recs if a<=t<b and ok]; 
    if not L: return {"n":0}
    L.sort(); q=lambda p_: round(L[min(len(L)-1,int(p_*len(L)))]*1000,1)
    return {"tx":len(L),"tps":round(len(L)/(b-a),1),"p50_ms":q(.5),"p95_ms":q(.95),"p99_ms":q(.99),"max_ms":round(L[-1]*1000,1)}
T0=min(t for t,_,_ in recs)
out={"phase_before_closer":summ(T0,T1),"phase_during_closer":summ(T1,T2),"phase_after_closer":summ(T2,T3),"closer_sec":round(T2-T1,1),
     "errors":dict(errs),"temp_bytes_during_MB":round((S2[0]-S1[0])/1e6,1),"wal_during_MB":round(float(S2[1]-S1[1])/1e6,1),"lock_waiters_at_end":S2[2],"wait_samples":dict(waits.most_common(6))}
try: out["closer"]=json.loads(p.stdout)
except Exception: out["closer_raw"]=(p.stdout+p.stderr)[-400:]
print(json.dumps(out,ensure_ascii=False,indent=1))
