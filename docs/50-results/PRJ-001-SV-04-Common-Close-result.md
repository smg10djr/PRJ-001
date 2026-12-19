---
id: SV-04-CLOSE-SIM-001
date: 2026-12-19
status: review
baseline: 0b21d94a1c17d54c09beefc168056c7d6a61875b
---
# 공통 마감재고와 불일치 처리 실험

> 이전 통합안의 기록이다. 현재 기준은 [일·월마감 분리 모델](../25-model/PRJ-001-SV-04-Daily-Monthly.md)과 [분리 시험](../50-results/PRJ-001-SV-04-Daily-Monthly-result.md)이다.

[구조·ERD](../25-model/PRJ-001-SV-04-Common-Close.md) · [EX-007 원본](PRJ-001-EX-007-Row-Trace.md) · [기존 이력 대사](PRJ-001-SV-04-History-Reconciliation.md)

EX-007의 12월 15일은 기초 0을 가정하고 11개 재고 명령의 실제 관측값을 옮겼다. 16일 이후는 검증용 가상 거래다. Python 3 표준 SQLite 메모리 DB로 실행했다.

|구획|12월 15일 기말|16일 반입|16일 이동 증감|16일 기대량|31일 기말|
|---|---:|---:|---:|---:|---:|
|1 입고장|0|0|0|0|0|
|2 보관장|10|5|−3|12|12|
|3 출고장|0|0|+3|3|3|
|합계|10|5|0|15|15|

|시험|관측 결과|
|---|---|
|CC-01 최초 마감|구획 3행과 확보 3행 저장. 보류량은 구획에 포함해 6행이다. 기존 대사 대상 7키와 마감 상세 6행은 단위가 다르다.|
|CC-02 다음 날|기초 10과 이후 원장 3행으로 보관장 12·출고장 3을 계산했다.|
|CC-03 오류 및 반복|실제량을 11로 주입해 마감 거절. 차이 −1을 두 번 등록해 OPEN 1건만 남겼다. 실제량만 복원해도 미해결 상태에서는 확정을 거절했다.|
|CC-04 원자성|가상 승인·정정 근거와 올바른 입력을 주고 재검사했다. 상세 저장 도중 중단 시 당일 상세 0행, 다시 실행해 변경된 두 구획만 저장했다.|
|CC-05 과거 조회|17일 신규 상세 0행. 15일 잔고 10과 16·17일 잔고 15를 구분했다.|
|CC-06 마감 유실|16일 상세 한 행 삭제 시 지문 불일치로 중단했다. 중간·월말 업무일 행 삭제도 누락으로 거절했다. 변경은 각각 롤백했다.|
|CC-07 월말|17~31일 무거래 마감을 가정해 31일 조회가 16일과 같은 합계 15임을 확인했다.|

**한계** 축약 키와 정수 수량, 테스트용 지문, 고정 달력과 관측값을 사용했다. 16일 반입·이동은 원장 증감만 모사했다. 미해결 오류 중복은 날짜 안에서만 시험했다. 운영 모델의 일자 간 미해결 키, 권한·감사·정정 처리, PostgreSQL 경합, 할당·통제키 및 부하 성능은 검증하지 않았다. 희소 저장 검증을 위해 누계도 매번 별도로 대조했다. 이 코드를 운영 배치에 직접 적용하지 않는다.

[위키 지침](../wiki/운영지침.md)과 [지식 지도](../wiki/index.md)를 확인하고 재고관리·시나리오엔진·개발현황·미결사항을 갱신했다. 엔진·영구 DDL·CI 변경 없음.

<details>
<summary>재현 코드 · 아래 블록을 Python 3 기본 설정에서 실행</summary>

```python
import sqlite3
db=sqlite3.connect(':memory:')
q=db.execute
db.executescript("""
create table work_event(event_id integer primary key,effective_date text,hold_id int,hold_qty_delta int);
create table stock_ledger(event_id int,slice_id int,commitment_id int,on_hand_delta int,commitment_delta int);
create table stock_hold(hold_id integer primary key,slice_id int);
insert into stock_hold values(1044,2);
""")
sql="""
with ev as (select * from work_event where effective_date > :closed),
d(kind,id,delta) as (
 select 'S',l.slice_id,l.on_hand_delta from ev join stock_ledger l using(event_id)
 where l.on_hand_delta<>0
 union all
 select 'C',l.commitment_id,l.commitment_delta from ev join stock_ledger l using(event_id)
 where l.commitment_delta<>0
 union all
 select 'H',h.slice_id,e.hold_qty_delta from ev e join stock_hold h using(hold_id)
)
select kind,id,sum(delta) from d group by kind,id
"""
def read():
    return {k+str(i):x for k,i,x in q(sql,dict(closed='2026-12-14'))}
rows=[
[4,1009,1010,[[1,0,90,0]],{"S1":90}],
[7,1019,1020,[[1,0,-60,0],[2,0,60,0]],{"S1":30,"S2":60}],
[8,1021,1022,[[1,0,-30,0],[2,0,30,0]],{"S1":0,"S2":90}],
[10,1026,1027,[[0,1028,0,80]],{"C1028":80}],
[11,1029,1030,[[0,1028,0,-80],[2,1031,0,80]],{"C1028":0,"C1031":80}],
[13,1035,1036,[[2,1031,-50,-50],[3,1037,50,50]],{"S2":40,"S3":50,"C1031":30,"C1037":50}],
[15,1040,1041,[[3,1037,-30,-30]],{"S3":20,"C1037":20}],
[16,1043,1045,[],{"H2":5}],
[17,1046,1047,[[2,1031,-30,-30],[3,1037,30,30]],{"S2":10,"S3":50,"C1031":0,"C1037":50}],
[19,1050,1051,[[3,1037,-50,-50]],{"S3":0,"C1037":0}],
[20,1053,1054,[],{"H2":0}]
]
current={}
for step,cmd,e,legs,observed in rows:
    change={1045:5,1054:-5}.get(e)
    with db:
        q("insert into work_event values(?,?,?,?)",(e,'2026-12-15',1044 if change else None,change))
        for s,c,d,a in legs:
            q("insert into stock_ledger values(?,?,?,?,?)",(e,s or None,c or None,d,a))
    current.update(observed)
    assert current==read(), step
print(read())
assert len(read())==7 and read()['S2']==10 and read()['H2']==0

from hashlib import sha256
db.executescript("""
create table be_period(day text primary key,status text, verified text);
create table stock_close(day text,k text,qty int,hold_qty int,primary key(day,k));
create index ix_close_key on stock_close(k,day desc);
create table stock_discrepancy(id integer primary key,day text,k text,rule text,
 expected int,actual int,state text,reason text,approver text,ref text);
create unique index uq_open on stock_discrepancy(day,k,rule) where state='OPEN';
""")
def digest(day):
    values=[q(s,(day,)).fetchall() for s in (
        "select * from stock_close where day=? order by k",
        "select * from work_event where effective_date=? order by event_id",
        "select l.* from stock_ledger l join work_event e using(event_id) where e.effective_date=? order by l.event_id,l.rowid")]
    return sha256(repr(values).encode()).hexdigest()
def past(day):
    from datetime import date,timedelta
    state={}
    required=date.fromisoformat('2026-12-15')
    while required<=date.fromisoformat(day):
        if not q('select 1 from be_period where day=?',(required.isoformat(),)).fetchone():
            raise ValueError('missing day')
        required+=timedelta(days=1)
    for d,status,h in q("select * from be_period where day<=? order by day",(day,)):
        if status!='CLOSED' or h!=digest(d): raise ValueError('untrusted')
        for key,n,hold in q("select k,qty,hold_qty from stock_close where day=?",(d,)):
            state[key]=(n,hold)
    return state
def data(observed):
    return {k:(v,observed.get('H'+k[1:],0) if k.startswith('S') else None)
            for k,v in observed.items() if not k.startswith('H')}
def freeze(day,observed,fail=False):
    with db:
        if q("select max(effective_date) from work_event").fetchone()[0]>day:
            raise ValueError("later events")
        if q("select 1 from stock_discrepancy where state='OPEN' and day<=?",(day,)).fetchone():
            raise ValueError("open issue")
        from datetime import date,timedelta
        prior=past((date.fromisoformat(day)-timedelta(days=1)).isoformat())
        if read()!=observed: raise ValueError("drift")
        q("insert into be_period values(?,'CLOSED',null)",(day,))
        for k,(qty,hold) in data(observed).items():
            if prior.get(k)!=(qty,hold):
                q("insert into stock_close values(?,?,?,?)",(day,k,qty,hold))
        if fail: raise ValueError("interrupted")
        q("update be_period set verified=? where day=?",(digest(day),day))
def reject(fn,why):
    try: fn()
    except ValueError as ex: assert str(ex)==why
    else: raise AssertionError(why)
d1,d2,d3='2026-12-15','2026-12-16','2026-12-17'
freeze(d1,current)
assert len(past(d1))==6 and past(d1)['S2']==(10,0)
with db:
    q("insert into work_event values(2001,?,null,null)",(d2,))
    q("insert into stock_ledger values(2001,2,null,5,0)")
    q("insert into work_event values(2002,?,null,null)",(d2,))
    q("insert into stock_ledger values(2002,2,null,-3,0)")
    q("insert into stock_ledger values(2002,3,null,3,0)")
movement=dict(q(sql.replace("kind,id,sum(delta)","id,sum(delta)").replace(
 "from d group by kind,id","from d where kind='S' group by id"),{'closed':d1}))
wanted={k:qty+movement.get(int(k[1:]),0) for k,(qty,_) in past(d1).items() if k.startswith('S')}
assert wanted=={'S1':0,'S2':12,'S3':3}
current.update(S2=11,S3=3)
reject(lambda:freeze(d2,current),'drift')
for _ in range(2):
    with db:
        q("""insert into stock_discrepancy(day,k,rule,expected,actual,state)
          values(?,'S2','ON_HAND',?,?,'OPEN')
          on conflict(day,k,rule) where state='OPEN' do nothing""",(d2,wanted['S2'],current['S2']))
assert q("select count(*),min(actual-expected) from stock_discrepancy").fetchone()==(1,-1)
# Simulated corrected input, no write to live inventory
current['S2']=12
reject(lambda:freeze(d2,current),'open issue')
with db:
    q("""update stock_discrepancy set reason='test drift',approver='M1',
      ref='test-proof',state='RESOLVED' where id=1 and expected=?""",(current['S2'],))
reject(lambda:freeze(d2,current,True),'interrupted')
assert not q('select 1 from stock_close where day=?',(d2,)).fetchall()
freeze(d2,current)
freeze(d3,current)
assert past(d1)['S2']==(10,0) and past(d2)==past(d3)==data(current)
assert [q('select count(*) from stock_close where day=?',(d,)).fetchone()[0] for d in (d1,d2,d3)]==[6,2,0]
q("delete from stock_close where day=? and k='S2'",(d2,))
reject(lambda:past(d3),'untrusted')
db.rollback()
assert past(d3)['S2']==(12,0)
q("delete from be_period where day=?",(d2,))
reject(lambda:past(d3),'missing day')
db.rollback()
from datetime import date,timedelta
for offset in range(3,17):
    freeze((date.fromisoformat(d1)+timedelta(days=offset)).isoformat(),current)
assert past('2026-12-31')==data(current)
q("delete from be_period where day='2026-12-31'")
reject(lambda:past('2026-12-31'),'missing day')
db.rollback()
print("PASS",past('2026-12-31'))
```

</details>
