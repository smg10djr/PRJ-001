---
project: PRJ-001
id: DB-001
status: proposed
version: "1.0"
date: 2026-12-15
stack: [Oracle 19c, Rails 8]
tags: [PRJ-001, WMS, Oracle, physical-model, verification]
---
# PRJ-001-DB-001 — 7개·8개 공통 재고 엔진 물리 모델 비교

기준: [[PRJ-001-Inventory-Engine-Simplification-v2.3]], [[PRJ-001-Integrated-ERD-v1.0]], [[PRJ-001-Inventory-Engine-v2.0]]. 반입 V1.2 승인 범위는 유지하고 반출 V1.3 및 통합 후보의 변경 영향을 검토한다. 이 노트는 물리 모델 비교 제안이며 기존 ADR을 변경하지 않는다.

## 1. 결론 및 비교 계약

8개 A를 구현 우선 후보로 유지한다. 7개 B는 이동 단위의 데이터 삽입량이 작지만 원장 조회 및 기존 SHIPMENT 관계가 달라진다. 이번 실험은 동등한 업무를 비교한다. 7개가 우수하다는 실측 결론은 없다.

|엔터티|A8|B7|한 행의 의미|
|---|---|---|---|
|STOCK_SLICE|O|O|한 구획의 식별·현재고|
|STOCK_COMMITMENT|O|O|주문상세·구획별 확보잔량|
|STOCK_COMMITMENT_TXN|O|O|한 확보행의 증감|
|STOCK_AVAIL_CTRL|O|O|센터·화주·상품 K 단위 잠금/미할당 집계|
|STOCK_HOLD|O|O|한 보류 사실|
|COMMAND_RECEIPT|O|O|요청 한 건, 멱등키 및 결과|
|WORK_EVENT|O|O|A: 사건 헤더, B: 단일 출발·도착 이동|
|STOCK_LEDGER|O|VIEW|한 구획의 부호 수불|

A와 B 모두 V_STOCK_LEDGER(공통 조회 계약)를 제공한다. 업무 전표, 기준정보 및 일·월마감은 엔진 개수에서 제외한다. SQL 실습에는 기준정보 5개와 OUTBOUND_LINE 테스트 대역을 추가한다. 따라서 물리 CREATE TABLE은 A 14개, B 13개다. 테스트 대역의 출고·취소 누계는 실제 승인/증빙 이력을 대체하지 않는다.

```mermaid
erDiagram
    STOCK_AVAIL_CTRL ||..o{ STOCK_SLICE : K
    STOCK_AVAIL_CTRL ||..o{ STOCK_COMMITMENT : K
    OUTBOUND_LINE ||..o{ STOCK_COMMITMENT : 확보
    STOCK_SLICE o|..o{ STOCK_COMMITMENT : 구획
    STOCK_SLICE ||..o{ STOCK_HOLD : 보류
    COMMAND_RECEIPT ||..o{ WORK_EVENT : 사건
    WORK_EVENT ||--|{ STOCK_LEDGER : 원장
    STOCK_SLICE ||..o{ STOCK_LEDGER : 수불
    STOCK_COMMITMENT o|..o{ STOCK_LEDGER : 귀속
    COMMAND_RECEIPT ||..o{ STOCK_COMMITMENT_TXN : 명령
    STOCK_COMMITMENT ||..o{ STOCK_COMMITMENT_TXN : 증감
    WORK_EVENT o|..o{ STOCK_COMMITMENT_TXN : 연계
```

```mermaid
erDiagram
    STOCK_AVAIL_CTRL ||..o{ STOCK_SLICE : K
    STOCK_AVAIL_CTRL ||..o{ STOCK_COMMITMENT : K
    OUTBOUND_LINE ||..o{ STOCK_COMMITMENT : 확보
    STOCK_SLICE o|..o{ STOCK_COMMITMENT : 구획
    STOCK_SLICE ||..o{ STOCK_HOLD : 보류
    COMMAND_RECEIPT ||..o{ WORK_EVENT : 사건
    STOCK_SLICE o|..o{ WORK_EVENT : 출발
    STOCK_SLICE o|..o{ WORK_EVENT : 도착
    STOCK_COMMITMENT o|..o{ WORK_EVENT : 출발확보
    STOCK_COMMITMENT o|..o{ WORK_EVENT : 도착확보
    COMMAND_RECEIPT ||..o{ STOCK_COMMITMENT_TXN : 명령
    STOCK_COMMITMENT ||..o{ STOCK_COMMITMENT_TXN : 증감
    WORK_EVENT o|..o{ STOCK_COMMITMENT_TXN : 연계
```

## 2. 물리 표준과 식별자

K=(WAREHOUSE_ID, OWNER_ID, PRODUCT_ID). ID NUMBER(19), 수량 NUMBER(18,3) 기준단위. DATE 업무일자(자정), TIMESTAMP(6) 반영시간. 운영 시 시각 UTC 저장·센터 시간대 업무일자 산출 계약을 별도 확정한다. SQL fixture는 숫자 고정 ID와 테스트 문자열을 쓰며 운영에는 sequence/발번기 및 정규화한 payload의 SHA-256을 사용한다. 소수 정밀도와 반올림은 상품/UOM 정책에서 검증한다.

|테이블|PK|UK/핵심 FK|
|---|---|---|
|STOCK_SLICE|SLICE_ID|UK(K, LOCATION_ID, LOT_ID, STOCK_STATUS), UK(SLICE_ID,K), FK(K), FK(LOCATION_ID,WAREHOUSE_ID), FK(LOT_ID,PRODUCT_ID)|
|STOCK_COMMITMENT|COMMITMENT_ID|UK(OUTBOUND_LINE_ID,SLICE_ID), UK(COMMITMENT_ID,SLICE_ID), FK(OUTBOUND_LINE_ID,K), FK(SLICE_ID,K), FK(K)|
|STOCK_COMMITMENT_TXN|TXN_ID|UK(COMMAND_ID,SEQ_NO), FK(COMMITMENT_ID), 선택 EVENT_ID|
|STOCK_AVAIL_CTRL|K|기준정보 FK|
|STOCK_HOLD|HOLD_ID|SLICE_ID, 생성·해제 COMMAND_ID|
|COMMAND_RECEIPT|COMMAND_ID|UK(SOURCE_SYSTEM,REQUEST_KEY)|
|WORK_EVENT|EVENT_ID|UK(SOURCE_SYSTEM,SOURCE_KEY), COMMAND_ID, ORIGINAL_EVENT_ID; B는 양쪽 구획 및 (확보ID,구획ID) FK|
|STOCK_LEDGER(A)|EVENT_ID,LEG_NO|SLICE_ID, 선택 (COMMITMENT_ID,SLICE_ID) FK|

Oracle 복합 UK는 일부 NULL이어도 나머지 비NULL 키의 동일 조합을 중복 허용하지 않는다. 따라서 LOT=NULL 구획, SLICE_ID=NULL 미할당 행을 각각 1개만 허용할 수 있다. 복합 FK는 일부 NULL이면 검증이 우회될 수 있으므로 K NOT NULL, 단계/구획 NULL CHECK, 별도 구획 FK를 둔다. SQLite의 NULL UK는 다르므로 Oracle 전용 시험으로 분리했다.

```sql
CHECK (ON_HAND_QTY >= 0 AND ALLOCATED_QTY >= 0
       AND ALLOCATED_QTY <= ON_HAND_QTY)
CHECK ((COMMITMENT_STAGE='UNALLOCATED' AND SLICE_ID IS NULL)
       OR (COMMITMENT_STAGE IN ('ALLOCATED','PICKED') AND SLICE_ID IS NOT NULL))
```

구획 ID와 확보 행의 주문/구획/단계는 불변. 잔량 0의 행을 삭제하지 않는다. DB FK가 불변성을 자동 보장하지 않으므로 쓰기 권한과 서비스 계약으로 차단한다. 제약조건 이름은 실습에서 일부 자동명으로 두었으나 운영 DDL은 명명 표준을 적용한다. 선택 FK 인덱스도 실제 삭제/갱신 및 조회 패턴 기준으로 추가 검토한다.

## 3. A/B의 결정적 차이

피킹 50개(보관구획 2 → 대기구획 3, 주문 점유도 이동):

|A8 WORK_EVENT|A8 STOCK_LEDGER|
|---|---|
|E3 PICK|E3/1 S2 C2 -50|
| |E3/2 S3 C3 +50|

|B7 WORK_EVENT|FROM|TO|FROM_COMMITMENT|TO_COMMITMENT|QTY|
|---|---|---|---|---|---:|
|E3 PICK|S2|S3|C2|C3|50|

B는 두 원장행을 UNION ALL VIEW로 파생한다. A도 비교를 위해 이벤트와 원장을 JOIN한 동일 열의 VIEW를 제공한다. 증가·감소를 구분하지 않고 부호를 합산하면 내부 이동은 센터 총합 0이다. 내부 이동은 작업실적 집계에서 양쪽을 더하면 안 되며 한쪽 수량만 집계한다.

기존 SHIPMENT.EVENT_ID UK는 A에서 자연스럽게 유지. B에서는 SHIPMENT_LINE.EVENT_ID UK (한 상세=한 구획/확보의 한 출고 사건)로 옮기고 SHIPMENT는 COMMAND_ID 및 전표로 묶는 후보를 택한다. 한 상세가 여러 사건을 가리켜야 하면 상세 분할 또는 링크 테이블이 필요하다. RECEIPT_LINE.EVENT_ID는 단일 인수 사건이라는 승인 규칙 유지. OUTBOUND_CHECK/SHIPMENT_LINE/WAREHOUSE_TASK_LINE의 ALLOCATION_ID는 COMMITMENT_ID로 바꾸고 주문·구획·PICKED 단계 및 검수 사용량을 검증한다. 이러한 업무 DDL은 현재 엔진 실험에 포함되지 않는다.

## 4. 동일 업무 시나리오 및 정합성 검증

|단계|입고장|보관장|대기장|총보유|미할당|피킹전|피킹후|보류|신규 가용|
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
|인수 100|100|0|0|100|0|0|0|0|0|
|적치 100|0|100|0|100|0|0|0|0|100|
|예약 80|0|100|0|100|80|0|0|0|20|
|할당 80|0|100|0|100|0|80|0|0|20|
|피킹 50|0|50|50|100|0|30|50|0|20|
|출고 30|0|50|20|70|0|30|20|0|20|
|보류 5|0|50|20|70|0|30|20|5|15|
|피킹 20 취소|0|50|20|70|0|30|0|5|15|
|복귀 20|0|70|0|70|0|30|0|5|35|
|보류 해제|0|70|0|70|0|30|0|0|40|
|자유재고 10 이동|10|60|0|70|0|30|0|0|30|
|해당 이동 역분개|0|70|0|70|0|30|0|0|40|

출고30+취소20+확보30=최초 요청80. 마지막 두 단계는 보유만 바꾸는 자유재고 이동 및 전체 역분개 예제다. 취소 후 복귀 전 대기장 20의 귀속은 외부 복귀 작업에서 관리해야 하며 이 실험은 해당 작업 증빙을 구현하지 않는다. 보류는 행 전체 해제만 시연한다. 주문 출고 검수, 미예약 취소 승인, 부분 역분개 및 동시 정정 한도는 추후 서비스 시험으로 남긴다.

V_INVARIANT_ERRORS는 아래 일곱 종류를 검출한다. 정상 결과 0건을 단계마다 확인한다.

|코드|검증|
|---|---|
|R1_LEDGER|구획별 수불 순증감=현재 보유 (기초0 기준)|
|R2_ALLOCATION|구획별 확보 잔량 합계=점유 캐시|
|R3_HISTORY|확보행 이력 증감 합계=OPEN_QTY|
|R4_UNALLOC|K별 미할당 합계=제어행|
|R5_ORDER_LIMIT|확보+유효출고+취소<=요청 (테스트 누계)|
|R6_HOLD|보류+점유<=보유|
|R7_STAGE|활성 확보의 위치·상태 정책|

원장과 잔고를 같은 방향으로 동시에 잘못 변경하는 오류는 R1만으로 잡히지 않는다. A의 원장 없는 이벤트, 이동의 반대편 누락, B의 일반 이동에서 K·LOT 불일치, 서로 다른 주문의 피킹 귀속, 검수 소진 초과, 역분개 반복은 별도 명령 검증이 필요하다. R6의 수량 검증만으로 물리적으로 동일 물량의 중복 보류를 완전히 판별할 수 없다. 사용자/시스템이 보류 대상 물량을 정확히 식별해야 한다.

## 5. 동시성 및 멱등성 계약

잠금 순서 후보: COMMAND_RECEIPT 멱등키 → 마감 게이트(도입 시) → 전체 K 정렬 → 업무행 타입·ID 순 → STOCK_SLICE ID순 → STOCK_COMMITMENT ID순 → 작업/검수/보류. 전체 쓰기 경로가 같은 순서를 따라야 한다. V1.3과 V2.0 잠금 규약은 달랐으므로 이 선택은 승인 대상. 초기에는 정상 피킹/출고도 K 잠금. 모든 대상이 잠긴 뒤 다시 조회. 집합 변경 시 롤백하고 다시 계획.

```sql
SELECT UNALLOC_RESERVED_QTY FROM STOCK_AVAIL_CTRL
 WHERE WAREHOUSE_ID=:w AND OWNER_ID=:o AND PRODUCT_ID=:p FOR UPDATE;
-- 별도 새 SELECT: 잠금을 기다리는 동안 이전 조회 수량은 달라질 수 있음
SELECT RAW_AVAILABLE FROM V_AVAILABILITY
 WHERE WAREHOUSE_ID=:w AND OWNER_ID=:o AND PRODUCT_ID=:p;
```

가용 원값 <0은 약속 부족 경보이며 화면 표시만 0으로 제한. 예약 신규/증량은 충분한 가용과 주문 한도를 검증한다. 지정 LOT는 전체 가용 및 조건 구획 여유를 함께 검증하고 즉시 할당. 피킹은 출발·도착 동일 K/LOT, 출발 확보량, 작업잔량과 도착 위치 검증. 잔고 조건 UPDATE 영향행=1 확인. 출발과 도착, 이벤트/원장, 확보 변경·이력, 작업 결과, 명령 결과 모두 같은 트랜잭션. 별도 서비스의 COMMIT 금지.

```sql
UPDATE STOCK_SLICE SET ON_HAND_QTY=ON_HAND_QTY-:q,
 ALLOCATED_QTY=ALLOCATED_QTY-:q, UPDATED_AT=SYSTIMESTAMP
 WHERE SLICE_ID=:from_id AND :q>0 AND ON_HAND_QTY>=:q AND ALLOCATED_QTY>=:q;
```

특정 주문의 확보량 검증은 별개 필수. UK 충돌 처리: 신규 구획은 K 잠금 후 업무키 조회/생성; 다른 경로의 경쟁 INSERT는 DUP_VAL_ON_INDEX 후 기대 UK로 재조회하며 다른 제약 위반은 전달. 요청키 충돌은 성공한 기존 명령을 읽고 hash와 요청 주체/권한 확인 후 같은 결과 반환; 내용이 다르면 거절. 이 단계는 시험 DML에서 완성된 프로덕션 서비스로 구현되지 않았다. 테스트에서는 UK 중복 거절만 검사한다. 동일 원사건 역분개 누적량도 원사건 및 관련 구획/확보 잠금 아래 확인한다.

2세션 경쟁 시험: fixture 완료 후 common/06_race_setup.sql을 한 번 실행. 세션 A에서 @06_reserve_race.sql 3 103 실행 후 커밋하지 않는다. 동일 스키마 세션 B에서 @06_reserve_race.sql 4 104 실행 → K 잠금 대기. A COMMIT 시 B는 0 가용 재조회 후 -20030으로 종료·롤백. A ROLLBACK 시 B는 40 예약 가능, 수동 COMMIT. 각 경우는 새 fixture에서 반복. 같은 상품의 재고조정/보류와 예약, 취소와 확정, 동일 구획 생성은 별도 2세션 시험. 잠금 대기 후 과거 가용값을 재사용하지 않는다.

## 6. 인덱스 및 대용량 조회

|조회|A8|B7|
|---|---|---|
|현재고 K|STOCK_SLICE 업무 UK 선두 K|동일|
|구획별 수불|LEDGER(SLICE_ID,EVENT_ID) + EVENT PK|EVENT(FROM_SLICE_ID,EFFECTIVE_DATE), (TO_SLICE_ID,EFFECTIVE_DATE)|
|일수불 전체|EVENT(EFFECTIVE_DATE,EVENT_ID) + LEDGER PK; leg 일자 복제 검토|일자 기반 scan/partition pruning; 일자 단독 인덱스도 후보|
|명령 추적|WORK_EVENT(COMMAND_ID)|동일|
|활성 보류|HOLD(SLICE_ID,RELEASED_AT)|동일|
|미할당|COMMITMENT(K,STAGE)|동일|

B에서 출발/도착이 별도 컬럼이므로 동일 구획 조회는 UNION ALL 두 분기 접근. A는 단일 구획 컬럼이 있으나 일자 필터는 JOIN이 필요. A에서 EFFECTIVE_DATE를 원장에 복제하면 기간 집계 최적화 가능하나 헤더와 복합 FK 등 일치 규칙을 추가한다. 이 실습 DDL은 비파티션 기준이며 인덱스 최종 조합을 확정하지 않는다. 선택도가 높은 구획 조회와 월 전체 집계는 계획이 다르다. Full Scan 자체가 문제는 아니며 대량 기간 집계에 적합할 수 있다.

```sql
SELECT EVENT_TYPE,SUM(CASE WHEN QTY_DELTA>0 THEN QTY_DELTA ELSE 0 END) Q_IN,
 SUM(CASE WHEN QTY_DELTA<0 THEN -QTY_DELTA ELSE 0 END) Q_OUT
FROM V_STOCK_LEDGER WHERE SLICE_ID=:slice_id
 AND EFFECTIVE_DATE>=:from_day AND EFFECTIVE_DATE<:next_day
GROUP BY EVENT_TYPE;
```

## 7. 월마감과 파티션

월 기준점 + 이후 유효 수불이 권장 출발점. 월마감 버전, 업무일자, 승인/반영시간, 늦은 소급 정정에 따른 기준점 재계산 여부를 정의한다. 기초=기준점+조회 시작일 이전 변동, 기말=기초+기간 변동. 물류센터 간 이동은 별도 운송 중 재고/소유 정책이 필요. 역분개도 원본과 함께 집계한다. 마감 이후 정책 미확정 시 정정 자동 허용하지 않는다.

일 100만 leg라면 연 3억6500만 leg, 3년 10억9500만 leg. A는 사건+원장, B는 단일 이동 단위로 저장. 이동 비중 m (업무 사건 기준)인 경우 1일 leg L=E*(1+m) (단일 또는 2-leg 사건만 가정), E=L/(1+m). m=0.6이면 사건625000, A=1625000 INSERT, B=625000 INSERT (이벤트/원장만). A가 복수 상품 사건을 한 헤더로 묶는 비율이 높으면 이 공식은 변한다. 실제 redo/bytes/TPS 감소율이 아니다.

월별 파티션은 Oracle Partitioning 사용권 확인 후 별도 실험. A의 원장(EFFECTIVE_DATE 복제) 또는 B의 WORK_EVENT에 월 range/interval 후보. PK(EVENT_ID,LEG_NO) 또는 PK(EVENT_ID), 멱등 UK(SOURCE_SYSTEM,SOURCE_KEY)는 파티션 키를 포함하지 않으므로 로컬 유일 인덱스로 그대로 구현할 수 없다. 전역 유일 인덱스를 유지하거나 날짜 포함 복합키 및 모든 FK를 다시 설계해야 한다. 날짜를 멱등키에 임의 추가하여 날짜 간 중복을 허용하면 안 된다. 과거 파티션 삭제 시 원사건/확보/명령 FK와 감사 보존 기간을 검토한다. 현재고 500만을 일자별로 파티션하지 않는다. 현재고는 K/센터 기준 조회 분포에 따라 별도 검토.

## 8. 실행 파일과 방법

ZIP의 docs는 Obsidian에 복사, db001은 개발/실습용 파일이다. 반드시 **서로 다른 빈 테스트 스키마**에서 A8/run.sql, B7/run.sql 실행. 운영 스키마에서 실행하지 않는다. SQL*Plus/SQLcl 또는 SQL Developer F5(스크립트 모드), 자동 커밋 OFF. CREATE TABLE/VIEW, 쿼터 필요. 실제 운영 테이블 교체/삭제 스크립트는 포함하지 않았다.

- A8/01_schema.sql, B7/01_schema.sql: 각 엔진 DDL과 실습용 외부 참조 모델, 인덱스, 조회/검증 VIEW.
- 02_fixture.sql: 동일 12단계 DML, 단계별 13개 수량/누계와 무결성 검사. 고정 ID, 일반 명령 서비스가 아닌 결정된 검증용 DML.
- common/03_negative.sql, 각 04_fk_negative.sql: 예상 CHECK/UK/FK 오류 및 오류주입 롤백.
- common/06_race_setup.sql, 06_reserve_race.sql: 위 수동 경쟁 시험.
- verify_portable.py: Python 표준 라이브러리 sqlite3에서 같은 스크립트의 호환 부분 실행 및 결과 비교.
- 각 05_perf.sql: 별도의 빈 스키마에서 01_schema.sql만 실행 후 부하 fixture 실행. 기본 P=100, N=500 (5000구획·1000 leg), P=100000, N=500000으로 바꾸면 500만 구획·100만 leg. 50개 위치, 각 구획 기초100이라는 외부 기준점에서 1개 단위 이동. N<=25P. A/B 동일 데이터와 통계. 기준점은 저장된 마감 테이블이 아니며 이 workload에서는 100+원장 합계를 검증한다. 행 수/segment bytes/쿼리 계획 수집. 일수불 집계 결과 행 수에 따라 화면 출력 비용 발생: 동일 client arraysize/output 설정 또는 측정용 집계 쿼리로 비교.

성능 fixture는 대량 INSERT/UPDATE 방식이며 실제 주문별 커밋/경합 TPS 테스트가 아니다. 부하 발생기(동일 요청 목록·동일 commit 단위·동시 세션 수·hot K 분포)와 실운영 유사 기간(다일, 월 경계, 소급 정정), 인덱스 포함 전체 segment bytes 및 redo/undo, p50/p95/p99, lock waits, 실패/재시도, logical reads, CPU/elapsed를 수집해야 한다. DBMS_XPLAN DISPLAY_CURSOR ALLSTATS LAST는 실행 통계와 권한이 필요. AWR/ASH 등 관리팩은 사용권 확인 후 사용한다. 절대 성능 목표 및 동시 사용자 수는 사용자와 협의 후 확정.

## 9. 인수 게이트

|검증|현재 상태|
|---|---|
|12단계 상태 벡터와 원장 동등성|SQLite 호환 실행 PASS|
|5가지 잘못된 DML 제약 거절, 오류 검출 및 롤백|SQLite 호환 실행 PASS|
|Oracle DDL 및 PL/SQL 실행|미실행|
|Oracle NULL LOT/미할당 UK 및 FK 오류 코드|시험 SQL 제공, 미실행|
|2세션 동시 예약|시험 SQL 제공, 미실행|
|2세션 신규 구획/보류/피킹/정정 경합|추가 시험 필요|
|멱등키 기존 결과 반환/내용 변경 거절|서비스 구현 및 시험 필요|
|부하 500만 구획/100만 leg|데이터 생성 SQL 제공, 미실행|
|월마감/소급 정정/원천 FIFO/다품목 합배송|업무 설계 및 시험 필요|
|Rails 8 Oracle 어댑터와 복합키·트랜잭션|미실행|

결정 제안: D23-01 통합 구획 우선 채택, D23-02 확보 모델은 주문취소/검수/복귀 귀속을 완성한 뒤 승인, D23-03 이벤트 통합은 A/B 물리 시험 및 업무 링크 검증 이후 결정. 현재 V2.3의 8개 우선 후보를 유지한다. 7개로 확정하지 않는다. 테스트 데이터 SQL은 운영 서비스 구현이 아니다.

## 참고자료 (Oracle 19c 공식)

- Data Integrity: https://docs.oracle.com/en/database/oracle/oracle-database/19/cncpt/data-integrity.html
- Constraints: https://docs.oracle.com/en/database/oracle/oracle-database/19/sqlrf/constraint.html
- SELECT: https://docs.oracle.com/en/database/oracle/oracle-database/19/sqlrf/SELECT.html
- Partitioning Concepts: https://docs.oracle.com/en/database/oracle/oracle-database/19/vldbg/partition-concepts.html
- Licensing Information: https://docs.oracle.com/en/database/oracle/oracle-database/19/dblic/Licensing-Information.html
- DBMS_XPLAN: https://docs.oracle.com/en/database/oracle/oracle-database/19/arpls/DBMS_XPLAN.html
