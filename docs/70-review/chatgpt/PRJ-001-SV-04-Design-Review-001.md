---
project: PRJ-001
id: SV-04-REVIEW-001
date: 2026-12-19
status: review
baseline: 6711e6281471cd2bfc1ae9f0158f4d39aa0ef255
---
# SV-04 변경분 대사 데이터 모델 독립 검토 001

**판정은 수정 후 재검토다.** A7 업무 테이블은 유지한다. 병렬 작업자와 만료 후 인수인계가 필요한 최종안에는 별도 대사 테이블 4개를 권고한다. 단일 작업자 실험에서는 선점 표를 뺀 3개로 비용을 비교할 수 있다. 영구 DDL, 엔진 변경, 실시간 검산 축소, 업무 차단은 승인되지 않았다.

[ADR-DEV-022 D1~D7 및 부록 A](../../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md) · [SV-03 결과](../../50-results/PRJ-001-SV-03-result.md) · [실험 코드](../../../app/labs/sql_verification/sv03_lab.rb) · [동시성 시험](../../../app/labs/sql_verification/sv03_pg_test.rb) · [엔진](../../../app/prj001/lib/business_engine.rb) · [출하](../../../app/prj001/lib/shipping.rb)

## 1. 대화에서 정리한 결정과 현재 위치

- **목적**은 출하·이동 때마다 전체 이력을 합산하는 비용을 줄이고, 누락이나 변조를 언제 발견하는지 설명할 수 있게 하는 것이다. [SV-02](../../50-results/PRJ-001-SV-02-result.md)에서 PostgreSQL EX-007 시험 검산은 462→441회, 전체는 1,214→1,193회다. 업무 트랜잭션은 705회 그대로다. 21회 절감을 엔진 성능 개선으로 해석하지 않는다.
- **사용자 승인**은 [G3·PQ2 A안](../../00-Development-Guide.md)이다. 현재고 500만 구획, 일 신규 커밋 통합원장 100만 행 이상에 예약·할당을 포함한다. 물리 수불은 별도 집계한다. 154만 행은 가상 비율 예시였다. 선적재와 예열, 롤백, 기존 결과 재생은 신규 실적에서 제외한다. [P08 검토서 H1 후속 결정](PRJ-001-P08-Design-Review-001.md)과 [PR 40](https://github.com/smg10djr/PRJ-001/pull/40)을 함께 본다. H2~H3·M1~M4와 본시험 합격선은 남아 있다.
- **진행 순서**는 사용자 요청에 따라 SV-04 모델 검토를 먼저 기록하고 Claude Code의 [SV-05](../../40-tasks/PRJ-001-SV-05-prompt.md) 실측을 독립 검토하는 것이다. 기준 main에서 T08·T09 결과를 확인하지 못했다. 로컬 진행을 완료로 집계하지 않는다. D1~D7 방향을 유지하며 15분 대사·30분 경보는 잠정값이다.

## 2. 테이블 수를 결정하는 기준

|테이블|한 행의 의미와 키|분리할 이유|
|---|---|---|
|STOCK_CHANGE|한 명령에서 바뀐 한 대상. UK(command_id,key_type,key_id)|같은 대상의 두 번째 변경이 대사 도중 도착할 수 있다. 읽은 change_id만 완료한다.|
|STOCK_CHECK_CLAIM|한 대상의 현재 처리권. PK(key_type,key_id)|대기 행 여러 개를 한 작업자가 처리한다. 완료하면 삭제하므로 기준점과 생명주기가 다르다.|
|STOCK_BASELINE|마감일까지 검증한 대상별 기준 수량. PK(key_type,key_id)|작업자가 없어도 남아야 한다. 지금의 잔액을 과거 기준값으로 복사하면 같은 오류가 양쪽에 반영될 수 있다.|
|STOCK_DISCREPANCY|발견부터 해제까지 보존할 불일치 한 건. PK(discrepancy_id)|복수 규칙의 증거와 관리자 승인 이력이 필요하다. 열린 건 존재로 표시하고 별도 통제 표는 추가하지 않는다.|

**A7 재사용 범위.** COMMAND_RECEIPT는 명령 식별, WORK_EVENT는 사건·보류 증감, STOCK_LEDGER는 물리·확보 증감, STOCK_SLICE와 STOCK_COMMITMENT는 현재값을 공급한다. 원장 번호만 높여 가면 늦게 커밋된 작은 번호가 빠진다. 보류·해제는 원장 0행도 가능하다. 원장 한 행에 완료 플래그 하나를 두면 피킹의 구획 검사와 확보 검사 진행을 독립적으로 나타낼 수 없다.

**축소안 비교.** 단일 작업자 3표안은 중복 실행 방지와 장애 후 재시작을 외부에서 보장하는 실험으로 제한한다. 병렬 3표안도 선점과 기준점을 한 대상 상태 표에 합치면 가능하다. 이때 마감 전 신규 키의 기준점 부재, 선점만 해제하는 갱신, 기준점 교체와의 경합이 추가된다. 같은 부하에서 쓰기량·잠금 대기 개선이 확인될 때 다시 비교한다. 2표로 줄이면서 기준점까지 빼면 과거 전체 합산 비용이 남는다. 업무 화면을 테이블마다 만들 필요는 없다.

## 3. EX-007 재현과 용량 산정

[EX-007 행 추적](../../50-results/PRJ-001-EX-007-Row-Trace.md)에서 필요한 열만 뽑아 실험 코드 51~65행의 등록 SQL에 바인드했다. 현행 실험은 한 명령 안에서 같은 종류·ID를 한 번만 등록한다.

|단계|통합원장 행|변경 등록 행|대상|
|---|---:|---:|---|
|04 반입확정|1|1|구획 1|
|07·08 적치 두 번|4|4|각각 구획 1과 2|
|10 예약|1|1|확보 1028|
|11 할당|2|2|확보 1028과 1031|
|13·17 피킹 두 번|4|8|각각 구획 2·3과 확보 1031·1037|
|15·19 출하 두 번|2|4|각각 구획 3과 확보 1037|
|16·20 보류·해제|0|2|보류 대상 구획 2|
|합계|14|22|11개 명령, 전체 기간 중복 제거 시 7키|

예를 들어 STEP 13은 50개를 한 번 피킹한다. 원장 2행의 현재고와 확보수량이 모두 바뀌므로 4키가 생긴다. 미처리 22행을 한 번에 읽었다면 7키로 묶어 검산할 수 있지만 완료 표시는 읽은 행에만 적용한다. 이후 같은 키의 신규 행이 들어오면 다음 회차에 남긴다.

**D5 산정 보완.** 100만 통합원장 행을 24시간 균등 분배하면 15분 평균 약 10,417행이고 8시간이면 31,250행이다. 어느 값도 대기 명단 최대치가 아니다. 등록 행 수는 명령별 고유 대상 수의 합이다. EX-007의 22/14를 운영 환산에 쓰지 않는다. 등록 SQL 1회가 여러 행을 만든다. [SV-03](../../50-results/PRJ-001-SV-03-result.md)의 737→748은 해당 실험의 SQL 횟수다. 실행시간 증가율이나 SV-02의 TX 705와 직접 비교하지 않는다.

## 4. 물리 설계 전에 고칠 사항

|번호|반례 또는 미결|권고와 통과 조건|
|---|---|---|
|H1 선점 세대|작업자 W가 만료 후 같은 이름으로 재선점하면 과거 W의 완료 요청이 새 선점을 지울 수 있다. 삭제 후 attempts도 다시 1이다.|매 선점마다 재사용하지 않는 claim_token을 발급한다. 완료·실패 모두 대상, 토큰, ACTIVE, 유효기한을 확인한다. 판정 시각을 잠금 대기 후 다시 확인한다. 영향 행이 부족하면 결과 저장·완료 표시까지 같은 트랜잭션에서 롤백한다. 5회 만료 건은 재선점문에서도 제외해 STUCK 처리와 경쟁해도 6회째로 넘어가지 않게 한다.|
|H2 불일치 식별|D7은 실행·대상·규칙 단위 재생을 요구하지만 부록 A에는 실행·규칙 열이 없다. 같은 구획의 현재고와 할당 오류를 각각 열면 두 번째가 거절된다.|규칙별 관리 시 OPEN 유일키에 rule_code를 넣고 실행 식별자와 지문으로 재처리를 대조한다. 동일 실행·동일 결과는 재생, 다른 결과는 충돌이다. 실행별 증거를 모두 남길 필요가 있으면 별도 이력 비용을 먼저 결정한다. 한 규칙 해제 후 다른 OPEN이 남으면 표시를 유지한다.|
|H3 검사 범위|SLICE·COMMIT·HOLD만으로 allocated_qty와 창고·화주·상품 복합 통제키가 완전히 검산되지 않는다. 예약·할당은 현재고 증감 0이어도 영향을 준다.|확보 변경에서 관련 구획과 통제 범위를 도출한다. 복합키를 손실 없이 표현하고 화주만 다른 두 데이터의 분리를 시험한다. 커밋 당시 영향을 받은 양쪽을 포함한다. 확정 전 오류 뷰와 실시간 검산을 유지한다.|
|M1 기준점|마감일 FK만으로 CLOSED를 보장하지 못한다. 기준일 이전 이력이 있는 키의 기준점 누락과 마감 후 신규 키는 다르다.|닫힌 날과 검증된 누적값을 같은 기준으로 확인한다. 이후 변경을 제외한 기준값에 이후 증감만 한 번 더한다. 기존 키의 누락은 재검산, 신규 키만 근거 확인 뒤 0으로 시작한다. HOLD의 qty와 hold_qty 중 기준값 한 곳을 명시한다.|
|M2 처리 지연|항상 작은 키부터 100건을 뽑으면 재등록이 많은 키가 뒤쪽을 밀 수 있다.|오래된 미처리 행 우선 후보 선정과 일관된 잠금 순서를 분리한다. 101번째 키의 최대 대기, 등록/완료 행 수, 미처리 고유 키, STUCK 수를 측정한다. captured_at 기준 경과와 커밋 후 지연을 구분한다.|
|M3 보존·복구|완료 행과 증거가 계속 누적된다. 명단 밖 직접 변경은 변경분 대사만으로 발견되지 않는다.|완료 행 보존 기간과 제거 후 재생 방지 근거를 결정한다. 미처리·미해결 증거를 보존하고 독립 전수 검산을 유지한다. 누락 발견 시 영향 기간 재대사와 기존 검산 복귀를 시험한다.|

## 5. 재현 결과와 다음 작업

Python 3 표준 sqlite3 메모리 DB에서 아래 코드를 실행했다. SV04-R1은 등록 22행·7키와 동일 입력 재등록 후 불변을 확인했다. R2는 만료 후 이름 재사용 시 토큰 조건을 둔 삭제 0행, 기존 조건 삭제 1행을 확인했다. R3는 현행 부분 유일키에 서로 다른 규칙을 넣어 두 번째 등록 거절을 확인했다. R2·R3는 축소 반례로 PostgreSQL 두 세션 결과가 아니다. 영구 표, 엔진, CI는 변경하지 않았다.

다음 단계는 SV-05의 출하 읽기량·지연과 오류 탐지 시점을 검토하고, 별도 격리 시험에서 동일 시드로 등록 전후 지연·WAL·완료 갱신 비용·적체 회복을 비교하는 것이다. 작업자 중단, 동일 이름 재기동, 다섯 번째 만료, 마감 중 새 거래, 열려 있는 두 오류를 PostgreSQL에서 다시 확인한다. 검산 대체 여부는 이 결과와 별도 승인에 따른다.

<details>
<summary>재현 코드 · Python 3에서 실행</summary>

```python
import sqlite3
db = sqlite3.connect(":memory:")
db.executescript("""
create table work_event(event_id,command_id,hold_id);
create table stock_hold(hold_id,slice_id);
create table stock_ledger(event_id,slice_id,commitment_id,on_hand_delta,commitment_delta);
create table lab_change(key_type,key_id,command_id,captured_at,unique(command_id,key_type,key_id));
insert into WORK_EVENT values(1010,1009,NULL);
insert into STOCK_LEDGER values(1010,1,NULL,90,0);
insert into WORK_EVENT values(1020,1019,NULL);
insert into STOCK_LEDGER values(1020,1,NULL,-60,0);
insert into STOCK_LEDGER values(1020,2,NULL,60,0);
insert into WORK_EVENT values(1022,1021,NULL);
insert into STOCK_LEDGER values(1022,1,NULL,-30,0);
insert into STOCK_LEDGER values(1022,2,NULL,30,0);
insert into WORK_EVENT values(1027,1026,NULL);
insert into STOCK_LEDGER values(1027,NULL,1028,0,80);
insert into WORK_EVENT values(1030,1029,NULL);
insert into STOCK_LEDGER values(1030,NULL,1028,0,-80);
insert into STOCK_LEDGER values(1030,2,1031,0,80);
insert into WORK_EVENT values(1036,1035,NULL);
insert into STOCK_LEDGER values(1036,2,1031,-50,-50);
insert into STOCK_LEDGER values(1036,3,1037,50,50);
insert into WORK_EVENT values(1041,1040,NULL);
insert into STOCK_LEDGER values(1041,3,1037,-30,-30);
insert into STOCK_HOLD values(1044,2);
insert into WORK_EVENT values(1045,1043,1044);
insert into WORK_EVENT values(1047,1046,NULL);
insert into STOCK_LEDGER values(1047,2,1031,-30,-30);
insert into STOCK_LEDGER values(1047,3,1037,30,30);
insert into WORK_EVENT values(1051,1050,NULL);
insert into STOCK_LEDGER values(1051,3,1037,-50,-50);
insert into WORK_EVENT values(1054,1053,1044);
""")
for repeat in range(2):
    for cmd, in db.execute("select distinct command_id from work_event"):
        db.execute("""
      INSERT INTO lab_change(key_type, key_id, command_id, captured_at)
      SELECT key_type, key_id, :cmd, 't' FROM (
        SELECT 'SLICE' AS key_type, l.slice_id AS key_id FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
         WHERE e.command_id = :cmd AND l.on_hand_delta <> 0
        UNION SELECT 'COMMIT', l.commitment_id FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
         WHERE e.command_id = :cmd AND l.commitment_delta <> 0
        UNION SELECT 'HOLD', h.slice_id FROM work_event e JOIN stock_hold h ON h.hold_id = e.hold_id
         WHERE e.command_id = :cmd) k
      WHERE true
      ON CONFLICT (command_id, key_type, key_id) DO NOTHING
        """, {"cmd":cmd})
    print(db.execute("select key_type,count(*),count(distinct key_id) from lab_change group by key_type").fetchall())
print(db.execute("select count(*),sum(on_hand_delta<>0),sum(on_hand_delta) from stock_ledger").fetchone())
db.executescript("""
create table claim(k primary key,worker,until_s,token);
insert into claim values (2,'W',300,'A');
update claim set until_s=601, token='B' where k=2 and until_s<301;
""")
for cond in [" and token='A'", ""]:
    print(db.execute("delete from claim where k=2 and worker='W' and until_s>=302"+cond).rowcount)
db.executescript("""
create table issue(kind,id,rule,status);
create unique index one_open on issue(kind,id) where status='OPEN';
insert into issue values('SLICE',2,'ON_HAND','OPEN');
""")
try:
    db.execute("insert into issue values('SLICE',2,'ALLOCATED','OPEN')")
except sqlite3.IntegrityError:
    print("second rule rejected")
```

</details>

[위키 운영지침](../../wiki/운영지침.md)과 [지식 지도](../../wiki/index.md)를 확인하고 시나리오엔진·개발현황·미결사항과 작업 일지에 연결했다.
