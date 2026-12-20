---
id: SV-04-SIM-001
status: review
date: 2026-12-19
baseline: 86e8d4d565b1a86fed16f66833b9ddf24b16d01a
---
# SV-04 변경분 대사 4표와 EX-007 행 변화

**결론** 네 테이블 중 매 업무가 직접 쓰는 것은 변경 명단 하나다. 나머지 세 테이블은 대사 작업자와 마감 절차가 쓴다. EX-007에서 원장 14행이 변경 명단 22행을 만들었다. 업무 종료 후 한꺼번에 처리하면 7개 대상을 검산한다. 병렬 운용에는 4표를 권고하며 단일 작업자 3표는 비교안으로 남긴다.

[EX-007 원본](PRJ-001-EX-007-Row-Trace.md) · [설계 초안](../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md) · [독립 검토 001](../70-review/chatgpt/PRJ-001-SV-04-Design-Review-001.md) · [검증 계획](../40-tasks/PRJ-001-SQL-Verification-Plan.md) · [위키](../wiki/아키텍처/시나리오엔진.md)

기준 main 86e8d4d. 원본의 업무사건과 원장, 현재값을 옮겨 Python 3와 SQLite 메모리 DB에서 재생했다. 대사 번호·작업자·초 단위 시각·오류 사례와 STEP 20 뒤 첫 마감은 설명용 가정이다. 영구 스키마와 업무 엔진은 그대로다. 이 문서에서 제안한 열은 승인 전이다.

## 1. 네 테이블의 연결과 수명

```mermaid
flowchart TD
  A[명령과 업무사건] --> B[원장 증감 또는 보류 변경]
  B --> C[STOCK_CHANGE 변경 명단]
  C --> D[미처리 대상 묶기]
  D --> E[STOCK_CHECK_CLAIM 선점]
  E --> F[기대량과 실제량 비교]
  G[STOCK_BASELINE 마감 기준점] --> F
  F -->|불일치| H[STOCK_DISCREPANCY 근거 저장]
  F -->|일치| I[읽은 행 완료 및 선점 해제]
  H --> I
```

화살표는 처리 순서와 입력 관계다. 선점이 없어져도 변경 명단과 불일치 이력은 남는다. 네 표 사이를 삭제 연쇄 FK로 연결하지 않는다.

|테이블과 저장 단위|식별자·관계|핵심 속성과 무결성|접근 경로|
|---|---|---|---|
|STOCK_CHANGE · 명령별 변경 대상|PK change_id, FK command_id → COMMAND_RECEIPT, UK(command_id,key_type,key_id)|captured_at, done_at, done_by. 업무와 같은 트랜잭션에서 등록한다. 완료는 읽은 ID만 갱신한다.|미완료 부분 인덱스 (key_type,key_id). 지연 순 조회는 부하 측정 후 결정|
|STOCK_CHECK_CLAIM · 대상별 현재 처리권|PK(key_type,key_id). 매 획득마다 새 claim_token 제안|claimed_by, lease_until, attempts, status. ACTIVE이고 토큰 일치 및 만료 전인 경우에만 완료한다. 5회 만료는 STUCK.|PK로 재선점·완료. 성공하면 DELETE|
|STOCK_BASELINE · 대상별 마지막 검증 잔량|PK(key_type,key_id), FK as_of_day → BE_PERIOD.business_day|닫힌 업무일의 검증값만 저장한다. 수량은 numeric(18,3). HOLD도 qty로 통일하는 제안이며 초안의 hold_qty와 중복 저장하지 않는다.|대상 PK로 조회. 첫 마감 INSERT, 이후 검증된 더 최근 마감만 UPDATE|
|STOCK_DISCREPANCY · 대상·규칙별 오류와 처리 이력|PK discrepancy_id, FK resolution_event_id → WORK_EVENT. rule_code 추가와 OPEN 부분 유일키(key_type,key_id,rule_code) 제안|expected, actual, delta=actual−expected, base_day, evidence, fingerprint, found_at/by, status, resolved_at/by. 실행 단위 재생에는 run_id 및 결과 충돌 정책도 필요하다.|미해결 건별 조회. 관리자 승인·정정 근거·재검산 통과 후 RESOLVED로 UPDATE|

S는 SLICE의 on_hand_qty, C는 COMMIT의 open_qty, H는 HOLD의 구획별 미해제 합계다. S2와 H2는 같은 재고구획 2에 대해 서로 다른 수량을 검사한다. C1031은 확보 ID 1031이다. 대상별 참조 표가 달라 key_id 단독으로 FK를 만들 수 없다. 본 모형은 종류와 ID를 한 문자열로 축약했다.

## 2. STEP 00~20 업무 트랜잭션

이번 실행에서는 업무 도중 대사 작업자를 돌리지 않았다. 아래 신규 ID는 STOCK_CHANGE INSERT 순번이다. 예를 들어 9→S2는 change_id 9의 검사 대상이 구획 2라는 뜻이다. 잔량은 원본 업무 테이블의 변경 후 값이며 변경 명단에 복제하지 않는다. ‘—’인 단계도 전표나 검수 기록은 생길 수 있다. 선점·기준점·불일치 세 표는 이 구간에서 DML 0건이다.

|STEP 및 업무|명령 / 사건|원장 행|변경 ID→대상|바뀐 대상의 잔량|미처리 누계|
|---|---|---:|---|---|---:|
|00 초기 데이터|— / —|0|—|—|0|
|01 반입예정 100|— / —|0|—|—|0|
|02 상품도착 100|— / —|0|—|—|0|
|03 반입검수 합격90 / 불합격10|— / —|0|—|—|0|
|04 반입확정 90|1009 / 1010|1|1→S1|S1=90|1|
|05 미인수 불량 10 반송|— / —|0|—|—|1|
|06 적치지시 90|— / —|0|—|—|1|
|07 1차 적치 60|1019 / 1020|2|2→S1, 3→S2|S1=30, S2=60|3|
|08 2차 적치 30|1021 / 1022|2|4→S1, 5→S2|S1=0, S2=90|5|
|09 반출지시 80|— / —|0|—|—|5|
|10 재고예약 80|1026 / 1027|1|6→C1028|C1028=80|6|
|11 재고할당 80|1029 / 1030|2|7→C1028, 8→C1031|C1028=0, C1031=80|8|
|12 피킹지시 80|— / —|0|—|—|8|
|13 1차 피킹 50|1035 / 1036|2|9→S2, 10→C1031, 11→S3, 12→C1037|S2=40, C1031=30, S3=50, C1037=50|12|
|14 반출검수 50 합격|— / —|0|—|—|12|
|15 1차 반출확정 30|1040 / 1041|1|13→S3, 14→C1037|S3=20, C1037=20|14|
|16 자유재고 5 보류|1043 / 1045|0|15→H2|H2=5|15|
|17 2차 피킹 30|1046 / 1047|2|16→S2, 17→C1031, 18→S3, 19→C1037|S2=10, C1031=0, S3=50, C1037=50|19|
|18 추가 반출검수 30 합격|— / —|0|—|—|19|
|19 2차 반출확정 50|1050 / 1051|1|20→S3, 21→C1037|S3=0, C1037=0|21|
|20 보류 5 해제|1053 / 1054|0|22→H2|H2=0|22|

**STEP 13을 한 줄씩 읽기.** 명령 1035, 사건 1036에서 원장 첫 행은 보관장 50개와 확보 50개를 줄여 S2와 C1031을 등록한다. 둘째 행은 출고장 50개와 피킹 확보 50개를 늘려 S3와 C1037을 등록한다. 명단 4행은 한 번의 집합 INSERT로도 등록할 수 있다. 재현 코드는 설명을 위해 행별로 실행한다. STEP 16과 20은 원장 없이 보류 사건에서 H2를 얻는다.

## 3. 대사와 마감의 실제 행 변화

|대상|읽은 change_id|증감 검산|종료 실제량|최초 마감 qty|
|---|---|---|---:|---:|
|S1 입고장|1, 2, 4|90−60−30|0|0|
|S2 보관장|3, 5, 9, 16|60+30−50−30|10|10|
|S3 출고장|11, 13, 18, 20|50−30+30−50|0|0|
|C1028 미할당|6, 7|80−80|0|0|
|C1031 보관장 할당|8, 10, 17|80−50−30|0|0|
|C1037 피킹|12, 14, 19, 21|50−30+30−50|0|0|
|H2 보류|15, 22|5−5|0|0|

|시점|CHANGE|CHECK_CLAIM|BASELINE|DISCREPANCY|
|---|---|---|---|---|
|업무 종료|INSERT 22, 미완료 22|0|0|0|
|작업자 W 선점|읽은 ID 보존|INSERT 7, ACTIVE|0|0|
|정상 대사 완료|UPDATE 22, 미완료 0|DELETE 7|0|0|
|열린 날짜 마감 시도|변화 없음|0|저장 거절|0|
|12월 15일 CLOSED 가정, 전체 수량 일치|완료 22 보존|0|INSERT 7|0|

이 회차의 대사 표 DML은 INSERT 36행, UPDATE 22행, DELETE 7행이다. SQL 호출 횟수와 구별한다. 첫 검산은 기초 0이 확인된 예제다. 기존 키의 기준점 누락은 0으로 추정하지 않는다. 다음 날에는 검증된 기초에 기준일 이후 증감만 더한다. 예를 들어 S2 기초 10에서 다음 날 3개 출하장 이동을 가정하면 기대량은 7이다. 이 마지막 산식은 설명용이다.

## 4. 실패·복구와 설계 선택

|시험|입력과 기대|SQLite 관측|
|---|---|---|
|SIM-01|원장 14행·보류 사건 2건과 관측 잔량 대조|11개 명령마다 일치. 명단 22행, 7키, 잔고 10|
|SIM-02|1035/S2 재등록, 임의 명령 등록 직후 예외|각 경우 22행 유지. 업무 엔진 전체 롤백은 미시험|
|SIM-03|3표 단일 작업자와 4표 작업자에 같은 22행 제공|두 방식 모두 22행 완료. 3표는 별도 복제본의 순차 처리만 비교|
|SIM-04|OPEN과 CLOSED 기준점 생성|OPEN 0행, CLOSED 7행|
|SIM-05|같은 W가 300초에 A→B 재선점. B가 9001·9002를 읽은 뒤 9003 도착|299초 인수 거절, 300초 허용. A 완료 거절, B 완료 후 9003만 미처리|
|SIM-06|5번 만료된 선점의 6번째 인수 시도|STUCK, attempts 5, 불일치 0. 이후 이 시험만 롤백|
|SIM-07|S2 현재고 기대 10·실제 9를 두 번 신고, 할당 기대 0·실제 1도 신고|현재고 차이 −1과 할당 차이 +1의 OPEN 2건. 같은 결과는 중복 생성되지 않음|
|SIM-08|승인 누락 또는 재검산 실패, 이후 M1·가상 정정 사건 9901·재검산 성공|앞 두 경우 해제 거절. 현재고만 RESOLVED, 할당은 OPEN 유지|

오류가 발견된 경우 명단의 완료는 검사 사실만 뜻한다. 업무 통제 해제는 별도 절차다. SIM-07~08은 저장·상태 전이 시험이며 변조 자동 탐지나 실제 사용자 권한 검사는 수행하지 않았다.

**남은 검증.** SQLite 순차 모형은 PostgreSQL 경합·실제 서버 시각·대규모 지연을 입증하지 않는다. 전체 배치 원자성, 이중 작업자, 잠금 대기 뒤 만료, 마감과 다음 날 입력 경합은 별도 시험한다. 실험의 22행에는 할당량과 창고·화주·상품 통제키가 독립 대상으로 등록되지 않는다. 확보 변경으로부터 검사 범위를 확장할 때 추가 키 수와 비용을 다시 측정해야 한다. 실시간 검산과 오류 뷰를 유지한다.

## 5. 재현 방법

아래 Python 블록을 UTF-8로 저장해 Python 3에서 최적화 옵션 없이 실행한다. 외부 DB 접속은 없다. 테스트용 정수 수량, 축약 키와 고정 시간, 관측 잔량 사전을 사용한다. 원본 업무 테이블 변경이나 영구 DDL이 없다.

<details>
<summary>Python 3 · SQLite 재현 코드</summary>

```python
import sqlite3
from collections import defaultdict
db = sqlite3.connect(':memory:')
q = db.execute
db.executescript("""
create table stock_change(id integer primary key, cmd int, k text, done text,
 unique(cmd,k));
create table stock_check_claim(k text primary key, worker text, token text,
 expires int, tries int, state text);
create table stock_baseline(k text primary key, day text, qty int);
create table stock_discrepancy(id integer primary key, k text, rule text,
 expected int, actual int, status text, approver text, correction int);
create unique index one_open on stock_discrepancy(k,rule) where status='OPEN';
""")
# step, command, event, [slice, commitment, physical delta, commitment delta], observed balances
rows = [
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
    [20,1053,1054,[],{"H2":0}],
]
expected = defaultdict(int)
actual = {}
def add(cmd,k):
    q("insert into stock_change(cmd,k) values(?,?) on conflict(cmd,k) do nothing",(cmd,k))
def count(table):
    return q('select count(*) from '+table).fetchone()[0]
for step,cmd,event,legs,obs in rows:
    delta = defaultdict(int)
    for s,c,hand,comm in legs:
        if hand: delta['S'+str(s)] += hand
        if comm: delta['C'+str(c)] += comm
    if event in (1045,1054): delta['H2'] = {1045:5,1054:-5}[event]
    assert delta.keys()==obs.keys()
    with db:
        for k,d in delta.items():
            add(cmd,k)
            expected[k]+=d
        actual.update(obs)
        assert actual==expected
    print(step,count('stock_change'),dict(delta))
assert count('stock_change')==22 and len(actual)==7 and actual['S2']==10
with db:
    add(1035,'S2')
assert count('stock_change')==22
try:
    with db:
        add(9999,'S2')
        raise ValueError()
except ValueError:
    assert count('stock_change')==22
def claim(k,token,now):
    q("""update stock_check_claim set state='STUCK'
         where k=? and expires<=? and tries>=5""",(k,now))
    return q("""insert into stock_check_claim values(?,'W',?,?,1,'ACTIVE')
        on conflict(k) do update set token=excluded.token,expires=excluded.expires,
        tries=tries+1 where expires<=? and state='ACTIVE' and tries<5""",
        (k,token,now+300,now)).rowcount
def finish(k,token,now,ids):
    with db:
        ok=q("""delete from stock_check_claim where k=? and token=?
            and state='ACTIVE' and expires>?""",(k,token,now)).rowcount
        if not ok: return False
        for i in ids:
            n=q("update stock_change set done=? where id=? and k=? and done is null",
                (token,i,k)).rowcount
            if n!=1: raise ValueError('lost row')
        return True
def pending(k):
    return [i for i, in q("select id from stock_change where k=? and done is null",(k,))]
# Three-table comparison: same pending set, one worker, no claim table
alt = sqlite3.connect(':memory:')
db.backup(alt)
alt.execute('drop table stock_check_claim')
with alt:
    for k in sorted(actual):
        assert actual[k]==expected[k]
        alt.execute("update stock_change set done='single' where k=? and done is null",(k,))
assert alt.execute("select count(*) from stock_change where done is not null").fetchone()==(22,)
alt.close()
for k in sorted(actual):
    assert claim(k,k+'-1',0)==1
assert count('stock_check_claim')==7
for k in sorted(actual):
    assert finish(k,k+'-1',1,pending(k))
assert not count('stock_check_claim') and not count('stock_discrepancy')
assert q("select count(*) from stock_change where done is not null").fetchone()[0]==22
def close(day,status):
    if status!='CLOSED' or actual!=expected: return False
    with db:
        for k,v in actual.items():
            q("""insert into stock_baseline values(?,?,?) on conflict(k) do update
            set day=excluded.day,qty=excluded.qty where excluded.day>day""",(k,day,v))
    return True
assert not close('2026-12-15','OPEN') and not count('stock_baseline')
assert close('2026-12-15','CLOSED') and count('stock_baseline')==7
print('normal',list(q('select * from stock_baseline order by k')))
# Independent fault probes after the normal run
add(9001,'S2')
assert claim('S2','A',0)
seen=pending('S2')
add(9002,'S2')
assert not claim('S2','B',299) and claim('S2','B',300)
# B reads both pending rows. A third change arrives after this read.
seen_b=pending('S2')
add(9003,'S2')
assert not finish('S2','A',301,seen) and len(pending('S2'))==3
assert finish('S2','B',302,seen_b) and len(pending('S2'))==1
for i in range(5):
    assert claim('S2','try'+str(i),1000+300*i)
assert not claim('S2','six',2500)
assert q('select state,tries from stock_check_claim').fetchone()==('STUCK',5)
assert not count('stock_discrepancy')
print('late change retained, expired token rejected, STUCK after 5')
db.rollback() # discard the isolated STUCK trial
assert not count('stock_check_claim') and len(pending('S2'))==1
base=q("select qty from stock_baseline where k='S2'").fetchone()[0]
def detect(rule,want,got):
    if want!=got:
        q("""insert into stock_discrepancy(k,rule,expected,actual,status)
          values('S2',?,?,?,'OPEN') on conflict(k,rule) where status='OPEN' do nothing""",
          (rule,want,got))
        assert q("""select expected,actual from stock_discrepancy
          where k='S2' and rule=? and status='OPEN'""",(rule,)).fetchone()==(want,got)
detect('ON_HAND',base,9)
detect('ON_HAND',base,9)
detect('ALLOCATED',0,1)
assert count('stock_discrepancy')==2
def resolve(rule,manager,event,recheck):
    if not (manager and event and recheck): return 0
    return q("""update stock_discrepancy set status='RESOLVED',approver=?,correction=?
       where k='S2' and rule=? and status='OPEN'""",(manager,event,rule)).rowcount
assert not resolve('ON_HAND',None,9901,True)
assert not resolve('ON_HAND','M1',9901,False)
assert resolve('ON_HAND','M1',9901,True)
assert q("select rule from stock_discrepancy where status='OPEN'").fetchall()==[('ALLOCATED',)]
print('one rule resolved, ALLOCATED remains open')
```

</details>

[위키 지침](../wiki/운영지침.md)과 [지식 지도](../wiki/index.md)를 확인하고 시나리오엔진, 개발현황, 미결사항에 연결했다.
