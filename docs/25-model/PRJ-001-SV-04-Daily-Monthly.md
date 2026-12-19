---
id: SV-04-DM-001
status: draft
date: 2026-12-19
---
# 일마감 STOCK_DAILY와 월마감 STOCK_MONTHLY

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
4. 임의 날짜는 전월 월마감과 요청일 이하 해당 월의 마지막 일마감으로 복원한다. 최신 조회용 (SLICE_ID, BUSINESS_DAY DESC) 인덱스는 대량 실측 후 확정한다. 소급 정정은 영향일과 연결된 이후 일·월마감을 재검증한다.
5. A7의 확보 ID별 잔량과 미할당 예약은 구획별 집계로 복원할 수 없다. STOCK_COMMITMENT와 STOCK_LEDGER의 commitment_delta를 별도 검산한다. 보류는 WORK_EVENT와 STOCK_HOLD에서 확인한다. STOCK_DISCREPANCY에는 대상과 규칙, 기대량·실제량, 조치 근거를 기록하고 자동 보정하지 않는다.

기존 변경 명단·선점 표 제외 방향과 현행 실시간 검증을 유지한다. 이전 공통 마감은 설계 초안이므로 삭제할 운영 표는 확인되지 않았다. PostgreSQL 물리 설계·마이그레이션·재시작·승인 경로는 별도 검토한다.
