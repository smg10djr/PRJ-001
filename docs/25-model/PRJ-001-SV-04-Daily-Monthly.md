---
id: SV-04-DM-001
status: review
revision: 1.1
date: 2026-12-19
---
# 일마감 STOCK_DAILY와 월마감 STOCK_MONTHLY

> **이전 설계 기록**. [SV-07 V1.1](../25-model/PRJ-001-SV-07.md) · [개정 결과](../50-results/PRJ-001-SV-07-R1-result.md) · [PG19 재검증](../40-tasks/PRJ-001-SV-07.md). 사용자가 D-1~D-8을 채택했다. 신규 3표 유지, 일·월 구획 FK 대신 집합 검사, D만 잠금, 현재일 정정, 경량 지문 비교, 월 전체 저장, 재관측·승인자 기록, 마감 PG19 전용과 SQLite 기존 회귀 유지, 이관 최초일 NULL 허용 및 신규 업무일 필수다. 구현 착수는 재검토 후 별도 승인한다. 아래 구획 FK, 다음 날짜 잠금, 이후 실적 거절, 소급 재작성은 신규 설계에 적용하지 않는다.

[SV-07 물리 설계](../25-model/PRJ-001-SV-07.md) · [제약·복구 시험](../50-results/PRJ-001-SV-07-result.md) · [독립 검토 작업서](../40-tasks/PRJ-001-SV-07.md)

**V1.1 · 설계 검토본** [PostgreSQL 실행 SQL과 결과](../50-results/PRJ-001-SV-04-Daily-Monthly-PG.md) · [구현 인수 기준](../40-tasks/PRJ-001-SV-04-DM-Acceptance.md). 일·월 분리는 사용자 결정이다. 아래 키·잠금·재처리와 물리 변경은 구현 검토 기준이며 운영 적용 전이다.

사용자 결정에 따라 두 물리 테이블로 분리한다. [종전 STOCK_CLOSE](PRJ-001-SV-04-Common-Close.md)는 비교 기록이다. 공통 기간 구분 컬럼이나 별도 검증용 기준점은 두지 않는다. [분리 시험](../50-results/PRJ-001-SV-04-Daily-Monthly-result.md) · [이력 대사 결정](../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md)

|구분|STOCK_DAILY|STOCK_MONTHLY|
|---|---|---|
|한 행|업무일·변동 구획|기준월·월말 대상 구획 전체|
|PK|BUSINESS_DAY, SLICE_ID|BUSINESS_YM, SLICE_ID|
|일자형|DATE, BE_PERIOD.business_day 참조|DATE, 해당 월 1일로 정규화. 예를 들어 2026-12-01은 12월 전체를 의미|
|기초|전일 확정 잔량. 당월 직전 일마감이 없으면 전월 기말|전월 확정 기말|
|수불|WORK_EVENT의 업무일·유형과 STOCK_LEDGER의 부호별 집계|검증된 당월 일마감 수불 합계|
|기말|당일 검산 완료 값|구획별 마지막 일마감 잔량. 당월 내역이 없으면 전월 기말 이월|
|조회|일별 수불부, 과거 재고, 미마감 구간의 검증 기초|월별 수불부, 월말 전체 스냅샷, 다음 달 기초|

> [SV-06 분리형 추가 검증](../50-results/PRJ-001-SV-06-DM-Additional.md)에서 기간 신규 개방 우회와 일 상세 유실 미탐을 재현했다. 두 세션 대기·연결 종료·연도 경계 정정 및 500만 행 월 적재를 시험했다. 공통 잠금과 일 상세 무결성 검사를 실제 업무 경로에서 재검증하기 전까지 전환을 보류한다.

[SV-06-DM 보완 검증](../50-results/PRJ-001-SV-06-DM-R1.md)에서 격리 DB의 신규 업무일 개방 경합과 일 상세 유실 차단을 확인했다. A7 DDL에 가상 데이터를 넣어 화주별 오류를 검출했다. 500만 구획·입고 100만 건으로 동일 일마감 SQL을 4회 실행해 수량 오류 0건을 확인했다. 실제 업무 호출과 잠금·지문 비용 검증은 남아 있다.

## 키와 수량

```mermaid
erDiagram
  STOCK_SLICE ||--o{ STOCK_DAILY : daily
  STOCK_SLICE ||--o{ STOCK_MONTHLY : monthly
  BE_PERIOD ||--o{ STOCK_DAILY : closes
  STOCK_DAILY {
    date business_day PK,FK
    bigint slice_id PK,FK
    decimal opening_qty
    decimal closing_qty
  }
  STOCK_MONTHLY {
    date business_ym PK
    bigint slice_id PK,FK
    decimal opening_qty
    decimal closing_qty
  }
```

월마감은 여러 날짜를 집계하므로 특정 일마감 행을 FK로 참조하지 않는다. 두 표의 SLICE_ID는 STOCK_SLICE.slice_id를 참조한다. 과거 구획 키를 삭제하거나 재사용하지 않는다. 아래 열은 양쪽에 각각 둔다. 수량은 NUMERIC(18,3) NOT NULL로 제안하며 흐름은 양수 크기 또는 0으로 기록한다.

|열|설명|
|---|---|
|OPENING_QTY, CLOSING_QTY|기간 기초와 기말. 일별 잔량 합산 금지|
|RECEIPT_QTY, SHIPMENT_QTY|반입·반출|
|MOVE_IN_QTY, MOVE_OUT_QTY|적치·피킹 등 내부 이동의 도착·출발|
|ADJUST_IN_QTY, ADJUST_OUT_QTY|승인된 증가·감소 조정|
|ALLOCATED_QTY, HOLD_QTY|기말 구획 할당·보류 잔량. 마지막 값이 0이면 0 그대로 이월|
|CLOSED_AT|해당 마감 확정 시각|

**수량 검산** 기말 = 기초 + 반입 − 반출 + 이동입 − 이동출 + 증가조정 − 감소조정. 할당·보류를 기말에서 또 차감하지 않는다. 미분류 사건은 집계 누락으로 남기지 않고 확정을 보류한다.

## 배치와 조회 규칙

1. 일마감은 수불이 있거나 구획 할당·보류가 바뀐 구획을 저장한다. 순증감 0, 잔량 0 전환, 보류만 바뀐 경우도 포함한다. 거래가 없는 날도 BE_PERIOD에서 검증 완료와 상세 건수·무결성을 확인한다. 누락을 무거래로 간주하지 않는다.
2. 월마감은 해당 월의 모든 대상 업무일 검증 후 실행한다. 해당 월에 존재한 구획을 기준으로 전월 월마감과 당월 일마감을 각각 외부 조인한다. 월중 신설 구획은 생성 근거가 확인된 경우만 기초 0이다. 이관 기초 누락, 미완료 일자, 불일치는 확정을 보류한다. 최초 월은 검증된 이관 기초로 시작한다.
3. 월 수불은 당월 합계, 잔량은 마지막 날의 관측값이다. 월 기초와 수불로 다시 계산한 기말을 대조한다. 전체 대상 건수와 합계가 일치해야 원자적으로 공개한다. 일마감 완료와 월마감 완료를 독립적으로 관리한다. 월말 BE_PERIOD에 월 검증 시각·건수·지문을 별도로 두는 방안은 물리 검토 대상이다.
4. 임의 날짜는 전월 월마감과 요청일 이하 해당 월의 마지막 일마감으로 복원한다. 최신 조회용 (SLICE_ID, BUSINESS_DAY DESC) 인덱스를 초기 후보로 두고 실제 분포에서 비용을 확인한다. 소급 정정은 영향일과 연결된 이후 일·월마감을 재검증한다.
5. A7의 확보 ID별 잔량과 미할당 예약은 구획별 집계로 복원할 수 없다. STOCK_COMMITMENT와 STOCK_LEDGER의 commitment_delta를 별도 검산한다. 보류는 WORK_EVENT와 STOCK_HOLD에서 확인한다. STOCK_DISCREPANCY에는 대상과 규칙, 기대량·실제량, 조치 근거를 기록하고 자동 보정하지 않는다.

기존 변경 명단·선점 표 제외 방향과 현행 실시간 검증을 유지한다. 이전 공통 마감은 설계 초안이므로 삭제할 운영 표는 확인되지 않았다. PostgreSQL 물리 설계·마이그레이션·재시작·승인 경로는 별도 검토한다.

## 1. 물리 설계 기준

|구성|첫 구현안|선택 이유와 제한|
|---|---|---|
|STOCK_DAILY|PK(business_day,slice_id), FK 두 개, 보조 인덱스(slice_id,business_day DESC)|배치의 당일 집합과 단건 과거 조회를 분리한다. PK 중복 인덱스는 두지 않는다.|
|STOCK_MONTHLY|PK(business_ym,slice_id), FK slice_id, 월 첫날 CHECK|기준월 전체 조회와 구획 단건 이월에 같은 PK를 사용한다. 월 확정일은 말일 업무일 행에서 관리한다.|
|공통 제약|키와 수량 NOT NULL, 수량 0 이상, 할당 ≤ 기말, 수불 산식 CHECK, closed_at timestamptz|일자와 월은 업무 달력으로 결정한다. DB 서버의 현재 일시로 대체하지 않는다. 월 누계의 NUMERIC(18,3) 범위 초과는 오류로 중단하고 반올림으로 숨기지 않는다.|
|대량 배치|단건 반복 대신 날짜 범위 필터 → 구획별 선집계 → 마감 대상 집합 조인|월중 일마감과 전월 전체를 직접 다대다 조인하지 않는다. 월 기초가 여러 번 더해지는 오류를 피한다.|
|파티션|우선 비분할로 기준 측정. 일마감은 월별 RANGE(business_day), 월마감은 연별 RANGE(business_ym)를 비교 후보로 둔다.|기간 삭제, 보관 기간, 파티션 제거 효과, 적재·정정 비용을 같은 자료로 비교한다. 두 PK 모두 기간 키를 포함한다. 실제 DDL은 별도 승인한다.|

**추가로 필요한 기준 정보.** [A7 DDL](../../app/prj001/db_pg/01_schema.sql)의 STOCK_SLICE.created_at은 기록 시각이다. 월중 신설을 증명할 최초 유효 업무일을 별도로 보장한다. 첫 구현안은 최초 이관 목록으로 기존 키를 고정하고 이후 생성 시 first_business_day를 기록하는 것이다. 이 열은 아직 없다. 생성일을 알 수 없는 기존 키에 0을 넣지 않는다. 구획은 마감 역사 보존 기간에 재사용·물리 삭제하지 않는다. 초기 월은 검증된 전월 기말을 이관하고 재고가 없는 신규 사업장만 명시적으로 기초 0을 승인한다.

## 2. 일마감 대상과 수불 분류

업무일 D에 발생한 WORK_EVENT.effective_date를 기준으로 원장과 보류 사건을 각각 읽어 UNION ALL 후 구획별 집계한다. 원장 행 단위로 부호를 먼저 나눈다. SUM 후 양수·음수를 판정하면 순증감 0인 수불이 사라진다. 마지막 사건 번호나 게시 시각을 완료 경계로 쓰지 않는다.

|사건·조건|집계 규칙|
|---|---|
|RECEIPT 증가 / SHIP 감소|각각 RECEIPT_QTY / SHIPMENT_QTY. 한 행의 commitment_delta는 별도 할당 증감에도 반영한다.|
|PUTAWAY, PICK, PICK_RETURN|감소 절댓값은 MOVE_OUT, 증가는 MOVE_IN. 같은 이동의 양쪽 합계와 상품·화주 대응을 검증한다.|
|ADJUST_OUT, SHORTAGE_COUNT|감소는 ADJUST_OUT에 반영한다. 양수 조정은 실제 승인된 증가 유형이 확인된 경우에만 ADJUST_IN으로 분류한다.|
|CHECK_DISPOSE|MISSING 단방향 감소는 조정출고, 출발·도착이 짝을 이룬 실물 이동은 이동입출, 수불 없는 PASS는 수량 미반영. 처리 근거·레그 계약이 맞지 않으면 중단한다.|
|HOLD, RELEASE_HOLD|STOCK_HOLD의 hold_id로 구획을 찾고 WORK_EVENT.hold_qty_delta를 합산한다. 원장 없는 보류도 대상이다.|
|RESERVE, ALLOCATE 및 권리 변경|slice_id가 있는 commitment_delta만 해당 구획 할당·피킹 잔량에 반영한다. 물리 수불은 on_hand_delta만 사용한다.|
|REVERSE, 미분류, 참조 누락|원사건과 취소 정책으로 수불 열이 확정되기 전에는 확정을 거절한다. 자동으로 반입·반출에 배정하지 않는다.|

판정 원칙은 [업무 정책 POL-07·09](../30-decisions/ADR-DEV-003-WMS-Policies.md)와 [엔진](../../app/prj001/lib/business_engine.rb)에 맞춘다. 일부 사건은 매핑 제안이며 실행 SQL의 범위는 결과서에 구분했다.

**검산 예** 예약 4개 중 2개가 구획에 할당되면 미할당 2와 구획 할당 2로 나뉜다. 구획 현재고는 변하지 않는다. commitment_id별 누계와 STOCK_COMMITMENT.open_qty를 대조하고 구획별 잔량과 창고·화주·상품별 미할당 합계를 각각 STOCK_SLICE.allocated_qty, STOCK_AVAIL_CTRL.unalloc_reserved_qty와 맞춘다. 0으로 사라진 키도 양쪽 키의 합집합에서 검사한다. 월마감은 미할당 예약을 물리재고에서 차감하지 않는다. 주문별 과거 확보량은 별도 이력 조회 대상으로 남긴다.

## 3. 마감 순서와 동시성 계약

1. 기준 달력은 기존 BE_PERIOD의 전역 업무일이다. 마감 작업은 단일 실행한다. 이미 확정된 같은 기간은 건수·지문·이전 기준을 확인한 뒤 같은 결과를 반환한다. 지문 불일치나 선행 미확정이면 중단한다.
2. **일마감**은 한 트랜잭션에서 대상 업무일과 다음 거래 가능일의 기간 행을 날짜순으로 잠근다. 진행 중 거래 종료를 기다린 뒤 새 문장에서 상태와 이후 실적을 다시 확인한다. 다음 날짜뿐 아니라 더 뒤의 날짜도 실제 거래를 허용한다면 모든 진입점이 공유하는 기간 통제가 먼저 필요하다. 미래 예정 전표는 실적에서 제외한다. 이후 실적이 이미 있거나 새 날짜 열기를 통제할 수 없으면 확정을 보류한다. 현재고를 과거 값으로 복사하지 않는다.
3. 같은 경계에서 기대량과 현재값을 비교한다. 정상일 때만 일 상세와 검증 표시, CLOSED를 함께 커밋한다. 대기하던 D일 신규 실적은 상태를 다시 읽고 거절한다. 기존 성공 요청 재생은 추가 수불 0을 확인한다. 실패 시 업무일과 상세를 롤백하고 불일치 근거는 별도 짧은 트랜잭션으로 중복 없이 남긴다.
4. **월마감**은 전월 기초와 당월 일마감 전체가 검증된 때만 실행한다. 최종 일마감 후 다음 달 실시간 거래를 허용하더라도 월 집계는 고정된 일 자료와 기간 내 대상만 읽는다. 당월 말일 제어 행을 잠그고 입력 검증 버전을 고정한다. 정정도 같은 경계를 지키며 발행 직전 버전을 다시 확인한다. 월 상세와 월 완료는 함께 커밋한다. 전월 월확정 지연 시 새 달 첫 일마감은 대기한다.
5. 기존 BE_PERIOD에 일별 검증 완료시각·버전·상세 건수·지문과 월말 행 전용 월 완료시각·버전·건수·지문을 분리하는 안이다. OPEN/CLOSED는 업무 쓰기 통제다. 검증 상태는 별도이며 CLOSED만으로 조회 가능하다고 보지 않는다. 무거래일도 검증 상세 수 0을 남긴다. 누락된 마감일은 이월하지 않는다.

**대사 오류 처리** STOCK_DISCREPANCY에 대상 식별자 전체, 규칙, 검증 기간·버전, 실제−기대, 증거와 승인·정정 사건을 보존한다. 미해결 동일 결과는 재사용하고 바뀐 증거를 무단 덮어쓰지 않는다. 업무 차단 범위는 별도 승인 사항이다. 실시간 검산과 독립 전수 검증을 유지한다.

## 4. 과거 조회와 소급 복구

아래는 검증을 통과한 단일 구획의 요청일 조회 예다. :month_start는 요청월 1일, :as_of는 요청일이다. 직전 확정월과 해당 월의 마지막 변경 중 한 행만 선택한다. 신규 무거래의 0은 생성 근거 확인 뒤 별도 처리한다.

```sql
WITH candidates AS (
  (SELECT business_day AS d, closing_qty, allocated_qty, hold_qty
     FROM stock_daily
    WHERE slice_id=:slice AND business_day BETWEEN :month_start AND :as_of
    ORDER BY business_day DESC LIMIT 1)
  UNION ALL
  SELECT (:month_start::date - 1), closing_qty, allocated_qty, hold_qty
    FROM stock_monthly
   WHERE slice_id=:slice AND business_ym=(:month_start::date - interval '1 month')::date
)
SELECT * FROM candidates ORDER BY d DESC LIMIT 1;
```

- 월말 전체 확정 조회는 해당 월 PK 범위로 읽는다. 월중 전체 조회는 기준월 구획 집합을 만든 뒤 전월 스냅샷과 당월 최신 일마감 한 행씩을 조인한다. 온라인 페이지 조회는 필터·정렬·페이지로 구획 ID를 먼저 제한한다.
- 소급 정정은 권한 있는 승인 절차로만 시작한다. 예를 들어 12월 16일 +0.500이면 15일까지 보존하고 16일부터 마지막 확정일까지 일마감, 12월부터 마지막 확정월까지 월마감을 무효화한다. 업무일을 임의로 OPEN으로 돌리지 않는다. 확정 전 조회는 재산정 중으로 표시한다.
- 승인된 정정 사건과 원장으로 시간순 재생하며 월말마다 월 합계를 먼저 만들어 다음 달로 넘긴다. 이후 날짜 현재고를 과거 재검산에 쓰지 않는다. 복구 전후 증적과 버전을 보관하고 독립 검산까지 통과한 범위만 다시 공개한다. 실패 시 마지막 연속 검증점에서 재개한다.
- 최초 적용은 전용 시험 DB에서 이관 기초와 기존 원장·현재고의 일치를 먼저 검증한다. 기존 A7 쓰기는 그대로 유지한다. 불일치가 있으면 신규 조회 경로를 끄고 비교 증거를 보존한다. [실행 전 점검표](../40-tasks/PRJ-001-SV-04-DM-Acceptance.md)를 통과한 뒤 영구 DDL을 별도로 검토한다.
