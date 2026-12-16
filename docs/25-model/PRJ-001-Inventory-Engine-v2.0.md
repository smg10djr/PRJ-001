---
project: PRJ-001
id: PRJ-001-INV-002
version: "2.0"
status: proposed
created: 2026-12-15
stack: [Oracle 19c, Rails 8, Hotwire]
tags: [PRJ-001, WMS, 재고엔진, 데이터모델링, 동시성]
---
# PRJ-001 공통 재고관리 엔진 V2.0

> [!abstract] 핵심 결정 후보
> 업무 서비스는 왜 재고를 변경하는지 판단한다. 재고 엔진은 그 변경을 일관된 사건, 원장, 현재고, 주문별 점유, 변경 이력으로 한 트랜잭션에 반영한다. 재고를 직접 수정하는 업무별 SQL은 허용하지 않는다. 기존 6개 핵심 엔터티를 재사용하고 가용 제어·보류·명령 접수·예약 변경 이력 4개 보조 엔터티를 함께 사용한다. 신규 테이블을 추가한다는 뜻은 아니다.

## 0. 문서 관리와 기준

- 저장 위치: `D:\Development\PRJ-001\docs\25-model\PRJ-001-Inventory-Engine-v2.0.md`
- 선행 문서: [[PRJ-001-Common-Warehouse-Task-Design-v1.0]], [[INBOUND-ERD-Approved-v1.2]], [[ADR-002]], [[PRJ-001-Outbound-v1.3.pdf|반출 V1.3]], [[INV-001]].
- 반입 V1.2 승인 범위를 보존한다. 반출 V1.3 및 공통 물류작업 V1.0은 통합 설계의 기준이며 신규 운영 승인을 의미하지 않는다. V2.0은 엔진 설계 버전이다(반출 전표 버전과 별개).
- 선행 공통 작업 Markdown 전문과 Library의 반출 V1.3 제약·가용 산식·이력 관련 발췌를 근거로 작성했다. 원본 엔터티 카드 전체와 실제 DB 스키마를 대조한 것은 아니다. 속성 및 코드 중 추가 제안은 승인 후 확정한다.
- 목표: 현재고 500만 건, 일 수불 100만 건. 실제 부하와 성능은 미검증.
- 기존 명칭 WORK_EVENT, STOCK_LEDGER, STOCK_SLICE, STOCK_BALANCE, RESERVATION, ALLOCATION을 사용한다. STOCK_TXN, STOCK_MOVEMENT, STOCK_POOL, STOCK_IDENTITY를 중복 도입하지 않는다.

## 1. 학습 목표: 재고 엔진은 무엇을 책임지는가

상품 100개가 있을 때 주문 A가 80개를 예약한다고 해서 실물이 20개가 되는 것은 아니다. 50개를 피킹해도 센터 전체에는 100개가 있다. 고객에게 30개를 출고했을 때 비로소 센터 보유량이 70개가 된다. 이 차이를 데이터 모델과 트랜잭션으로 강제하는 것이 재고 엔진이다.

| 관리 관점 | 핵심 질문 | 엔터티 | 성격 |
|---|---|---|---|
| 사건 | 무슨 업무가 언제 일어났는가? | WORK_EVENT | 확정 사실, 불변 |
| 수불 | 어느 구획이 얼마 증가·감소했는가? | STOCK_LEDGER | 부호 수량, 불변 |
| 구획 | 어느 화주의 어떤 상품이 어디에 어떤 상태로 존재하는가? | STOCK_SLICE | 재고 식별 차원 |
| 잔고 | 현재 몇 개가 있고 몇 개가 점유되었는가? | STOCK_BALANCE | 변경되는 투영값 |
| 약속 | 주문에 몇 개를 확보했는가? | RESERVATION | 주문별 잔량 |
| 점유 | 그 약속 중 어느 구획을 확보했는가? | ALLOCATION | 구획별 잔량 |
| 제어 | 같은 센터·화주·상품의 동시 변경을 어떻게 직렬화하는가? | STOCK_AVAIL_CTRL | 잠금 및 미할당 예약 캐시 |
| 제한 | 어느 구획의 몇 개를 사용 못 하는가? | STOCK_HOLD | 보류 사유 및 잔량 |
| 요청 | 동일 요청을 다시 받은 것인가? | COMMAND_RECEIPT | 명령 멱등성 |
| 점유 이력 | 예약·할당·출고·취소가 얼마나 바뀌었나? | RESERVATION_TXN | 부호 증감 이력 |

수불원장은 보유재고의 원본이며 예약 변경 원장은 주문 점유의 원본이다. STOCK_LEDGER만으로 예약 이력을 재생성할 수 없다. 업무 전표는 계약·검수·인수·출고의 증빙이므로 독립 유지한다.

## 2. 통합 ERD

```mermaid
erDiagram
    STOCK_AVAIL_CTRL ||--o{ STOCK_SLICE : 범위
    STOCK_AVAIL_CTRL ||--o{ RESERVATION : 예약범위
    STOCK_SLICE ||--|| STOCK_BALANCE : 잔고
    STOCK_SLICE ||--o{ STOCK_HOLD : 보류
    OUTBOUND_LINE ||--|| RESERVATION : 상세당예약
    RESERVATION ||--o{ ALLOCATION : 점유
    STOCK_SLICE ||--o{ ALLOCATION : 점유구획
    COMMAND_RECEIPT ||--o{ WORK_EVENT : 실행사건
    COMMAND_RECEIPT ||--o{ RESERVATION_TXN : 변경이력
    WORK_EVENT ||--o{ STOCK_LEDGER : 수불행
    STOCK_SLICE ||--o{ STOCK_LEDGER : 변동구획
    ALLOCATION o|--o{ STOCK_LEDGER : 주문귀속
    RESERVATION ||--o{ RESERVATION_TXN : 예약변경
    ALLOCATION o|--o{ RESERVATION_TXN : 할당변경
    WORK_EVENT o|--o{ RESERVATION_TXN : 수불연계
    WORK_EVENT o|--o{ WORK_EVENT : 원사건
```

COMMAND_ID의 WORK_EVENT 연결은 명시적 추적성을 위한 V2.0 제안이며 기존 원본 카드와 비교 후 확정한다. 이미 동일 관계가 다른 컬럼으로 구현되어 있으면 재사용한다. WORK_EVENT의 0..N 원장 관계는 비수불 사건을 허용하는 경우까지 표현한다. 재고 반영 유형(RECEIPT, PICK, SHIP 등)은 반드시 하나 이상의 원장행을 가져야 한다. 예약만 변경하는 명령은 WORK_EVENT를 필수로 만들지 않는다.

### 2.1 업무 연계

```mermaid
erDiagram
    ARRIVAL_LINE ||--o{ RECEIPT_LINE : 실제인수
    INSPECTION o|--o{ RECEIPT_LINE : 검수근거
    ARRIVAL_LINE ||--o{ CUSTODY_MOVEMENT : 미인수실물
    RECEIPT_LINE o|--o{ CUSTODY_MOVEMENT : 인수전환
    WORK_EVENT o|--o| RECEIPT_LINE : 인수반영
    WAREHOUSE_TASK ||--o{ WAREHOUSE_TASK_LINE : 작업지시
    WAREHOUSE_TASK_LINE o|--o{ WORK_EVENT : 분할실행
    OUTBOUND_LINE ||--|| RESERVATION : 예약
    RESERVATION ||--o{ ALLOCATION : 할당
    ALLOCATION ||--o{ OUTBOUND_CHECK : 피킹후판정
    ALLOCATION ||--o{ SHIPMENT_LINE : 출고귀속
    SHIPMENT ||--|{ SHIPMENT_LINE : 상세
    WORK_EVENT ||--o| SHIPMENT : 확정반영
    OUTBOUND_CHECK ||--o{ SHIP_CHECK_USE : 검수소진
    SHIPMENT_LINE ||--o{ SHIP_CHECK_USE : 사용량
    WORK_EVENT ||--o{ STOCK_LEDGER : 수불
```

인수는 RECEIPT_LINE당 이벤트 하나, 반출은 SHIPMENT당 이벤트 하나(여러 상세 및 원장행 가능)라는 선행 규약을 유지한다. 작성 중인 SHIPMENT의 EVENT_ID 필수 여부는 기존 상태 설계와 대조한다. 확정 후에는 이벤트 필수·유일. 반입 미인수 상품은 CUSTODY_MOVEMENT에만 남긴다.

## 3. 핵심 엔터티 속성 및 식별자

모든 수량은 기본단위 NUMBER(18,3), 잔량은 NOT NULL 및 0 이상, 증감은 부호 허용. ID는 NUMBER(19), 코드/문자열은 VARCHAR2, 시각은 프로젝트 공통 시간 정책에 따른 TIMESTAMP. K = (WAREHOUSE_ID, OWNER_ID, PRODUCT_ID). 아래는 설계 사전이며 완성 DDL은 아니다.

### 3.1 WORK_EVENT — 업무발생이벤트

한 행 = 실제로 반영된 하나의 업무 사건. 한 명령에서 여러 사건이 생길 수 있다.

| 속성 | 키/제약 | 의미 |
|---|---|---|
| EVENT_ID | PK | 사건 식별자 |
| SOURCE_SYSTEM, SOURCE_KEY | NOT NULL, 복합 UK | 사건 중복 방지 |
| PAYLOAD_HASH | NOT NULL | 정규화한 사건 내용의 해시 |
| EVENT_TYPE | 필수 | RECEIPT, PUTAWAY, PICK, SHIP, MOVE, STATUS_CHANGE, ADJUST, REVERSAL 등 |
| EFFECTIVE_DATE | 필수 | 재고 귀속 업무일자 |
| POSTED_AT | 필수 | 시스템에 반영한 시각(커밋 시각 그 자체는 아님) |
| ORIGINAL_EVENT_ID | 선택 자기 FK | 역분개 원사건 |
| TASK_LINE_ID | 선택 FK | 공통 작업 실적 근거 |
| COMMAND_ID | FK 제안 | 명령 접수 추적 |
| ACTOR_ID, CORRELATION_ID | 감사 속성 후보 | 실행자, 업무 연관 추적 |

성공한 사건만 커밋한다. 과거 사건의 수량이나 유효 상태를 UPDATE하여 지우지 않는다. 실패한 명령은 업무 트랜잭션과 별도의 운영 로그 정책으로 기록한다.

### 3.2 STOCK_LEDGER — 재고수불원장

한 행 = 사건으로 발생한 한 구획의 수량 증감(leg). PK는 (EVENT_ID, LEG_NO). 내부 이동의 두 leg를 묶기 위해 EVENT_ID를 사용한다.

| 속성 | 키/제약 | 의미 |
|---|---|---|
| EVENT_ID | PK 구성, FK | 업무발생이벤트 |
| LEG_NO | PK 구성 | 사건 내 순번 |
| SLICE_ID | 필수 FK | 변동 구획 |
| QTY_DELTA | 필수, 0 불가 | + 증가, − 감소 |
| ALLOCATION_ID | 조건부 FK | 피킹·반출·주문 귀속 복귀의 점유 근거 |
| EFFECTIVE_DATE | 복제 후보 | 기간 조회/파티션용, 도입 시 이벤트와 일치 강제 |

입고 +100, 출고 −30, 이동 −50/+50. 예약 및 할당 자체는 보유량을 바꾸지 않으므로 0수량 원장행을 만들지 않는다. 같은 구획에 여러 주문이 섞이면 출고 leg는 할당별로 구분한다. 피킹 출발 leg에는 출발 할당, 도착 leg에는 도착 할당을 기록한다. ALLOCATION_ID가 존재하면 해당 할당의 SLICE_ID와 원장 구획 일치 필수. 현재 할당잔량이 0이 되어도 과거 참조는 삭제하지 않는다.

### 3.3 STOCK_SLICE — 재고구획

한 행 = 동일한 K·위치·LOT·재고상태를 가진 재고의 식별 단위. 수량은 저장하지 않는다.

| 속성 | 키/제약 |
|---|---|
| SLICE_ID | PK |
| WAREHOUSE_ID, OWNER_ID, PRODUCT_ID | 필수 FK 및 K 참조 |
| LOCATION_ID | 필수 FK, 해당 센터와 일치 |
| LOT_ID | 선택 FK, 해당 상품과 일치 |
| STOCK_STATUS | 필수, AVAILABLE/DAMAGED 등 |

업무 UK = (K, LOCATION_ID, LOT_ID, STOCK_STATUS). LOT 미사용 구획도 중복 금지. Oracle 19c는 부분 NULL 복합 UK에서 동일 비NULL 조합을 중복 허용하지 않으므로 다른 구성 속성을 NOT NULL로 강제한 복합 UK로 검증 가능하다. 실제 DDL 및 NULL LOT 동시 생성 테스트 필요. 별도 예약용 구획을 주문마다 만들지 않는다. 위치·LOT·상태 변경은 구획의 키 속성 UPDATE가 아니라 다른 구획으로 수불 이동한다. 구획과 잔고는 같은 트랜잭션으로 생성한다. 시리얼·입고 원천별 추적이 필수인 경우 식별 차원을 재검토한다.

### 3.4 STOCK_BALANCE — 현재고

한 행 = 한 구획의 보유량 및 전체 점유량. PK = SLICE_ID, 동시에 FK. 0 ≤ ALLOCATED_QTY ≤ ON_HAND_QTY.

| 속성 | 의미 |
|---|---|
| SLICE_ID | 구획당 한 잔고 |
| ON_HAND_QTY | 확정 보유량 |
| ALLOCATED_QTY | 피킹 전/후를 포함한 해당 구획 점유량 합계 |
| UPDATED_AT | 갱신 시각 후보 |

RESERVED_QTY를 추가해 구획별 미할당 예약을 임의 배분하지 않는다. 미할당 예약은 K 단위 제어행에 있다. 예약 합계가 아니라 실제 할당 합계를 저장한다. 기초·반입·반출·기말은 기간 집계이므로 STOCK_BALANCE에 넣지 않는다.

### 3.5 RESERVATION — 재고예약

한 행 = 반출요청상세 하나의 약속 및 진행 집계. 지시 생성 시 잔량 0인 예약을 함께 생성한다. 부분 예약 및 재예약은 같은 행 갱신. 원지시량은 보존한다.

| 속성 | 키/의미 |
|---|---|
| RESERVATION_ID | PK |
| OUTBOUND_LINE_ID | 필수 UK, FK |
| K | STOCK_AVAIL_CTRL FK |
| REQUEST_QTY | 최초 요청량 |
| OPEN_QTY | 아직 출고하지 않은 예약잔량(할당 포함) |
| ALLOCATED_QTY | 피킹 전후 전체 할당잔량 |
| ISSUED_QTY | 유효 출고 누계 |
| CANCELLED_QTY | 유효 주문취소 누계 |

행 제약: 0 ≤ ALLOCATED_QTY ≤ OPEN_QTY, OPEN_QTY + ISSUED_QTY + CANCELLED_QTY ≤ REQUEST_QTY. 미할당 예약 = OPEN_QTY − ALLOCATED_QTY. 미처리 주문 = REQUEST_QTY − ISSUED_QTY − CANCELLED_QTY. 미예약 주문 = 미처리 주문 − OPEN_QTY. 원지시와 K·요청량 일치는 V1.3 복합 FK 규칙 유지.

### 3.6 ALLOCATION — 재고할당

한 행 = 특정 예약이 특정 구획을 점유한 잔량. 예약과 구획의 M:N 관계를 해소한다.

| 속성 | 키/의미 |
|---|---|
| ALLOCATION_ID | PK |
| RESERVATION_ID, SLICE_ID | 필수 FK, 복합 UK |
| K | 예약과 구획 양쪽 (ID,K) 복합 FK 후보; 필수 |
| ALLOC_QTY | 현재 점유 잔량 |
| ALLOC_STAGE | PICK 전 점유 / PICKED |

구획을 변경하면 기존 행의 구획 FK를 덮어쓰지 않는다. 출발 점유를 줄이고 도착 구획의 할당을 생성/증가한다. UK(RESERVATION_ID, SLICE_ID)는 한 예약의 한 구획에서 한 단계만 유지하는 초기 위치정책을 전제한다. 같은 구획에 두 단계가 공존하는 흐름은 초기 지원하지 않는다. 단계와 위치 정책의 일치를 검증한다. 0잔량은 참조 보존을 위해 유지한다.

## 4. 필수 보조 엔터티 — 여섯 개만으로는 부족한 이유

| 엔터티 | 핵심 키/수량 | 필수 규칙 |
|---|---|---|
| STOCK_AVAIL_CTRL | PK K, UNALLOC_RESERVED_QTY | 모든 K 단위 재고/보류/점유 변경 전에 잠금. 센터상품 등록 때 생성 |
| STOCK_HOLD | HOLD_ID PK, SLICE_ID FK, 유효 보류잔량 및 사유 | 보류 간 및 할당과 중복 금지. 활성 상태 정의는 기존 카드 확인 |
| COMMAND_RECEIPT | COMMAND_ID PK, UK(SOURCE_SYSTEM, REQUEST_KEY), PAYLOAD_HASH, 결과 | 동일 요청·동일 내용 재실행 없이 기존 결과 반환 |
| RESERVATION_TXN | TXN_ID PK, UK(COMMAND_ID, SEQ_NO), 예약/선택 할당/선택 이벤트 FK | D_OPEN_QTY, D_ALLOCATED_QTY, D_ISSUED_QTY, D_CANCELLED_QTY, 사유/시간/담당 기록 |

RESERVATION_TXN의 D_ALLOCATED_QTY는 연결된 할당의 증감이자 예약 전체 할당 변화의 해당 기여량이다. 재할당 −5/+5에서 예약 전체의 순변동은 0이다. D_OPEN_QTY 및 D_ISSUED_QTY는 한 변경에 한 번만 기록한다(출발과 도착에 중복 금지). 할당 증감이 0이 아니면 ALLOCATION_ID 필수. 명령 내 증감행을 합산하여 관련 캐시와 일치시킨다. 보류 사유별 이력은 기존 STOCK_HOLD 정의 확인 후 확정하고, 해제/조정 근거를 보존한다.

## 5. 재고 공식과 불변조건

```text
구획 보유 = 시작 잔고 + Σ STOCK_LEDGER.QTY_DELTA
구획 점유 = Σ 해당 구획 ALLOCATION.ALLOC_QTY
예약 점유 = Σ 해당 예약 ALLOCATION.ALLOC_QTY
K의 미할당 예약 = Σ (RESERVATION.OPEN_QTY - RESERVATION.ALLOCATED_QTY)
구획 여유 = 보유 - 점유 - 유효 보류
신규 가용 원값 = 할당 가능 위치 & AVAILABLE 구획의 여유 합계 - K의 미할당 예약
신규 예약 허용량 = max(0, 신규 가용 원값)
```

기초를 최초 입고/이관 원장으로 기록한 경우 전체 원장합 자체가 현재고다. 마감 기준점부터 계산하면 기준점 이후의 원장만 더한다(중복 합산 금지). 가용 계산에서 비가용 위치의 보유와 할당 모두 제외한다. 피킹 후 점유를 다시 차감하지 않는다. 보류는 점유와 겹치지 않는 수량만 저장하는 정책이다. 실제 부족 발견으로 가용 원값이 음수가 되는 것은 숨기지 않고 예외로 표시한다. 신규 예약은 거절하며 정상 일반 이동 등으로 기존 약속을 악화시키지 않는다. 이미 승인된 부족/조정 명령은 실제 사실을 기록하고 재예약 또는 미이행 예외를 처리해야 한다.

LOT 지정/최소 유통기한 주문은 K 전체 가용과 조건에 맞는 구획 여유를 동시에 검사해 즉시 할당한다. FIFO/FEFO는 후보 정렬 정책이며 출고의 실제 LOT를 변경하지 않는다. 입고 원천별 FIFO는 별도 발생원천 추적 요구 확인 전 보장하지 않는다.

## 6. 명령별 재고 변화 계약

| 명령(q>0) | 보유재고 | 예약 OPEN | 할당 | 제어행 미할당 | 원장 |
|---|---|---|---|---|---|
| Receive | +q | 0 | 0 | 0 | +q |
| Putaway | 출발 −q, 도착 +q | 0 | 0 | 0 | 2 legs |
| Reserve | 0 | +q | 0 | +q | 없음 |
| Allocate | 0 | 0 | +q | −q | 없음 |
| Deallocate (피킹 전) | 0 | 0 | −q | +q | 없음 |
| Release (미할당 예약 해제) | 0 | −q | 0 | −q | 없음 |
| Pick | 출발 −q, 도착 +q | 0 | 출발 −q, 도착 +q | 0 | 2 legs |
| Ship | −q | −q | −q | 0 | 할당별 −q |
| ReturnPicked (주문 점유 유지) | 출고장 −q, 보관장 +q | 0 | 출발 −q, 도착 +q | 0 | 2 legs |
| MoveFree | 출발 −q, 도착 +q | 0 | 0 | 0 | 2 legs |
| ChangeStatusFree | 정상 −q, 불량 +q | 0 | 0 | 0 | 2 legs |
| AdjustFree | ±q | 0 | 0 | 0 | ±q |

0은 변화 없음이다. Ship은 ISSUED_QTY도 +q 한다. Release는 약속 해제이지 주문취소가 아니다. 주문취소 시 CANCELLED_QTY 증가 및 필요 예약 해제는 한 명령에서 처리한다. 이미 피킹된 분의 초기 취소 정책 후보: 점유 유지 복귀 → 미사용 검수 판정 무효화 → 할당 해제 → 미할당 예약 해제 → 주문취소를 하나의 확정 처리로 묶거나 물리 복귀 완료 전 취소 요청 상태로 유지한다. 물리 이동을 수행하지 않고 자동으로 복귀 수불을 만들지 않는다. 취소 즉시 점유 해제 후 나중에 복귀하는 V1.3 예외 경로는 미복귀량 추적이 필요하므로 상세 정책 승인 전 구현 보류. 일반 이동으로 우회 금지.

센터 간 이동 및 실사조정은 후속 업무 정책을 통해 엔진을 호출한다. 센터 간 이동은 운송 중 재고·소유·마감 기준 확정 전 일반 센터 내 이동과 동일하게 구현하지 않는다. 실사 차이는 승인된 조정 사건으로 반영하되 기존 주문 점유/보류 침해 여부를 먼저 해결한다. 위 AdjustFree는 비점유 수량에 대한 기본 명령이며 부족 보류를 실사로 해소하는 명령에는 보류 해제와 조정을 함께 기록해야 한다.

## 7. 샘플 — 반입 100, 주문 A 80, 분할 출고 30/50

센터 W1, 화주 O1, 상품 P1, LOT L1. S1 입고장, S2 A01 보관장, S3 출고대기장. S2만 신규 할당 가능. 보류 0. 검사 합격 및 권한 확인은 가정한다.

| 단계 | S1 보유 | S2 보유 | S3 보유 | 총보유 | 미할당 | S2 점유 | S3 점유 | OPEN | 출고누계 | 신규가용 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 인수 100 | 100 | 0 | 0 | 100 | 0 | 0 | 0 | 0 | 0 | 0 |
| 적치 100 | 0 | 100 | 0 | 100 | 0 | 0 | 0 | 0 | 0 | 100 |
| 예약 80 | 0 | 100 | 0 | 100 | 80 | 0 | 0 | 80 | 0 | 20 |
| 할당 80 | 0 | 100 | 0 | 100 | 0 | 80 | 0 | 80 | 0 | 20 |
| 피킹 50 | 0 | 50 | 50 | 100 | 0 | 30 | 50 | 80 | 0 | 20 |
| 출고 30 | 0 | 50 | 20 | 70 | 0 | 30 | 20 | 50 | 30 | 20 |
| 피킹 30 | 0 | 20 | 50 | 70 | 0 | 0 | 50 | 50 | 30 | 20 |
| 출고 50 | 0 | 20 | 0 | 20 | 0 | 0 | 0 | 0 | 80 | 20 |

### 7.1 WORK_EVENT, STOCK_LEDGER

| 사건 | 유형 | 원장 (LEG_NO, SLICE_ID, QTY_DELTA, ALLOCATION_ID) |
|---|---|---|
| E1 | RECEIPT | (1,S1,+100,–) |
| E2 | PUTAWAY | (1,S1,−100,–), (2,S2,+100,–) |
| E3 | PICK | (1,S2,−50,A1), (2,S3,+50,A2) |
| E4 | SHIP | (1,S3,−30,A2) |
| E5 | PICK | (1,S2,−30,A1), (2,S3,+30,A2) |
| E6 | SHIP | (1,S3,−50,A2) |

6개 사건, 9개 원장행. 원장합: S1=100−100=0, S2=100−50−30=20, S3=50−30+30−50=0. 예약/할당 명령은 원장행 0개. RECEIPT_LINE→E1, PUTAWAY 작업→E2, PICK 작업→E3/E5, 두 SHIPMENT→E4/E6. 실제 분할 확정은 검수 소진 연결 SHIP_CHECK_USE를 포함한다.

### 7.2 피킹 50 직후 6개 핵심 테이블의 상태

WORK_EVENT E1/E2/E3 및 해당 원장 5행이 존재한다. STOCK_SLICE는 S1/S2/S3의 위치를 식별한다.

| STOCK_BALANCE.SLICE_ID | ON_HAND_QTY | ALLOCATED_QTY |
|---|---:|---:|
| S1 | 0 | 0 |
| S2 | 50 | 30 |
| S3 | 50 | 50 |

| RESERVATION_ID | OUTBOUND_LINE_ID | REQUEST_QTY | OPEN_QTY | ALLOCATED_QTY | ISSUED_QTY | CANCELLED_QTY |
|---|---|---:|---:|---:|---:|---:|
| R1 | OL1 | 80 | 80 | 80 | 0 | 0 |

| ALLOCATION_ID | RESERVATION_ID | SLICE_ID | ALLOC_QTY | 단계 |
|---|---|---|---:|---|
| A1 | R1 | S2 | 30 | 피킹 전 |
| A2 | R1 | S3 | 50 | PICKED |

STOCK_AVAIL_CTRL의 미할당=0. 신규 가용=(50−30)−0=20. 다른 주문 B는 S3의 50개를 신규 할당할 수 없다.

### 7.3 RESERVATION_TXN 예시

| 명령 | 순번 | 할당 | D_OPEN | D_ALLOCATED | D_ISSUED | D_CANCELLED | EVENT |
|---|---:|---|---:|---:|---:|---:|---|
| C3 예약 | 1 | – | +80 | 0 | 0 | 0 | – |
| C4 할당 | 1 | A1 | 0 | +80 | 0 | 0 | – |
| C5 피킹 | 1 | A1 | 0 | −50 | 0 | 0 | E3 |
| C5 피킹 | 2 | A2 | 0 | +50 | 0 | 0 | E3 |
| C6 출고 | 1 | A2 | −30 | −30 | +30 | 0 | E4 |
| C7 피킹 | 1 | A1 | 0 | −30 | 0 | 0 | E5 |
| C7 피킹 | 2 | A2 | 0 | +30 | 0 | 0 | E5 |
| C8 출고 | 1 | A2 | −50 | −50 | +50 | 0 | E6 |

최종 R1 OPEN=0, ALLOCATED=0, ISSUED=80, CANCELLED=0. A1/A2는 0으로 보존한다. 원장과 예약 이력은 서로 다른 사실을 증명한다.

## 8. Rails 8 서비스 구조와 Oracle 트랜잭션

```mermaid
flowchart TD
    U[Hotwire 또는 AI Agent] --> C[업무 명령 서비스]
    C --> P[업무별 정책: 인수·예약·피킹·출고·조정]
    P --> E[Inventory Engine: 변경 계획과 불변조건]
    E --> L[잠금 및 멱등성]
    E --> W[이벤트·원장·잔고 반영]
    E --> R[예약·할당·제어행·이력 반영]
    L --> DB[(Oracle 19c 단일 트랜잭션)]
    W --> DB
    R --> DB
```

권장 초기 구조: `app/services/inventory/` 아래 CommandRunner, LockManager, Availability, Posting, ReservationChange, Reconcile과 Receive/Pick/Ship 등의 업무 핸들러. 처음부터 범용 규칙 DSL이나 업무별 독립 원장 엔진을 만들지 않는다. 서비스가 생성한 변경 계획만 Posting에 전달하고 사용자가 임의 legs를 제출하는 API는 제공하지 않는다.

### 8.1 명령 멱등성

요청 키와 사건 키는 별개다. 외부 주문번호를 요청 키로 쓰면 다음 부분 출고가 거절되므로 각 실제 실행마다 새로운 요청 키가 필요하다. 네트워크 재시도는 동일 키 사용. canonical payload(업무유형, 대상, 수량 기본단위, 정책에 필요한 값)를 해시한다. 요청 키 동일+해시 동일이면 기존 성공 결과 반환, 다르면 충돌. 한 요청의 여러 사건은 안정적인 순번으로 사건 키 생성. UK 경쟁 시 Oracle의 중복키 예외 처리 후 저장된 커밋 결과를 조회한다. 다른 미완료 요청을 성공으로 간주하지 않는다. 동일 요청의 행 생성·업무 반영·결과 저장을 같은 트랜잭션으로 처리한다. 비즈니스 오류 로그는 별도 정책.

### 8.2 잠금 규약

1. 트랜잭션 시작 후 명령 접수 UK를 확보한다.
2. 불변 업무키로 관련 K 전체를 구한다. 여러 K는 정렬해 하나씩 잠근다.
3. 동일한 전역 순서로 업무 헤더/상세(갱신 필요시), 예약, 할당, 구획/잔고, 보류 등 변경 행을 잠근다. 다른 경로에서 반대 순서로 잠그지 않는다. 구체 계층은 구현 lock graph로 검증한다.
4. 잠근 다음 현재 수량, 참조, 유효 검수, 작업 잔량, 마감 상태를 다시 확인한다. 최초 UI 조회값은 승인 근거가 아니다.
5. 원장, 잔고, 할당, 이력, 업무전표를 일괄 반영한다. 실패하면 전체 ROLLBACK.

Oracle 예시(필수 제어행이 이미 존재한다는 전제):

```sql
SELECT unalloc_reserved_qty
  FROM stock_avail_ctrl
 WHERE warehouse_id = :warehouse_id
   AND owner_id = :owner_id
   AND product_id = :product_id
 FOR UPDATE;
```

없는 행은 잠기지 않는다. 제어행 누락은 오류로 중단하고 사전 등록/별도 통제된 생성 경로에서 복구한다. 신규 구획 역시 UK와 경쟁 처리 필요. 대기 사용자 상호작용 중 DB 잠금을 유지하지 않는다. Oracle 행 잠금은 트랜잭션 종료까지 유지되며 Rails의 비관적 잠금도 DB 잠금으로 연결되므로 실제 Oracle 어댑터의 동작을 검증한다.

### 8.3 피킹의 원자적 업데이트 예시

피킹 50 전에 S2 보유=100, 점유=80; S3 보유=0, 점유=0. 출발과 도착의 보유/점유를 같은 SQL 문에서 함께 변경하면 중간 CHECK 위반을 피할 수 있다.

```sql
UPDATE stock_balance
   SET on_hand_qty = on_hand_qty - :qty,
       allocated_qty = allocated_qty - :qty
 WHERE slice_id = :source_slice
   AND on_hand_qty >= :qty
   AND allocated_qty >= :qty;
-- 영향 행 1인지 확인. 이 조건만으로 주문 귀속을 검증할 수 없으므로 A1도 잠그고 검사한다.

UPDATE stock_balance
   SET on_hand_qty = on_hand_qty + :qty,
       allocated_qty = allocated_qty + :qty
 WHERE slice_id = :destination_slice;
-- 영향 행 1인지 확인.
```

동일 트랜잭션에 A1 −50, A2 +50, E3 및 원장 2행, 예약 이력 2행, 작업 완료량 +50을 기록한다. R1의 OPEN과 ALLOCATED는 변하지 않는다. 한 테이블만 성공하고 나머지를 나중에 배치로 맞추지 않는다.

### 8.4 Rails 의사코드

```ruby
# 실행 가능한 제품 코드가 아닌 설계용 인터페이스
class Inventory::Pick
  def call(cmd)
    ApplicationRecord.transaction do
      receipt = CommandReceipt.claim!(cmd) # UK 경쟁 처리는 구현 필요
      if receipt.replayed?
        receipt.result
      else
        scope = immutable_scope_for(cmd.task_line_id)
        Inventory::Locks.lock_scope!(scope)
        ctx = Inventory::PickPolicy.lock_and_validate!(cmd)
        plan = Inventory::PickPolicy.build_changes(ctx, cmd.quantity)
        event = Inventory::Events.append!(receipt, plan)
        Inventory::Posting.apply_balances_and_ledger!(event, plan)
        Inventory::ReservationChange.apply!(receipt, event, plan)
        Inventory::TaskProgress.apply!(ctx, plan)
        Inventory::Invariant.check_affected!(scope, plan)
        receipt.complete!(event_id: event.id)
      end
    end
  end
end
```

`claim!`, `lock_scope!` 등은 제안한 프로젝트 메서드로 Rails 내장 API가 아니다. 각 메서드는 외부 네트워크 호출이나 독립 커밋을 하지 않는다. 수량은 BigDecimal 또는 정수 최소단위로 다루고 Float를 피한다. 정책 위반/SQL 오류는 예외로 전파하여 롤백하며 데드락/일시 오류는 전체 명령을 동일 키로 제한적 재시도한다. 트랜잭션 내부 외부 메시지 발행은 피하고 필요 시 커밋 이후 처리/Outbox를 별도 검토한다.

## 9. 정정·일재고·월마감 연결

최초 반입 100, 출고 30, 잘못 반입한 10개 정정이면 유효 보유량 60. 최초 원장 +100과 −30을 수정/삭제하지 않는다. 승인된 반입 정정 사건은 −10 수불과 원래 업무 근거를 기록한다. 최초 인수 구획에 잔량이 없다면 실제 남은 구획과 후속 수불을 조사해야 하며 임의로 원구획을 음수로 만들지 않는다. 인수 원천이 합쳐진 구획의 개별 추적은 미확정이다.

정확한 역분개(원사건 전체 반대 legs)와 부분 수량 정정은 구분한다. 초기 자동 역분개 후보는 후속 사용이 없고 전체 원사건을 안전하게 취소할 수 있는 경우만 허용하며 동일 원사건에 중복 전체 역분개 금지. 부분 정정, 이미 출고된 재고의 복원, 주문 귀속 회복, 소급 기간의 후속 음수 검사, 월마감 이후 정정은 별도 승인된 정책 및 누적 한도 필요. 실제 고객 반품은 취소가 아닌 신규 반입 사실이다.

EFFECTIVE_DATE는 재고 업무일자, POSTED_AT은 반영 시각. 두 기준으로 '현재 알고 있는 과거 재고'와 '그 당시 기록한 재고'를 구분할 수 있도록 설계한다. 다만 완전한 당시 조회는 마감 버전·일관된 커밋 기준 등 추가 설계 필요. POSTED_AT만으로 정확한 커밋 순서를 보장하지 않는다.

일재고/월마감은 6개 핵심 엔진 밖의 조회 투영이다. 월 기준점 + 원장부터 구현하고 필요 시 희소 일별 수불 요약 추가. 기말=기초+반입−반출+이동입−이동출±조정. 같은 센터 내부 이동은 센터 전체에서 상쇄한다. 상태 전환을 위치 이동과 별도 집계할지 결정 필요. 소급 정정은 해당 기간 이후 기준점/집계에 재생성 또는 버전 갱신을 유발한다. 마감 동시성은 마감 범위에 맞는 공통 쓰기 게이트를 설계한 후 구현한다.

## 10. 대용량 조회와 대사

현재고 조회는 STOCK_SLICE 조건과 STOCK_BALANCE PK 조인으로 처리한다. 매 화면마다 수불원장 전량 SUM을 수행하지 않는다. 재고 엔진 가용 조회는 K 단위 후보 구획과 유효 보류를 집계한다. 보류 및 할당 1:N을 동시에 조인하면 수량이 곱해질 수 있으므로 먼저 각각 구획별 집계한다.

### 10.1 원장과 현재고 대사 SQL 예시

```sql
-- 전체 보유량이 초기 이관을 포함한 원장에 기록되어 있다는 전제.
-- 실제 운영에서는 동일 SCN/스냅샷 및 범위·기간 분할 대사 필요.
WITH l AS (
  SELECT slice_id, SUM(qty_delta) qty
  FROM stock_ledger GROUP BY slice_id
)
SELECT COALESCE(b.slice_id,l.slice_id) slice_id,
       b.on_hand_qty, NVL(l.qty,0) ledger_qty
FROM stock_balance b FULL OUTER JOIN l ON l.slice_id=b.slice_id
WHERE b.slice_id IS NULL OR b.on_hand_qty <> NVL(l.qty,0);
```

별도로 STOCK_SLICE 대비 누락 잔고, 구획별 ALLOCATION 합계, 예약별 ALLOCATION 합계, K별 미할당 예약, 예약 변경 이력 합계, 출고검수 사용량 및 작업 실적을 대사한다. 구획별 할당 대사 예시:

```sql
WITH a AS (
  SELECT slice_id, SUM(alloc_qty) qty
  FROM allocation GROUP BY slice_id
)
SELECT b.slice_id,b.allocated_qty,NVL(a.qty,0) allocation_qty
FROM stock_balance b LEFT JOIN a ON a.slice_id=b.slice_id
WHERE b.allocated_qty <> NVL(a.qty,0);
```

대사에서 차이가 나면 원인 이벤트/명령부터 조사한다. 운영 중 캐시를 무조건 UPDATE하는 자동 보정은 금지한다. 재생성은 일관된 스냅샷과 재반영 경계를 설계한 별도 관리 절차로 수행한다.

### 10.2 인덱스 후보

| 객체 | 인덱스/제약 후보 | 목적 |
|---|---|---|
| STOCK_SLICE | UK(K, LOCATION_ID, LOT_ID, STOCK_STATUS) | 재고 식별 및 K 범위 검색 |
| STOCK_BALANCE | PK(SLICE_ID) | 잔고 및 행 잠금 |
| STOCK_AVAIL_CTRL | PK(K) | K 직렬화 |
| WORK_EVENT | UK(SOURCE_SYSTEM,SOURCE_KEY), ORIGINAL_EVENT_ID, TASK_LINE_ID | 중복 방지, 정정, 실적 |
| STOCK_LEDGER | PK(EVENT_ID,LEG_NO), (SLICE_ID, EFFECTIVE_DATE, EVENT_ID) 후보 | 사건 조회, 기간 수불(일자 복제 시) |
| RESERVATION | UK(OUTBOUND_LINE_ID), K | 주문별 잔량 및 범위 대사 |
| ALLOCATION | UK(RESERVATION_ID,SLICE_ID), SLICE_ID | 점유 조회/대사 |
| RESERVATION_TXN | UK(COMMAND_ID,SEQ_NO), RESERVATION_ID | 이력 재생성 |
| STOCK_HOLD | (SLICE_ID, 상태) | 유효 보류 집계 |

일 100만 원장행이면 연 3.65억 행. 100만 이벤트라면 내부 이동 2 legs 등으로 더 증가할 수 있다. 업무일자 월 파티션 후보를 검토하되 19c 에디션·라이선스, PK와 파티션키, 로컬/글로벌 인덱스, 소급 INSERT를 실측해야 한다. 하루 평균 약 11.6 leg/s는 피크 처리량이나 명령 TPS를 뜻하지 않는다. 핫 상품 K 잠금 대기, 후보 구획 수, 인덱스 쓰기 비용, 배치와 온라인 경쟁, p95/p99 및 복구시간을 측정한다. 정확성 확보 전 K 잠금을 분산하지 않는다.

## 11. 구현 및 인수 테스트

| ID | 시나리오 | 기대 결과 |
|---|---|---|
| INV-T01 | 반입 100, 적치 100, 예약/할당 80, 피킹/출고 분할 | 최종 보유 20, 예약·점유 0, 원장합 일치 |
| INV-T02 | 예약 80 후 할당 80 | 신규 가용 20 유지, 보유 100 유지 |
| INV-T03 | 피킹 50 후 다른 주문 B 출고장 할당 | 거절, 주문 A 점유 유지 |
| INV-T04 | 동일 요청 키 재전송 | 중복 반영 없음; 다른 해시 거절 |
| INV-T05 | 보유 100에 동시 예약 80/80 | 합계 100 이내(전량 정책이면 한 요청 거절) |
| INV-T06 | 출발 잔고 UPDATE 후 예외 | 이벤트·원장·잔고·점유·명령 전체 롤백 |
| INV-T07 | 같은 NULL LOT 구획 동시 생성 | 구획 1행, 잔고 1행 |
| INV-T08 | 출고 30에 검수 합격 잔량 20 | 거절, 아무 수량도 변경되지 않음 |
| INV-T09 | 다른 화주 또는 LOT의 할당으로 피킹 | 거절 |
| INV-T10 | 미할당 예약 80인데 가용 위치에서 비가용 위치로 30 이동 | 기존 약속 침해로 정상 이동 거절 |
| INV-T11 | 점유와 보류의 중복 등록 | 거절 또는 승인된 점유 해제 후 보류 |
| INV-T12 | 50 피킹 중 실물 45, 부족 5 | 성공 45만 이동, 부족 별도 신고 및 보류/재할당 |
| INV-T13 | 피킹 완료 후 주문취소 | 실물 복귀 확인 전 타 주문 가용으로 전환 금지 |
| INV-T14 | 역분개 중복 및 후속 출고 존재 | 거절 또는 승인된 별도 정정 경로 |
| INV-T15 | 인수 전 불량 10 | 확정원장 및 보유재고 미포함 |
| INV-T16 | 원장·예약 이력 재생성 | 모든 캐시 및 주문별 점유와 일치 |
| INV-T17 | 소급 정정/월마감 경합 | 확정된 마감 정책 및 동시성 게이트 검증(정책 확정 후) |
| INV-T18 | 여러 K를 반대 입력순서로 처리 | 잠금 순서 동일, 교착/재시도 검증 |
| INV-T19 | 재고구획 신규 등록 후 잔고 생성 실패 | 구획도 롤백 |
| INV-T20 | 실제 100만 leg 규모 및 hot SKU 부하 | 목표 SLA/lock wait/복구시간 측정(목표 SLA 별도 확정) |

검증 수준: 동봉 선택 파일 `verify_inventory_engine_v2.py`로 수량 예제 및 일부 반례를 실행한다. Python 메모리 모델은 Oracle 잠금·멱등키 경쟁·SQL·검수·마감·Rails 구현을 검증하지 않는다. 위 20개는 인수 테스트 계획이지 모두 완료한 테스트가 아니다.

## 12. 개발 순서와 승인 후보

| 단계 | 구현 작업 | 완료 기준 |
|---|---|---|
| 1 | 기존 원본 카드 대조 및 Oracle 어댑터 호환 확인 | 명칭·PK/FK·시간·단위 계약 확정 |
| 2 | 구획·잔고·이벤트·원장·명령 접수 | 인수 및 내부이동, 롤백 및 중복 방지 테스트 |
| 3 | 예약·할당·가용 제어·변경 이력·보류 | 과예약 및 이중 점유 금지 |
| 4 | 공통 작업과 피킹·분할 반출 | 인수/검수/출고 연결 및 점유 이전 검증 |
| 5 | 부족, 복귀, 실사, 정정·이동 중 재고 | 현업 승인된 예외 정책 및 테스트 |
| 6 | 월마감·대사·성능 및 운영 모니터링 | 기간 정책 및 실측 SLA |

ADR 후보: INV2-01 원장/잔고/점유 분리; INV2-02 두 수준 멱등성; INV2-03 K 제어행 공통 잠금; INV2-04 피킹 시 주문점유 이전; INV2-05 원장과 예약 이력 재생성. 신규 제안: COMMAND_ID 이벤트 참조, 초기 복귀/전체 역분개 제한, 시간·파티션 정책. 모두 검토 전이며 기존 승인 문서 수정 없음.

미해결: 인수 원천/FIFO 추적 단위, 주문취소 후 미복귀량, 직접출고, 보류/재검 상세 이력, 마감과 쓰기 잠금, 센터 간 운송 중 소유·보유, 실사 승인, 정정 후 후속 수불, 실제 DB/어댑터 호환 및 성능. 이 문제를 해결하기 전 해당 기능을 운영 활성화하지 않는다.

## 13. 실습 문제

A01에 60, A02에 40개가 있다. 주문 A가 70개 예약하여 A01 60/A02 10 할당. A01에서 50개 피킹 후 30개 출고했다. 각 구획의 보유/점유, A의 OPEN 및 미할당, 신규 가용량, 원장 legs를 직접 작성한다.

정답: A01 보유10/점유10, A02 보유40/점유10, 출고장 보유20/점유20. 총보유70, OPEN40, 할당40, 미할당0, 신규가용30. 피킹 legs A01 −50/출고장 +50, 출고 leg 출고장 −30. 예약/할당은 수불 없음. 두 번째 주문은 가용 30 범위만 신규 확보 가능.

## 14. 참고자료

- 내부 기준: `PRJ-001-Common-Warehouse-Task-Design-v1.0.md` (전문), `PRJ-001-Outbound-v1.3.pdf` (Library 발췌), 반출 독립 검토(발췌), 반입 V1.2 승인 파생 문서(선행 모델 참조).
- [Oracle 19c SELECT FOR UPDATE](https://docs.oracle.com/en/database/oracle/oracle-database/19/sqlrf/SELECT.html)
- [Oracle 19c Data Integrity](https://docs.oracle.com/en/database/oracle/oracle-database/19/cncpt/data-integrity.html)
- [Oracle 19c SQL Processing for Application Developers](https://docs.oracle.com/en/database/oracle/oracle-database/19/adfns/sql-processing-for-application-developers.html)
- [Rails 8 Active Record Query Interface — Pessimistic Locking](https://guides.rubyonrails.org/v8.0.0/active_record_querying.html)
