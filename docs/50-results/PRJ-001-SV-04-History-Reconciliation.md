---
project: PRJ-001
id: SV-04-HISTORY-001
date: 2026-12-19
status: review
baseline: d8a926e45aaa0147f253da9d7c8545a1e5b4c458
---
# SV-04 기존 사건·원장으로 재고를 검산하는 방법

**사용자 결정** 프로토타입에서 STOCK_CHANGE 등록을 제외하고 WORK_EVENT와 STOCK_LEDGER를 직접 조회한다. 별도 STOCK_CHECK_CLAIM 없이 단일 배치로 먼저 검토한다. [이전 4표 실험](PRJ-001-SV-04-EX-007-Simulation.md)은 비교 자료다. 영구 테이블이나 실시간 검산 축소 승인은 포함하지 않는다.

## 무엇을 언제 읽는가

1. 같은 대사 작업이 겹치지 않게 단일 실행을 보장한다. 실패하면 다음 실행이 같은 범위를 처음부터 다시 읽는다. 처리 대상 목록이나 마지막 EVENT_ID를 저장하지 않는다.
2. **마감과 검산이 모두 끝난 마지막 연속 기준일 D**와 검증된 기초 수량을 정한다. 단순히 가장 최근 CLOSED 날짜를 택하지 않는다. 신뢰할 기준점이 없으면 최초 이력부터 대조한다. 시작 잔량을 알 수 없는 경우 검증 보류로 남긴다.
3. 같은 읽기 시점에서 유효일이 D보다 큰 재고 반영 사건 전체와 현재값을 읽는다. 오늘 날짜로 자르지 않는다. 조회 후 들어온 거래는 다음 실행에서 다시 잡는다. D 이전에 소급 입력이 허용되면 영향받은 기준점을 폐기하고 이전 안전한 경계에서 재계산한다.
4. D일 기초 + 이후 증감 합계와 현재값을 대조한다. 이전 실행 결과에 같은 증감을 계속 더하지 않는다. 누락된 현재행과 기초 미확인은 0과 구분한다. 마감 때는 해당 일자의 쓰기가 끝난 뒤 최종 검산을 통과한 범위만 기준일을 전진시킨다. 다음 날 수량을 전날 기초에 섞지 않는다.
5. 불일치가 반복돼도 대상·규칙별 열린 오류가 중복되지 않도록 한다. 실행 실패와 수량 불일치를 구분한다. 기존 검산·오류 뷰와 별도 전수 검사를 유지한다. 당기 거래가 없는 키의 직접 수정, 기준일 이전 변조, 서로 상쇄되는 잘못된 원장 행은 당기 증감 합계만으로 알아낼 수 없다.

|검사|기존 이력|비교 대상|
|---|---|---|
|현재고|구획별 on_hand_delta|STOCK_SLICE.on_hand_qty|
|확보 잔량|확보 ID별 commitment_delta. slice_id가 없는 예약도 포함|STOCK_COMMITMENT.open_qty|
|보류|WORK_EVENT.hold_qty_delta와 STOCK_HOLD의 hold_id→slice_id 연결|구획별 미해제 보류 합계|
|할당·통제|확보 변경에서 영향 구획과 창고·화주·상품을 찾아 해당 범위의 전체 유효 확보를 재집계|allocated_qty와 STOCK_AVAIL_CTRL.unalloc_reserved_qty. 별도 시험 필요|

보류 사건은 원장 행 없이도 존재한다. 사건과 원장을 INNER JOIN한 결과만으로 보류를 구하지 않는다. 피킹은 현재고와 확보량을 모두 바꾸므로 두 집계에 모두 넣는다. 순증감이 0인 구획도 검사한다.

## 늦게 커밋되는 거래

2001이 먼저 번호를 받고 대기하는 동안 2002가 먼저 커밋되면 첫 조회에는 2002만 보인다. 다음 조회에 EVENT_ID > 2002를 사용하면 2001은 누락된다. 검증된 기준일 이후 구간을 다시 읽으면 둘 다 보인다. [SV-03의 PostgreSQL 역순 커밋 실험](PRJ-001-SV-03-result.md)에서 기각한 번호순 방식과 구별한다. 업무일 경계의 안전성은 PostgreSQL에서 추가 검증한다.

## EX-007 재현 결과

[EX-007](PRJ-001-EX-007-Row-Trace.md)에서 재고 명령 11개, 원장 14행, 보류·해제 사건의 수량과 실제 잔량을 발췌했다. Python 3 표준 SQLite 메모리 DB에서 기초 0을 가정했다. 아래 SQL은 기준일 이후 증감을 계산하며 실제값 대조는 Python에서 한다.

|시험|기대와 관측|
|---|---|
|HIS-01|11개 명령 직후마다 관측 잔량과 일치. 구획 1·2·3은 0·10·0, 확보 세 건과 보류 한 건은 모두 0이다.|
|HIS-02|보관장 실제량만 9로 바꾸면 기대 10과 다른 S2 하나를 찾았다.|
|HIS-03|2002가 먼저 보이고 2001이 나중에 보이는 순서를 모사했다. 번호 초과 조회는 0행, 기간 재조회는 두 구획을 모두 찾았다.|

이전 모형의 명단 INSERT 22행·완료 UPDATE 22행·선점 INSERT/DELETE 각 7행이 이 설계에서는 필요 없다. 대신 미마감 구간을 매회 다시 읽는다. 조회량과 지연 감소는 미입증이다. 일 신규 통합원장 100만 행 조건에서 첫 회·마감 직전·여러 날 미마감의 읽은 블록, 총 소요, DB 부하, 실패 후 재실행 시간을 비교한다. 결과가 나오기 전까지 주기와 합격선은 미정이다.

기초값과 불일치 관리 기능은 별개다. 검증된 기존 마감 자료와 오류 관리 수단을 먼저 검토한 뒤 부족한 경우에만 STOCK_BASELINE·STOCK_DISCREPANCY를 제안한다. 새 표 2개가 확정된 것은 아니다.

<details>
<summary>재현 코드 · Python 3 기본 설정에서 실행</summary>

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
current['S2']=9
assert [(k,v,current[k]) for k,v in read().items() if current[k]!=v]==[('S2',10,9)]
# Visibility order only, not concurrent database sessions
with db:
    q("insert into work_event values(2002,'2026-12-16',null,null)")
    q("insert into stock_ledger values(2002,4,null,3,0)")
cut=q("select max(event_id) from work_event").fetchone()[0]
assert 'S5' not in read()
with db:
    q("insert into work_event values(2001,'2026-12-16',null,null)")
    q("insert into stock_ledger values(2001,5,null,2,0)")
assert not q("select * from work_event where event_id>?",(cut,)).fetchall()
assert read()['S5']==2 and read()['S4']==3
print('PASS')
```

</details>

[ADR-DEV-022](../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md) · [작업서](../40-tasks/PRJ-001-SQL-Verification-Plan.md) · [위키](../wiki/아키텍처/시나리오엔진.md). 위키 운영지침과 지식 지도를 확인해 개발현황·미결사항과 연결했다. 이 검토는 순차 모형이며 PostgreSQL 동시 실행, 실제 마감, Rails 엔진, 운영 대량 시험은 수행하지 않았다.
