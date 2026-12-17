---
project: PRJ-001
id: PRJ-001-ERD-006
version: "2.4"
status: integrated-review
engine: A7-v2.6
stack: [SQLite, PostgreSQL, Rails 8]
---
# WMS 전체 통합 ERD V2.4 — A7 V2.6과 실사 증빙

[승인 범위](../30-decisions/ADR-DEV-011-Count-Required.md) · [V2.3 원본](PRJ-001-Integrated-ERD-v2.3.md) · [권한 별도 제안](../30-decisions/ADR-DEV-012-AUTH-01.md)

이번 개정은 기존 28개에 WMS 증빙 1개를 연결한다. 29는 통합 설계 범위의 수다. SQLite의 지원 테이블·뷰 전체 개수와 구별한다. EX-007 V2.3은 기존 28개·78행 그대로 재현한다. 아래 실습과 과거 검증 기록은 V2.3에서 승계했다.

> **2026-12-17 물리 설계 보완** · [ADR-DEV-004](../30-decisions/ADR-DEV-004-SQLite-Indexes.md)에 따라 LOT 없는 재고구획과 미할당 확보에 부분 유일 인덱스, 활성 보류에 조회 인덱스를 적용한다. ERD의 관계와 키 컬럼은 유지한다. 트리거 28개는 기각했다. DB 기준은 [SQLite → PostgreSQL](../30-decisions/ADR-DEV-002-SQLite-PostgreSQL.md)이다.

> 승인 범위: 반입 V1.2 및 A7 통합원장 설계. 반출 V1.4의 단일 지시별 확정과 공통작업은 제안으로 표시한다. 이 문서는 사용자 승인이나 운영 DDL을 자동으로 대체하지 않는다.

## 1. 근거 및 범위
- [[ADR-DB-001-A8]], [[ADR-INV-003-A7-v2.6]] 채택: 물리 원장 유지, 재고구획+잔고 및 예약+할당 통합.
- [[INBOUND-ERD-Approved-v1.2]] 승인 파생본 및 [[PRJ-001-Integrated-ERD-v1.0]] 반입 관계 보존.
- [[PRJ-001-Outbound-v1.4-Proposal]]: 직접 지시 FK/복합 FK 제안. [[PRJ-001-Common-Warehouse-Task-Design-v1.0]] 작업 모델의 ALLOCATION_ID를 COMMITMENT_ID로 전환한 후보.
- [[PRJ-001-DB-001-Oracle-Physical-Model-v1.0]] 및 실습 A8 DDL: HOLD의 등록/해제 명령 등 시험 구조 참고. 운영 보류·해제 정책, FAIL_EVENT_ID, TASK_LINE_ID 및 원사건 정정은 별도 승인 대상.
- 통합 범위 29개 = 기준정보 5 + 반입 8 + 작업 2 + 반출 6 + A7 7 + 실사 증빙 1. 구매발주, 이동 중, 실사 계획·배정, 조정승인, 일/월마감, ERP 전송, 취소 증빙 및 부족/복귀는 아직 범위 밖이며 제거된 업무가 아니다.
- K는 (WAREHOUSE_ID, OWNER_ID, PRODUCT_ID), ?는 선택/조건 FK, *는 제안. 속성은 핵심만 표시. 이전 V2.5의 삭제 대상 5개 컬럼은 제거 상태로 유지하며 그 외 의도된 복합 FK·캐시를 유지한다. 작성 중 상세 0건, 제출/확정 시 1건 이상 등의 조건은 서비스 검증.

## 2. 전체 ERD

아래 두 그림을 함께 읽는다. 첫 그림은 V2.3의 기존 영역이다.

![[PRJ-001-ERD-005-v2.3-Overview.svg]]

그림은 28개 엔터티와 주요 관계를 표시한다. 일부 교차 FK와 역할별 FK는 아래 관계 사전이 기준이다. 갈색 강조선은 V1.4 직접 연결 제안. 부모·자식 끝 숫자는 각 상대 엔터티 한 행당 관계 수다.

### V2.4 추가 관계

```mermaid
erDiagram
    STOCK_SLICE ||..o{ COUNT_EVIDENCE : "관측 대상"
    LOCATION ||..o{ COUNT_EVIDENCE : "관측 위치"
    LOT o|..o{ COUNT_EVIDENCE : "대상 로트"
    STOCK_HOLD o|..o{ COUNT_EVIDENCE : "부족 실사"
    STOCK_COMMITMENT o|..o{ COUNT_EVIDENCE : "감모 확보"
    OUTBOUND_CHECK o|..o{ COUNT_EVIDENCE : "감모 검수"
    WORK_EVENT ||..o{ COUNT_EVIDENCE : "관측 기준"
    WORK_EVENT o|..o| COUNT_EVIDENCE : "소비 사건"
```

## 3. 엔터티 사전

### 기준정보 (5)

| 엔터티 | 한글명 | PK | 한 행의 의미 | 주요 속성 | UK / 규칙 |
|---|---|---|---|---|---|
| PARTY | 거래주체 | PARTY_ID | 화주·공급처·납품처 한 주체 | PARTY_CODE / NAME | 코드 유일 범위 미정 |
| PRODUCT | 상품 | PRODUCT_ID | 상품 한 종류 | PRODUCT_CODE / BASE_UOM | 코드 유일 범위 미정 |
| WAREHOUSE | 센터 | WAREHOUSE_ID | 센터 한 곳 | WAREHOUSE_CODE | 코드 유일 범위 미정 |
| LOCATION | 보관위치 | LOCATION_ID | 센터 내 위치 한 곳 | WAREHOUSE_ID / LOCATION_TYPE / ALLOCATABLE | (LOCATION_ID,WAREHOUSE_ID) 참조 UK; 위치코드 범위 후보 |
| LOT | LOT | LOT_ID | 상품별 제조 LOT | PRODUCT_ID / LOT_NO / EXPIRY_DATE | (LOT_ID,PRODUCT_ID) 참조 UK; (PRODUCT_ID,LOT_NO) 후보 |

### 반입 V1.2 승인 (8)

| 엔터티 | 한글명 | PK | 한 행의 의미 | 주요 속성 | UK / 규칙 |
|---|---|---|---|---|---|
| INBOUND_ORDER | 반입예정 | INBOUND_ID | 센터·화주별 예정 전표 | OWNER_ID / WAREHOUSE_ID / DOC_NO | 문서번호 범위 미정 |
| INBOUND_LINE | 반입예정상세 | INBOUND_LINE_ID | 예정 상품 한 줄 | INBOUND_ID / PRODUCT_ID / PLAN_BASE_QTY | (INBOUND_ID,LINE_NO) |
| ARRIVAL | 상품도착 | ARRIVAL_ID | 실도착 한 사건 | WAREHOUSE_ID / DOCK_LOCATION_ID / ARRIVED_AT | 예정 헤더 FK 없음 |
| ARRIVAL_LINE | 상품도착상세 | ARRIVAL_LINE_ID | 실상품·화주·LOT별 도착 묶음 | ARRIVAL_ID / INBOUND_LINE_ID? / ACTUAL_PRODUCT_ID / ARRIVED_BASE_QTY | (ARRIVAL_ID,LINE_NO); 예정 선택 |
| INSPECTION | 반입검수 | INSPECTION_ID | 도착 물량 판정 한 차수 | ARRIVAL_LINE_ID / PORTION_NO / REVISION_NO / PASS_QTY / FAIL_QTY | (ARRIVAL_LINE_ID,PORTION_NO,REVISION_NO); 유효판정 한 건 |
| RECEIPT | 반입확정 | RECEIPT_ID | 인수 승인 묶음 | OWNER_ID / WAREHOUSE_ID / CONFIRMED_AT | INBOUND_ID 없음 |
| RECEIPT_LINE | 반입확정상세 | RECEIPT_LINE_ID | 도착 물량 한 구획 인수분 | RECEIPT_ID / ARRIVAL_LINE_ID / INSPECTION_ID? / SLICE_ID / EVENT_ID? / CONFIRMED_QTY | (RECEIPT_ID,LINE_NO), EVENT_ID UK; 반영 시 필수 |
| CUSTODY_MOVEMENT | 인수 전 실물이동 | CUSTODY_MOVE_ID | 미인수 실물 도착·이동·인수·회수 | ARRIVAL_LINE_ID / FROM_LOCATION_ID? / TO_LOCATION_ID? / RECEIPT_LINE_ID? / QTY | 인수전환 시 같은 도착의 확정상세 필수 |

### 공통 작업 V1.0 + A7 제안 (2)

| 엔터티 | 한글명 | PK | 한 행의 의미 | 주요 속성 | UK / 규칙 |
|---|---|---|---|---|---|
| WAREHOUSE_TASK | 물류작업 | TASK_ID | 센터·화주·유형별 작업 지시 | TASK_NO / TASK_TYPE / WAREHOUSE_ID / OWNER_ID / STATUS | TASK_NO 후보 |
| WAREHOUSE_TASK_LINE | 물류작업상세 | TASK_LINE_ID | 출발·목적지·근거별 작업 지시 | TASK_ID / FROM_SLICE_ID / TO_LOCATION_ID / RECEIPT_LINE_ID? / COMMITMENT_ID? / REQUEST_QTY / COMPLETED_QTY / CANCELLED_QTY | (TASK_ID,LINE_NO); 근거 유형별 필수 |

### 반출 V1.4 승인 전 제안 (6)

| 엔터티 | 한글명 | PK | 한 행의 의미 | 주요 속성 | UK / 규칙 |
|---|---|---|---|---|---|
| OUTBOUND_ORDER | 반출지시 | OUTBOUND_ID | 센터·화주별 출고 지시 | WAREHOUSE_ID / OWNER_ID / SHIP_TO_PARTY_ID / STATUS | (SOURCE_SYSTEM,EXT_ORDER_NO,SPLIT_NO) |
| OUTBOUND_LINE | 반출지시상세 | OUTBOUND_LINE_ID | 지시 상품·조건 한 줄 | OUTBOUND_ID / K / REQUEST_QTY / CANCELLED_QTY* | (OUTBOUND_ID,LINE_NO); 최초 요청 불변 |
| OUTBOUND_CHECK | 반출검수 | CHECK_ID | 피킹 확보에 대한 한 판정 | COMMITMENT_ID / PASS_QTY / FAIL_QTY / STATUS | 재검/유효판정 상세 미확정 |
| SHIPMENT | 반출확정 | SHIPMENT_ID | 단일 지시의 확정 한 건 (V1.4) | OUTBOUND_ID* / EVENT_ID / CONFIRMED_AT / STATUS | EVENT_ID UK 필수; 직접 지시 FK 제안 |
| SHIPMENT_LINE | 반출확정상세 | SHIPMENT_ID + SEQ_NO | 확정 내 주문·확보·구획별 명세 | OUTBOUND_ID* / OUTBOUND_LINE_ID / COMMITMENT_ID / SLICE_ID / SHIP_QTY | 헤더와 상세 지시 일치 복합 FK |
| SHIP_CHECK_USE | 검수사용 | SHIPMENT_ID + SEQ_NO + CHECK_ID | 확정상세의 검수 합격 소진분 | COMMITMENT_ID / USE_QTY | 두 부모의 확보 일치 복합 FK |

### 공통 재고 엔진 A7 V2.6 채택 (7)

| 엔터티 | 한글명 | PK | 한 행의 의미 | 주요 속성 | UK / 규칙 |
|---|---|---|---|---|---|
| STOCK_AVAIL_CTRL | 가용재고제어 | WAREHOUSE_ID + OWNER_ID + PRODUCT_ID | 센터·화주·상품 K 제어행 | UNALLOC_RESERVED_QTY | K 선생성 |
| STOCK_SLICE | 재고구획 및 현재고 | SLICE_ID | 구획 식별 및 보유·점유 현재량 | K / LOCATION_ID / LOT_ID? / STOCK_STATUS / ON_HAND_QTY / ALLOCATED_QTY | (K,LOCATION_ID,LOT_ID,STOCK_STATUS); 0 ≤ 할당 ≤ 보유 |
| STOCK_COMMITMENT | 재고확보 | COMMITMENT_ID | 주문·구획별 확보 잔량 | OUTBOUND_LINE_ID / K / SLICE_ID? / COMMITMENT_STAGE / OPEN_QTY | (OUTBOUND_LINE_ID,SLICE_ID); 미할당만 구획 NULL |
| STOCK_HOLD | 재고보류 | HOLD_ID | 구획의 독립 보류 사실 | SLICE_ID / HOLD_QTY / HOLD_REASON / RELEASED_AT? | 전량 해제만; 점유와 중복 금지; 명령은 HOLD/RELEASE_HOLD 이벤트 경유 |
| COMMAND_RECEIPT | 업무명령접수 | COMMAND_ID | 멱등 처리 요청 한 건 | SOURCE_SYSTEM / REQUEST_KEY / PAYLOAD_HASH / RESULT_DATA | (SOURCE_SYSTEM,REQUEST_KEY) |
| WORK_EVENT | 업무발생이벤트 | EVENT_ID | 확정된 재고 상태 변경 사건 | COMMAND_ID / TASK_LINE_ID? / EVENT_TYPE / ORIGINAL_EVENT_ID? / EFFECTIVE_DATE / POSTED_AT / HOLD_ID? / HOLD_QTY_DELTA? | SOURCE_KEY 전역 UK; 보유·확보 변경 사건 원장 필수, 보류·해제 원장 0행 |
| STOCK_LEDGER | 통합 재고변경원장 | EVENT_ID + LEG_NO | 사건 내 동일 구획·확보 귀속의 보유 및/또는 확보 증감 | SLICE_ID? / COMMITMENT_ID? / ON_HAND_DELTA / COMMITMENT_DELTA / REASON_CODE? / COMMITMENT_RECORDED_AT? | 둘 다 0 금지; 보유 증감은 구획 필수, 확보 증감은 확보 FK 필수 |

### 실사 증빙 (1)

| 엔터티 | 한글명 | PK | 한 행의 의미 | 주요 속성 | UK |
|---|---|---|---|---|---|
| COUNT_EVIDENCE | 실사 증빙 | evidence_id | 발급처별 원천 관측 1건 | 목적·관측량·승인·소비 | (issuer, source_ref), consumed_event_id |

[SQLite 물리 정의](../../app/prj001/db/15_count_evidence.sql)와 같은 열 순서다. 수량은 1/1000 단위 정수, 시각은 UTC 밀리초다.

- evidence_id, issuer, source_ref, evidence_type, purpose_code
- warehouse_id, owner_id, product_id, lot_id, location_id, slice_id
- hold_id, outbound_line_id, commitment_id, check_id
- ledger_mark, book_milli, counted_milli, approved_loss_milli
- counted_by, counted_at, status, approved_by, approved_at, consumed_event_id, consumed_at

## 4. 관계 사전

**추가된 물리 관계** · 아래 괄호는 자식 열이며 같은 이름의 부모 키에 연결한다. 사건 두 열의 부모 키는 event_id다.

- STOCK_SLICE(slice_id, warehouse_id, owner_id, product_id), LOCATION(location_id, warehouse_id), 선택 LOT(lot_id, product_id). 구획의 실제 위치와 LOT 일치는 서비스가 확인한다.
- SHORTAGE_COUNT는 STOCK_HOLD(hold_id) 필수, 나머지 감모 전용 세 열은 NULL이다. 보류와 구획 일치를 다시 검사한다.
- MISSING은 hold_id가 NULL이며 STOCK_COMMITMENT(commitment_id, outbound_line_id, slice_id)와 OUTBOUND_CHECK(check_id, commitment_id)가 필수다.
- WORK_EVENT는 관측 기준 ledger_mark에 필수, consumed_event_id에 선택·유일이다. 후자는 CONSUMED에서만 필수다. counted_by와 approved_by는 현 DDL에 사용자 FK가 없다.
- PENDING → APPROVED → CONSUMED. PENDING 또는 APPROVED에서 CANCELLED 가능. 승인 감모량은 장부량에서 관측량을 뺀 값이다. 같은 관측의 분할 소비를 금지한다.

**기존 관계**

총 66개 역할별 관계 후보. 부모 수 = 자식 행이 참조할 부모 수, 자식 수 = 부모 행이 가질 자식 수.

| 부모 | 자식 | 부모 수 | 자식 수 | 역할 | 자식 FK |
|---|---|---|---|---|---|
| WAREHOUSE | LOCATION | 1 | 0..N | 센터 | WAREHOUSE_ID |
| PRODUCT | LOT | 1 | 0..N | 상품 | PRODUCT_ID |
| WAREHOUSE | INBOUND_ORDER | 1 | 0..N | 센터 | WAREHOUSE_ID |
| PARTY | INBOUND_ORDER | 1 | 0..N | 화주 | OWNER_ID |
| PARTY | INBOUND_ORDER | 0..1 | 0..N | 공급처 | SOURCE_PARTY_ID |
| INBOUND_ORDER | INBOUND_LINE | 1 | 0..N | 예정명세 | INBOUND_ID |
| PRODUCT | INBOUND_LINE | 1 | 0..N | 예정상품 | PRODUCT_ID |
| WAREHOUSE | ARRIVAL | 1 | 0..N | 도착센터 | WAREHOUSE_ID |
| LOCATION | ARRIVAL | 1 | 0..N | 하역장 | DOCK_LOCATION_ID |
| ARRIVAL | ARRIVAL_LINE | 1 | 0..N | 도착명세 | ARRIVAL_ID |
| INBOUND_LINE | ARRIVAL_LINE | 0..1 | 0..N | 선택 예정 | INBOUND_LINE_ID |
| PARTY | ARRIVAL_LINE | 1 | 0..N | 화주 | OWNER_ID |
| PRODUCT | ARRIVAL_LINE | 0..1 | 0..N | 실상품 (미식별 정책 미정) | ACTUAL_PRODUCT_ID |
| LOT | ARRIVAL_LINE | 0..1 | 0..N | LOT | LOT_ID |
| ARRIVAL_LINE | INSPECTION | 1 | 0..N | 판정 | ARRIVAL_LINE_ID |
| ARRIVAL_LINE | RECEIPT_LINE | 1 | 0..N | 실물출처 | ARRIVAL_LINE_ID |
| INSPECTION | RECEIPT_LINE | 0..1 | 0..N | 검수근거 | (ARRIVAL_LINE_ID,INSPECTION_ID) |
| PARTY | RECEIPT | 1 | 0..N | 화주 | OWNER_ID |
| WAREHOUSE | RECEIPT | 1 | 0..N | 센터 | WAREHOUSE_ID |
| RECEIPT | RECEIPT_LINE | 1 | 0..N | 인수명세 | RECEIPT_ID |
| STOCK_SLICE | RECEIPT_LINE | 1 | 0..N | 인수구획 | SLICE_ID |
| WORK_EVENT | RECEIPT_LINE | 0..1 | 0..1 | 반영 시 필수 | EVENT_ID |
| ARRIVAL_LINE | CUSTODY_MOVEMENT | 1 | 0..N | 미인수실물 | ARRIVAL_LINE_ID |
| RECEIPT_LINE | CUSTODY_MOVEMENT | 0..1 | 0..N | 인수전환 | RECEIPT_LINE_ID |
| LOCATION | CUSTODY_MOVEMENT | 0..1 | 0..N | 출발 | FROM_LOCATION_ID |
| LOCATION | CUSTODY_MOVEMENT | 0..1 | 0..N | 도착 | TO_LOCATION_ID |
| WAREHOUSE | OUTBOUND_ORDER | 1 | 0..N | 센터 | WAREHOUSE_ID |
| PARTY | OUTBOUND_ORDER | 1 | 0..N | 화주 | OWNER_ID |
| PARTY | OUTBOUND_ORDER | 1 | 0..N | 납품처 | SHIP_TO_PARTY_ID |
| OUTBOUND_ORDER | OUTBOUND_LINE | 1 | 0..N | 지시명세 (제출 ≥1) | (OUTBOUND_ID,WAREHOUSE_ID,OWNER_ID) |
| PRODUCT | OUTBOUND_LINE | 1 | 0..N | 지시상품 | PRODUCT_ID |
| LOT | OUTBOUND_LINE | 0..1 | 0..N | 지정LOT | REQUIRED_LOT_ID |
| OUTBOUND_ORDER | SHIPMENT | 1 | 0..N | V1.4 직접 분할확정 제안 | OUTBOUND_ID |
| OUTBOUND_LINE | STOCK_COMMITMENT | 1 | 0..N | 주문 확보 | (OUTBOUND_LINE_ID,K) |
| STOCK_COMMITMENT | OUTBOUND_CHECK | 1 | 0..N | 피킹후 검수 | COMMITMENT_ID |
| WORK_EVENT | OUTBOUND_CHECK | 0..1 | 0..N | 불합격전환 후보 | FAIL_EVENT_ID |
| WORK_EVENT | SHIPMENT | 1 | 0..1 | 출고반영 | EVENT_ID |
| SHIPMENT | SHIPMENT_LINE | 1 | 1..N | 확정명세 | (SHIPMENT_ID,OUTBOUND_ID) |
| OUTBOUND_LINE | SHIPMENT_LINE | 1 | 0..N | 지시귀속 | (OUTBOUND_LINE_ID,OUTBOUND_ID) |
| STOCK_COMMITMENT | SHIPMENT_LINE | 1 | 0..N | 확보소진 | (COMMITMENT_ID,OUTBOUND_LINE_ID,SLICE_ID) |
| STOCK_SLICE | SHIPMENT_LINE | 1 | 0..N | 실제출고구획 | SLICE_ID |
| OUTBOUND_CHECK | SHIP_CHECK_USE | 1 | 0..N | 검수사용 | (CHECK_ID,COMMITMENT_ID) |
| SHIPMENT_LINE | SHIP_CHECK_USE | 1 | 1..N | 확정귀속 (검수 필수안) | (SHIPMENT_ID,SEQ_NO,COMMITMENT_ID) |
| WAREHOUSE | WAREHOUSE_TASK | 1 | 0..N | 센터 | WAREHOUSE_ID |
| PARTY | WAREHOUSE_TASK | 1 | 0..N | 화주 | OWNER_ID |
| WAREHOUSE_TASK | WAREHOUSE_TASK_LINE | 1 | 0..N | 작업명세 | TASK_ID |
| STOCK_SLICE | WAREHOUSE_TASK_LINE | 1 | 0..N | 출발구획 | FROM_SLICE_ID |
| LOCATION | WAREHOUSE_TASK_LINE | 1 | 0..N | 도착위치 | TO_LOCATION_ID |
| RECEIPT_LINE | WAREHOUSE_TASK_LINE | 0..1 | 0..N | 적치근거 | RECEIPT_LINE_ID |
| STOCK_COMMITMENT | WAREHOUSE_TASK_LINE | 0..1 | 0..N | 피킹근거 | COMMITMENT_ID |
| WAREHOUSE_TASK_LINE | WORK_EVENT | 0..1 | 0..N | 분할 실행 | TASK_LINE_ID |
| WAREHOUSE | STOCK_AVAIL_CTRL | 1 | 0..N | 센터 | WAREHOUSE_ID |
| PARTY | STOCK_AVAIL_CTRL | 1 | 0..N | 화주 | OWNER_ID |
| PRODUCT | STOCK_AVAIL_CTRL | 1 | 0..N | 상품 | PRODUCT_ID |
| STOCK_AVAIL_CTRL | STOCK_SLICE | 1 | 0..N | K 범위 | K |
| LOCATION | STOCK_SLICE | 1 | 0..N | 위치 | (LOCATION_ID,WAREHOUSE_ID) |
| LOT | STOCK_SLICE | 0..1 | 0..N | LOT | (LOT_ID,PRODUCT_ID) |
| STOCK_AVAIL_CTRL | STOCK_COMMITMENT | 1 | 0..N | K 범위 | K |
| STOCK_SLICE | STOCK_COMMITMENT | 0..1 | 0..N | 점유구획 | (SLICE_ID,K) |
| STOCK_SLICE | STOCK_HOLD | 1 | 0..N | 보류 | SLICE_ID |
| COMMAND_RECEIPT | WORK_EVENT | 1 | 0..N | 실행 | COMMAND_ID |
| WORK_EVENT | WORK_EVENT | 0..1 | 0..N | 원사건 | ORIGINAL_EVENT_ID |
| WORK_EVENT | STOCK_LEDGER | 1 | 0..N | 보유·확보 변경행 (해당 유형은 1..N) | EVENT_ID |
| STOCK_SLICE | STOCK_LEDGER | 0..1 | 0..N | 변동구획 (미할당만 NULL) | SLICE_ID |
| STOCK_COMMITMENT | STOCK_LEDGER | 0..1 | 0..N | 주문귀속 | COMMITMENT_ID 단독 FK 및 (COMMITMENT_ID,SLICE_ID); NULL 일치 서비스 검증 |
| STOCK_HOLD | WORK_EVENT | 0..1 | 0..N | 보류 및 해제 (전량 해제는 최대 2건) | HOLD_ID |

## 5. 영역별 Mermaid (편집 가능)

### 기준정보 (5)

```mermaid
erDiagram
    LOCATION["보관위치 (LOCATION)"]
    LOT["LOT (LOT)"]
    PARTY["거래주체 (PARTY)"]
    PRODUCT["상품 (PRODUCT)"]
    STOCK_AVAIL_CTRL["가용재고제어 (STOCK_AVAIL_CTRL)"]
    STOCK_SLICE["재고구획 및 현재고 (STOCK_SLICE)"]
    WAREHOUSE["센터 (WAREHOUSE)"]
    WAREHOUSE ||..o{ LOCATION : "센터"
    PRODUCT ||..o{ LOT : "상품"
    WAREHOUSE ||..o{ STOCK_AVAIL_CTRL : "센터"
    PARTY ||..o{ STOCK_AVAIL_CTRL : "화주"
    PRODUCT ||..o{ STOCK_AVAIL_CTRL : "상품"
    LOCATION ||..o{ STOCK_SLICE : "위치"
    LOT o|..o{ STOCK_SLICE : "LOT"
```

### 반입 V1.2 승인 (8)

```mermaid
erDiagram
    ARRIVAL["상품도착 (ARRIVAL)"]
    ARRIVAL_LINE["상품도착상세 (ARRIVAL_LINE)"]
    CUSTODY_MOVEMENT["인수 전 실물이동 (CUSTODY_MOVEMENT)"]
    INBOUND_LINE["반입예정상세 (INBOUND_LINE)"]
    INBOUND_ORDER["반입예정 (INBOUND_ORDER)"]
    INSPECTION["반입검수 (INSPECTION)"]
    RECEIPT["반입확정 (RECEIPT)"]
    RECEIPT_LINE["반입확정상세 (RECEIPT_LINE)"]
    STOCK_SLICE["재고구획 및 현재고 (STOCK_SLICE)"]
    WAREHOUSE_TASK_LINE["물류작업상세 (WAREHOUSE_TASK_LINE)"]
    WORK_EVENT["업무발생이벤트 (WORK_EVENT)"]
    INBOUND_ORDER ||..o{ INBOUND_LINE : "예정명세"
    ARRIVAL ||..o{ ARRIVAL_LINE : "도착명세"
    INBOUND_LINE o|..o{ ARRIVAL_LINE : "선택 예정"
    ARRIVAL_LINE ||..o{ INSPECTION : "판정"
    ARRIVAL_LINE ||..o{ RECEIPT_LINE : "실물출처"
    INSPECTION o|..o{ RECEIPT_LINE : "검수근거"
    RECEIPT ||..o{ RECEIPT_LINE : "인수명세"
    STOCK_SLICE ||..o{ RECEIPT_LINE : "인수구획"
    WORK_EVENT o|..o| RECEIPT_LINE : "반영 시 필수"
    ARRIVAL_LINE ||..o{ CUSTODY_MOVEMENT : "미인수실물"
    RECEIPT_LINE o|..o{ CUSTODY_MOVEMENT : "인수전환"
    RECEIPT_LINE o|..o{ WAREHOUSE_TASK_LINE : "적치근거"
```

### 공통 작업 V1.0 + A7 제안 (2)

```mermaid
erDiagram
    RECEIPT_LINE["반입확정상세 (RECEIPT_LINE)"]
    STOCK_COMMITMENT["재고확보 (STOCK_COMMITMENT)"]
    STOCK_SLICE["재고구획 및 현재고 (STOCK_SLICE)"]
    WAREHOUSE_TASK["물류작업 (WAREHOUSE_TASK)"]
    WAREHOUSE_TASK_LINE["물류작업상세 (WAREHOUSE_TASK_LINE)"]
    WORK_EVENT["업무발생이벤트 (WORK_EVENT)"]
    WAREHOUSE_TASK ||..o{ WAREHOUSE_TASK_LINE : "작업명세"
    STOCK_SLICE ||..o{ WAREHOUSE_TASK_LINE : "출발구획"
    RECEIPT_LINE o|..o{ WAREHOUSE_TASK_LINE : "적치근거"
    STOCK_COMMITMENT o|..o{ WAREHOUSE_TASK_LINE : "피킹근거"
    WAREHOUSE_TASK_LINE o|..o{ WORK_EVENT : "분할 실행"
```

### 반출 V1.4 승인 전 제안 (6)

```mermaid
erDiagram
    OUTBOUND_CHECK["반출검수 (OUTBOUND_CHECK)"]
    OUTBOUND_LINE["반출지시상세 (OUTBOUND_LINE)"]
    OUTBOUND_ORDER["반출지시 (OUTBOUND_ORDER)"]
    SHIPMENT["반출확정 (SHIPMENT)"]
    SHIPMENT_LINE["반출확정상세 (SHIPMENT_LINE)"]
    SHIP_CHECK_USE["검수사용 (SHIP_CHECK_USE)"]
    STOCK_COMMITMENT["재고확보 (STOCK_COMMITMENT)"]
    WORK_EVENT["업무발생이벤트 (WORK_EVENT)"]
    OUTBOUND_ORDER ||..o{ OUTBOUND_LINE : "지시명세 (제출 ≥1)"
    OUTBOUND_ORDER ||..o{ SHIPMENT : "V1.4 직접 분할확정 제안"
    OUTBOUND_LINE ||..o{ STOCK_COMMITMENT : "주문 확보"
    STOCK_COMMITMENT ||..o{ OUTBOUND_CHECK : "피킹후 검수"
    WORK_EVENT ||..o| SHIPMENT : "출고반영"
    SHIPMENT ||--|{ SHIPMENT_LINE : "확정명세"
    OUTBOUND_LINE ||..o{ SHIPMENT_LINE : "지시귀속"
    STOCK_COMMITMENT ||..o{ SHIPMENT_LINE : "확보소진"
    OUTBOUND_CHECK ||--o{ SHIP_CHECK_USE : "검수사용"
    SHIPMENT_LINE ||--|{ SHIP_CHECK_USE : "확정귀속 (검수 필수안)"
```

### 공통 재고 엔진 A7 V2.6 채택 (7)

```mermaid
erDiagram
    COMMAND_RECEIPT["업무명령접수 (COMMAND_RECEIPT)"]
    LOCATION["보관위치 (LOCATION)"]
    LOT["LOT (LOT)"]
    OUTBOUND_CHECK["반출검수 (OUTBOUND_CHECK)"]
    OUTBOUND_LINE["반출지시상세 (OUTBOUND_LINE)"]
    PARTY["거래주체 (PARTY)"]
    PRODUCT["상품 (PRODUCT)"]
    RECEIPT_LINE["반입확정상세 (RECEIPT_LINE)"]
    SHIPMENT["반출확정 (SHIPMENT)"]
    SHIPMENT_LINE["반출확정상세 (SHIPMENT_LINE)"]
    STOCK_AVAIL_CTRL["가용재고제어 (STOCK_AVAIL_CTRL)"]
    STOCK_COMMITMENT["재고확보 (STOCK_COMMITMENT)"]
    STOCK_HOLD["재고보류 (STOCK_HOLD)"]
    STOCK_LEDGER["통합 재고변경원장 (STOCK_LEDGER)"]
    STOCK_SLICE["재고구획 및 현재고 (STOCK_SLICE)"]
    WAREHOUSE["센터 (WAREHOUSE)"]
    WAREHOUSE_TASK_LINE["물류작업상세 (WAREHOUSE_TASK_LINE)"]
    WORK_EVENT["업무발생이벤트 (WORK_EVENT)"]
    STOCK_SLICE ||..o{ RECEIPT_LINE : "인수구획"
    WORK_EVENT o|..o| RECEIPT_LINE : "반영 시 필수"
    OUTBOUND_LINE ||..o{ STOCK_COMMITMENT : "주문 확보"
    STOCK_COMMITMENT ||..o{ OUTBOUND_CHECK : "피킹후 검수"
    WORK_EVENT ||..o| SHIPMENT : "출고반영"
    STOCK_COMMITMENT ||..o{ SHIPMENT_LINE : "확보소진"
    STOCK_SLICE ||..o{ WAREHOUSE_TASK_LINE : "출발구획"
    STOCK_COMMITMENT o|..o{ WAREHOUSE_TASK_LINE : "피킹근거"
    WAREHOUSE_TASK_LINE o|..o{ WORK_EVENT : "분할 실행"
    WAREHOUSE ||..o{ STOCK_AVAIL_CTRL : "센터"
    PARTY ||..o{ STOCK_AVAIL_CTRL : "화주"
    PRODUCT ||..o{ STOCK_AVAIL_CTRL : "상품"
    STOCK_AVAIL_CTRL ||..o{ STOCK_SLICE : "K 범위"
    LOCATION ||..o{ STOCK_SLICE : "위치"
    LOT o|..o{ STOCK_SLICE : "LOT"
    STOCK_AVAIL_CTRL ||..o{ STOCK_COMMITMENT : "K 범위"
    STOCK_SLICE o|..o{ STOCK_COMMITMENT : "점유구획"
    STOCK_SLICE ||..o{ STOCK_HOLD : "보류"
    COMMAND_RECEIPT ||..o{ WORK_EVENT : "실행"
    WORK_EVENT ||--o{ STOCK_LEDGER : "보유·확보 변경행"
    STOCK_SLICE o|..o{ STOCK_LEDGER : "변동구획"
    STOCK_COMMITMENT o|..o{ STOCK_LEDGER : "주문귀속"
    STOCK_HOLD o|..o{ WORK_EVENT : "보류 및 해제"
```

## 6. 불변식과 업무 규약
- 원장 ON_HAND_DELTA(기초 0) 합 = STOCK_SLICE.ON_HAND_QTY. 입고/출고는 양/음수, 내부 이동은 같은 상품·화주·LOT의 두 구획에 -/+ 기록.
- 구획별 확보 합(ALLOCATED + PICKED) = STOCK_SLICE.ALLOCATED_QTY. 미할당은 구획 NULL. 확보 행의 귀속/단계 불변, 잔량 0 행 보존.
- K별 미할당 합 = STOCK_AVAIL_CTRL.UNALLOC_RESERVED_QTY. 신규 가용 = 할당 가능 위치 AVAILABLE 구획의 (보유 - 전체 할당 - 유효 보류) 합 - 미할당. 음수 원값 보존, 신규 요청 제한.
- 주문별 확보잔량 + 유효출고 + 유효취소 ≤ 최초 지시량. 검수사용 합 = 확정상세 수량, 검수의 유효 합격량을 초과하지 않음. 복합 FK로 지시/확보/구획 일치.
- 반입 미인수 실물은 CUSTODY_MOVEMENT로 관리. 인수전환과 +원장 동일 커밋. 적치·피킹 작업 실적은 원장의 한 방향으로 집계.
- COMMAND_RECEIPT 1:0..N WORK_EVENT. 예약/할당/보류/해제도 WORK_EVENT를 생성한다. 예약·할당은 통합원장에 ON_HAND_DELTA=0 및 COMMITMENT_DELTA 비영을 기록한다. 보류·해제는 기존 사건 속성만 사용하여 통합원장 0행. 각 확보의 COMMITMENT_DELTA 합=OPEN_QTY. 명령은 사건을 통해 추적한다. 보류 증감은 WORK_EVENT.HOLD_QTY_DELTA(+/-), HOLD_ID로 추적한다. 최초 보류량 및 해제시각은 STOCK_HOLD에 유지하고 등록/해제 명령 FK는 제거하고 사건을 경유한다. 해제시각은 사건 POSTED_AT과 일치시키는 캐시다. 모든 재고 관련 변경 원자적 커밋. 잠금 순서는 DB-002에서 검증. WAREHOUSE_TASK_LINE 상품은 필수 FROM_SLICE_ID에서 조회한다. 출발구획은 불변이며 작업 헤더의 센터/화주와 일치 및 도착 위치의 센터 일치를 서비스에서 확인한다. WORK_EVENT의 SOURCE_SYSTEM은 명령에서 조회하고 SOURCE_KEY 전역 UK를 유지한다. 통합원장 유형은 EVENT_TYPE에서 조회한다. [[PRJ-001-Column-Redundancy-Review-v1.0]] 참조.
- 반입 헤더 RECEIPT는 예정 ID를 직접 보유하지 않음. 반출 V1.4는 합배송을 배송관리에서 처리하는 후보라 SHIPMENT.OUTBOUND_ID 필수. 두 경로 일치를 복합 FK로 검증.

## 7. V2.3 손계산 실습 PRJ-001-EX-007

공통 K = W1/O1/P1, LOT L1. 모든 수량 EA. RCV 입고장, A01 일반 보관, STG 출고장. 일반 보관만 신규 할당 가능. S1/S2/S3와 제어행은 0으로 사전 생성한 실습 조건. C0 미할당, C1 S2 할당, C2 S3 피킹 확보.

| 단계 | 실행 업무 | 지시 |
|---:|---|---|
| 1 | 반입예정 100 | INBOUND_ORDER / LINE 등록. 수불 없음. |
| 2 | 실물 도착 100 | ARRIVAL / LINE 및 미인수 도착 M1 기록. |
| 3 | 검수 정상90/불량10 | 정상 90, 불량 10. 아직 인수하지 않는다. |
| 4 | 반입확정 90 | RC1/RL1 등록, M2 인수전환. E01 원장으로 S1 증가. |
| 5 | 불량 반송 10 | 미인수 M3 회수. 확정재고 원장 없음. |
| 6 | 적치지시 90 | TP1/TL1 발행. 출발 S1, 목적 A01. |
| 7 | 1차 적치 60 | TL1 실행 E02. S1 → S2. |
| 8 | 2차 적치 30 | TL1 실행 E03. S1 → S2. |
| 9 | 반출지시 80 | OB1/OL1 발행. 아직 확보 없음. |
| 10 | 예약 80 | E08 RESERVE, C0 미할당 확보, 제어행 U 증가. |
| 11 | 할당 80 | E09 ALLOCATE, C0에서 C1(S2)으로 전환. |
| 12 | 피킹지시 80 | TK1/TL2 발행. 출발 S2, 목적 STG. |
| 13 | 1차 피킹 50 | E04, C1에서 C2(S3)로 점유와 보유 이동. |
| 14 | 검수 합격 50 | Q1 합격 50, 불합격 0. |
| 15 | 1차 반출 30 | SH1, Q1 사용 30, E05. |
| 16 | 보류 5 | E10 HOLD(+5), S2의 자유재고 5를 H1로 보류. |
| 17 | 2차 피킹 30 | E06, TL2 잔량 전부 실행. |
| 18 | 검수 합격 30 | Q2 신규 30만 합격. Q1의 남은 20은 유지. |
| 19 | 2차 반출 50 | SH2, Q1 잔량 20 + Q2 30 사용, E07. |
| 20 | 보류 해제 5 | E11 RELEASE_HOLD(-5), H1 전량 해제. 원장 없음. |

전체 정답: [[PRJ-001-EX-007-Full-Data-Simulation-v2.3]]. 단계별 행 변경 수: [[DML-comparison]]. 기존 v2.0 PDF/그림은 이전 버전 보존용이며 사건 수 및 확보 이력 FK가 다르다.

## 8. 남은 승인 및 검증
반출 V1.4 O14-D01~07, 공통 작업 귀속, 취소·복귀·부족/조정, 부분 역분개, 마감 및 물리 DDL은 미확정. 관계 끝의 카디널리티는 설계 후보이고 실제 FK 생성 여부와 별개다. 로컬 카드 및 DB는 수정하지 않았다. 검증 범위는 [[PRJ-001-A7-v2.6-Check]] 참조. Oracle/Rails 실행 및 성능 시험은 미실행.

## 9. 추가 통합 후보
[[PRJ-001-DM-005-Minimal-Entity-Review-v1.0]] 참조. 물류작업 단일화, 반출확정상세의 VIEW화, 보류의 사건화는 별도 승인 전 제안이며 이 ERD에는 반영하지 않는다.
