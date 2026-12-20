# REF-007~016 · 독립 검증 기록과 재현 코드

[비교 위키](../wiki/아키텍처/ERPNext비교.md) · [종합 판단](PRJ-001-REF-016-result.md) · [프로젝트 입력 커밋](https://github.com/smg10djr/PRJ-001/tree/8bf8df66bebe07f21c9368e1f8bd624fbd555104) · [ERPNext 입력 커밋](https://github.com/frappe/erpnext/tree/cd8b39d3787f17594137fa5a09a24ccd09989d6a)

2026-12-18. [위키 운영지침](../wiki/운영지침.md)과 지식 지도를 대조했다. REF-007~016 각각의 요약·결과와 이 부록을 등록하고 ERPNext 비교, 지식 지도, 관련 업무·모델·아키텍처·프로젝트관리 주제, 위키 변경 기록과 작업 일지를 연결했다. 기존 승인 원본과 실행 코드를 유지한다.

## 시험의 경계

| REF | 실행한 검증 | 확인한 결과 | 별도 검증할 것 |
|---|---|---|---|
|007|구획·통제·확보 시험행과 가용 뷰|90→10→10→10, 미할당 중복 거절|Rails 전체 거래와 원장 일치|
|008|보류 사유와 미할당 변경|5→0→−3|실사 차단 중 작업 경합|
|009|증빙 CHECK와 조건부 소비 일부|잘못된 승인량 거절, 기준 변경 0행, 정상 1행·재소비 0행|실행 승인과 감모 전기 전체|
|010|원사건 참조 제약|원사건 누락 거절, 동일 참조 헤더 2건 허용|원행별 부분 정정 정책|
|011|파일 DB, 연결 2개, 대기 0|선행 쓰기 중 잠김, 커밋 후 중복, 롤백 후 등록|PostgreSQL 동시 처리량|
|012|권한 쌍별 조회와 자기 부여|1·0·0·1, 회수 후 0|실제 인증기관과 사용자 모드 API|
|013|산술 검산 및 FIFO 클래스 분리 실행|기말 2,000·1,500, 정정 후 2,000·1,600|소수 반올림·회계 전표|
|014|임시 수신 모델|신규·재현·충돌·신규·신규|실제 송수신과 순서 역전|
|015|축소 모형, 500만·100만 행|기준 잔량 전후 합계 일치, 변경 밖 오류 1건 검출|실제 스키마·동시 쓰기·장기 누적|
|016|앞선 증거와 승인 경계 대조|개선 순서와 통과 조건 제시|개별 승인 및 후속 실행|

Python 표준 라이브러리, SQLite 3.55.0에서 수행했다. 첫 스크립트는 기능별로 필요한 전제만 만든다. 예를 들어 피킹·보류·실사 증빙은 각각 독립적인 제약과 조회식 시험이므로 합쳐서 정상 업무 전표나 전체 원장으로 해석하지 않는다. DB 직접 변경은 일회용 시험 DB에 한정된다. 실서비스나 실제 사용자 데이터를 사용하지 않는다. assert를 사용하므로 Python 최적화 옵션 없이 실행한다.

## A. 재고·증빙·권한·모델 시험

프로젝트 루트에서 `python /tmp/verify16.py`로 실행했다. 마지막의 inbox는 WMS에 없는 제안 모형이다.

```python
from pathlib import Path
import sqlite3,tempfile
from fractions import Fraction
root=Path('app/prj001/db')
def lab(path=':memory:'):
    db=sqlite3.connect(path,timeout=0)
    db.execute('pragma foreign_keys=on')
    for n in ('01_schema','02_lab','03_masters','07_documents','10_shipping','12_ex007','15_count_evidence','16_auth'):
        db.executescript((root/(n+'.sql')).read_text(encoding='utf8'))
    return db
db=lab()
q=db.execute
def one(sql):
    return q(sql).fetchone()[0]
def reject(sql,needle):
    try: q(sql)
    except sqlite3.IntegrityError as ex:
        assert needle in str(ex),ex
    else: raise AssertionError(sql)
def avail(want):
    assert one('select raw_available from v_availability')==want
q("insert into outbound_order values(1,1,1,2,'SO','ERP',1,'REQUESTED')")
q('insert into outbound_line values(1,1,1,1,1,1,80,0,0)')
q("update stock_slice set on_hand_qty=90 where slice_id=2")
avail(90)
q("insert into stock_commitment values(1,1,1,1,1,null,'UNALLOCATED',80)")
q("update stock_avail_ctrl set unalloc_reserved_qty=80")
avail(10)
reject("insert into stock_commitment values(2,1,1,1,1,null,'UNALLOCATED',1)",'UNIQUE')
q("update stock_commitment set open_qty=0")
q("update stock_avail_ctrl set unalloc_reserved_qty=0")
q("insert into stock_commitment values(2,1,1,1,1,2,'ALLOCATED',80)")
q("update stock_slice set allocated_qty=80 where slice_id=2")
avail(10)
q("update stock_slice set allocated_qty=30,on_hand_qty=40 where slice_id=2")
q("update stock_slice set allocated_qty=50,on_hand_qty=50 where slice_id=3")
q("update stock_commitment set open_qty=30 where commitment_id=2")
q("insert into stock_commitment values(3,1,1,1,1,3,'PICKED',50)")
avail(10)
assert one('select sum(on_hand_qty) from stock_slice')==90
assert one('select sum(open_qty) from stock_commitment')==80
print('07 OK')
q("insert into stock_hold values(1,2,5,'RECALL_REVIEW',null)")
avail(5)
q("update stock_hold set hold_reason='PICK_SHORTAGE'")
avail(0)
q("update stock_avail_ctrl set unalloc_reserved_qty=3")
avail(-3)
q("update stock_avail_ctrl set unalloc_reserved_qty=0")
assert one('select sum(on_hand_qty) from stock_slice')==90
print('08 OK')
def event(i,kind,orig=None):
    q("insert into command_receipt(command_id,source_system,request_key,payload_hash) values(?,'T',?,'h')",(i,str(i)))
    q("insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,original_event_id) values(?,?,?,'h',?,'2026-12-15',?)",(i,i,str(i),kind,orig))
event(1,'RECEIPT')
q('insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta) values(1,1,2,40)')
event(2,'SHORTAGE_COUNT')
q("""insert into count_evidence(evidence_id,issuer,source_ref,purpose_code,warehouse_id,owner_id,product_id,lot_id,location_id,slice_id,hold_id,ledger_mark,book_milli,counted_milli,counted_by,counted_at,status)
values(1,'Lab','C1','SHORTAGE_COUNT',1,1,1,1,2,2,1,1,40000,37000,1,1,'PENDING')""")
reject('update count_evidence set counted_milli=41000','CHECK')
approve="update count_evidence set status='APPROVED',approved_by=2,approved_at=2,approved_loss_milli="
reject(approve+'4000','CHECK')
q(approve+'3000')
consume="""update count_evidence set status='CONSUMED',consumed_at=3,consumed_event_id=2
where evidence_id=1 and status='APPROVED' and ledger_mark=(select max(event_id) from stock_ledger where slice_id=2)"""
q('savepoint stale')
event(3,'ADJUST_OUT')
q("insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta) values(3,1,2,-1)")
assert q(consume).rowcount==0
q('rollback to stale')
q('release stale')
assert [q(consume).rowcount,q(consume).rowcount]==[1,0]
print('09 OK')
q('savepoint rev')
event(4,'REVERSE',1)
event(5,'REVERSE',1)
assert one('select count(*) from work_event where original_event_id=1')==2
q('rollback to rev')
q('release rev')
reject("insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values(7,1,'7','h','REVERSE','2026-12-15')",'CHECK')
print('10 DDL allows 2 reverse headers')
with tempfile.TemporaryDirectory() as tmp:
    a=lab(tmp+'/lock.db')
    b=sqlite3.connect(tmp+'/lock.db',timeout=0)
    sql="insert into command_receipt(command_id,source_system,request_key,payload_hash) values(?,'ERP','R1','H')"
    a.execute('begin immediate')
    a.execute(sql,(1,))
    try:b.execute(sql,(2,))
    except sqlite3.OperationalError as x:assert 'locked' in str(x)
    else:raise AssertionError()
    b.rollback()
    a.commit()
    try:b.execute(sql,(2,))
    except sqlite3.IntegrityError as x:assert 'UNIQUE' in str(x)
    else:raise AssertionError()
    b.rollback()
    assert b.execute('select count(*) from command_receipt').fetchone()==(1,)
    a.execute(sql.replace('R1','R2'),(3,))
    a.rollback()
    b.execute(sql.replace('R1','R2'),(4,))
    b.commit()
    assert a.execute('select count(*) from command_receipt').fetchone()==(2,)
    a.close(); b.close()
print('11 OK')
q("insert into warehouse(warehouse_id) values(2)")
q("insert into wms_user values(1,'T','creator','ACTIVE',1,null),(2,'T','operator','ACTIVE',1,null)")
for i in [1,2]:
    q("insert into scope_grant values(?,2,?,?,'TEST',1,1,null,null)",(i,i,i))
scope="select count(*) from scope_grant where user_id=2 and role_code='TEST' and valid_from<=2 and revoked_at is null and warehouse_id=? and owner_id=?"
assert [q(scope,x).fetchone()[0] for x in [(1,1),(1,2),(2,1),(2,2)]]==[1,0,0,1]
reject("insert into scope_grant values(3,2,1,2,'TEST',1,2,null,null)",'CHECK')
q("update scope_grant set revoked_at=2,revoked_by=1 where grant_id=1")
assert q(scope,(1,1)).fetchone()==(0,)
assert not q('pragma foreign_key_check').fetchall()
print('12 OK')
cost=10*100+10*200
fifo=10*100
avg=10*Fraction(cost,20)
assert (cost-fifo,cost-avg)==(2000,1500)
assert (10*120+10*200)-10*160==1600
print('13 OK')
db2=sqlite3.connect(':memory:')
db2.execute('create table inbox(src text,kind text,doc text,ln int,rev int,body text,unique(src,kind,doc,ln,rev))')
def receive(kind,rev,body):
    args=('ERP',kind,'D',1,rev)
    try:db2.execute('insert into inbox values(?,?,?,?,?,?)',args+(body,))
    except sqlite3.IntegrityError:
        old=db2.execute('select body from inbox where (src,kind,doc,ln,rev)=(?,?,?,?,?)',args).fetchone()[0]
        return 'same' if old==body else 'conflict'
    return 'new'
assert [receive(*x) for x in [('PO',1,'100'),('PO',1,'100'),('PO',1,'105'),('SO',1,'100'),('PO',2,'105')]]==['new','same','conflict','new','new']
print('14 proposed model OK',sqlite3.sqlite_version)
```

## B. ERPNext FIFO 분리 시험

`python /tmp/fifo13.py /tmp/erp15`로 실행했다. ERPNext 저장소 루트를 인자로 받는다. Frappe 전체를 불러오지 않도록 새 프로세스에서 정수 입력에 한해 flt를 대체했다. 최초 단순 float 대역은 반올림 인자와 맞지 않아 실패했다. 정수 검사를 추가한 아래 코드로 두 사례를 확인했다. 실제 상업 반올림은 검증 대상에서 제외했다.

```python
import sys, types, runpy, subprocess
from pathlib import Path
root=Path(sys.argv[1] if len(sys.argv)>1 else '/tmp/erp15')
assert subprocess.check_output(['git','-C',str(root),'rev-parse','HEAD'],text=True).strip()=='cd8b39d3787f17594137fa5a09a24ccd09989d6a'
sys.modules['frappe']=types.ModuleType('frappe')
u=sys.modules['frappe.utils']=types.ModuleType('frappe.utils')
def int_only(value,*args,**kwargs):
    assert float(value).is_integer()
    return float(value)
u.flt=int_only
FIFO=runpy.run_path(str(root/'erpnext/stock/valuation.py'))['FIFOValuation']
for first in (100,120):
    f=FIFO(None)
    f.add_stock(10,first)
    f.add_stock(10,200)
    used=f.remove_stock(10)
    assert f.state==[[10,200]] and used==[[10,first]]
    print(first,used,f.state)
```

## C. 조회량 실험

`python /tmp/bench15.py`로 실행했다. 메모리 기반 임시 경로에 파일을 만들고 종료 시 제거한다. 시간은 실행 환경에 따라 달라지며 REF-015에 기록한 값은 최초 성공 실행의 중앙값이다.

```python
import sqlite3,tempfile,time,statistics
with tempfile.TemporaryDirectory() as tmp:
    db=sqlite3.connect(tmp+'/lab.db')
    q=db.execute
    db.executescript("""
    CREATE TABLE b(s INTEGER PRIMARY KEY,qty INTEGER);
    CREATE TABLE l(e INTEGER PRIMARY KEY,s INTEGER,d INTEGER);
    WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<5000000)
    INSERT INTO b SELECT i,CASE WHEN i=1 THEN 100000 WHEN i<=900001 THEN 1 ELSE 0 END FROM n;
    INSERT INTO l SELECT s,CASE WHEN s%10=0 THEN 1 ELSE s-(s/10)+1 END,1 FROM b WHERE s<=1000000;
    CREATE INDEX ix ON l(s,e);
    ANALYZE;
    """)
    def measure(name,sql,expected):
        times=[]
        for i in range(6):
            t=time.perf_counter_ns()
            actual=q(sql).fetchone()[0]
            times.append((time.perf_counter_ns()-t)/1e6)
            assert actual==expected,(actual,expected)
        print(name,round(statistics.median(times[1:]),5),q('explain query plan '+sql).fetchall())
    measure('PK','select qty from b where s=1',100000)
    measure('cold-key','select sum(d) from l where s=2',1)
    measure('hot-key','select sum(d) from l where s=1',100000)
    measure('checkpoint','select 99000+sum(d) from l where s=1 and e>990000',100000)
    full='with x as (select s,sum(d) a from l group by s) select count(*) from b left join x using(s) where qty<>coalesce(a,0)'
    measure('full',full,0)
    q('update b set qty=2 where s=3000000')
    assert q(full).fetchone()==(1,)
    assert q("select count(*) from b where s in (1,2) and qty<>(select sum(d) from l where l.s=b.s)").fetchone()==(0,)
    print('untouched error detected only by full',sqlite3.sqlite_version)
    db.close()
```
