---
project: PRJ-001
id: PRJ-001-ERD-004
version: "1.0"
status: proposed
created: 2026-12-15
stack: [Oracle 19c, Rails 8, Hotwire]
tags: [PRJ-001, WMS, ERD, Odoo, 물류작업, 재고엔진]
---
# PRJ-001 · Odoo 기반 공통 물류작업 모델과 반입·반출 ERD 통합 설계

> [!abstract] 결론
> 업무 전표, 실물 인수, 품질판정, 주문별 재고점유는 독립된 사실이므로 유지한다. 적치·피킹·복귀·센터 내 이동의 **작업지시와 재고변동 실행 패턴**만 공통화한다. 기존 `WORK_EVENT`와 `STOCK_LEDGER`를 재사용하여 별도 물류작업실적 테이블을 만들지 않는다. 최초 구현은 `WAREHOUSE_TASK`, `WAREHOUSE_TASK_LINE` 두 엔터티 추가로 제한한다. 예약과 할당을 하나로 합치거나 인수 전 실물을 확정재고에 포함하지 않는다.

## 0. 문서 위치와 승인 경계

- 선행 자료: [[INBOUND-ERD-Approved-v1.2]], [[ADR-002]], [[REQ-002]], [[INV-001]], [[PRJ-001-Outbound-v1.3.pdf|반출 업무 설계서 V1.3]].
- 반입 V1.2는 승인 범위 유지. 반출 V1.3은 구현·운영 승인 전인 수정 기준안이다.
- 본 문서는 공통 작업 통합 **제안서**이며 기존 승인 문서나 DB를 변경하지 않는다. 승인 후 원본 엔터티 카드·요구사항·ADR을 갱신하고 파생 ERD를 재생성한다.
- Oracle 19c, Rails 8, Hotwire. 현재고 500만 행·일수불 100만 행은 목표 규모이지 실측치가 아니다.
- 기존 반출 문서의 `WORK_EVENT`, `STOCK_LEDGER`, `RESERVATION`, `ALLOCATION`, `OUTBOUND_LINE` 명칭을 기준으로 한다. 과거 학습의 `STOCK_TXN`, `STOCK_MOVEMENT`, `STOCK_RESERVATION`, `STOCK_ALLOCATION`을 별도 신규 테이블로 중복 생성하지 않는다. 물리 명칭의 최종 결정은 기존 원본 카드와 대조 후 수행한다.

## 1. 학습 목표 — 왜 공통화하는가

기존 분석에서 적치, 피킹, 이동마다 지시·상세·실적을 따로 정의하면 작업자 배정, 분할 실행, 상태 전이, 멱등성, 오류 처리의 코드와 화면이 반복된다. 그러나 테이블 수를 줄이기 위해 모든 업무를 한 전표로 통합하는 것도 위험하다. 반입확정은 인수의 근거, 출고확정은 출고의 근거, 피킹은 내부 위치 이동이다. 세 업무의 재고 영향과 승인 조건이 다르다.

| 분류 | 질문 | 모델링 방침 |
|---|---|---|
| 업무 요청 | 무엇을 받거나 보내기로 했나? | 반입/반출 각각 유지 |
| 실물 사실 | 실제 무엇이 도착했나? | 도착·인수 전 실물 이력 유지 |
| 품질판정 | 합격인가, 불합격인가? | 입고검수·출고검수의 귀속 및 한도 유지 |
| 재고 확보 | 누구에게 몇 개를 약속/점유했나? | 예약·할당 분리 유지 |
| 물류 작업 | 누가 어디에서 어디로 몇 개 옮기나? | 공통 작업 지시 모델 |
| 실행 사실 | 실제로 몇 개 이동했나? | WORK_EVENT + STOCK_LEDGER |
| 현재 상태 | 지금 몇 개가 어디에 있는가? | STOCK_SLICE + STOCK_BALANCE |

공통화의 기준은 속성이 유사하다는 이유가 아니라 **행의 관리 단위, 생명주기, 무결성 규칙**이 일치하는지이다.

## 2. Odoo 19.0 실제 모델에서 배우는 것

공식 19.0 문서와 공개 `odoo/odoo` 19.0 브랜치의 stock 모델을 참조했다. 전체 Odoo 스키마 분석이나 실행 검증은 아니다. 아래는 확인한 핵심 모델과 PRJ-001에서의 대응 개념이다.

| Odoo 모델 | 역할 | PRJ-001 대응 | 주의 |
|---|---|---|---|
| `stock.picking` | 여러 이동을 묶는 작업/전송 문서 | WAREHOUSE_TASK | 이름이 picking이지만 출고 피킹만 의미하지 않음 |
| `stock.move` | 상품별 이동 계획 및 상태 | WAREHOUSE_TASK_LINE | 업무 전표와 동일하지 않음 |
| `stock.move.line` | 구체 위치·LOT 등의 이동 명세 | WORK_EVENT + STOCK_LEDGER, ALLOCATION 일부 | PRJ-001은 예약과 실행 원장을 분리하므로 1:1 대응 아님 |
| `stock.quant` | 위치·상품 등 재고 수량 및 예약량 | STOCK_SLICE + STOCK_BALANCE | Odoo 예약량 의미와 PRJ-001 미할당 예약량은 다름 |
| `stock.location` | 물리/논리 위치 | LOCATION | 외부 위치의 표현은 별도 정책 |
| `stock.picking.type` | 작업 유형 및 처리 설정 | TASK_TYPE 정책 | 초기에는 코드와 설정으로 구현 |
| `stock.route`, `stock.rule` | 연결된 이동 경로/규칙 | 작업 생성 정책(향후) | 초기부터 범용 규칙 엔진 구축하지 않음 |

### 2.1 코드에서 확인한 관계

- `stock_move.py`: `picking_id`로 작업 전표를 참조하고 `move_orig_ids`, `move_dest_ids`로 선후 이동을 연결한다.
- `stock_picking.py`: `backorder_id`로 분할 처리 후 남은 전송과 앞선 전송을 연결한다.
- `stock_move_line.py`: `_action_done`이 위치 간 quant 이동 및 필요시 출발 예약 해제를 처리한다.
- `stock_quant.py`: `available_quantity`는 기본적으로 `quantity - reserved_quantity`로 계산한다. 상품·위치·LOT·패키지·소유자 등 조건을 고려하는 예약 처리도 존재한다.

이것은 PRJ-001에 Odoo 스키마를 복제하라는 뜻이 아니다. 특히 Odoo의 위치 이동과 ABC 센터의 **검수 전 미인수 실물 / 인수 후 확정재고** 경계는 같은 의미라고 가정하지 않는다. 또한 Odoo의 quant 가용 공식만으로 PRJ-001의 미할당 예약·보류·출고대기장 제외 규칙을 표현할 수 없다.

### 2.2 단계 설정의 차이

| 구성 | 반입 | 반출 |
|---|---|---|
| 1단계 | 공급처 → 보관장소 | 보관장소 → 고객 |
| 2단계 | 공급처 → 입고장 → 보관장소 | 보관장소 → 출고장 → 고객 |
| 3단계 | 공급처 → 입고장 → 품질관리구역 → 보관장소 | 보관장소 → 포장구역 → 출고장 → 고객 |

Odoo는 창고 설정으로 이 흐름을 선택할 수 있다. PRJ-001에서도 센터별 작업 단계를 설정할 수 있으나, **단계 생략과 업무 규칙 생략은 다르다.** 예를 들어 직접출고 모드라도 재고점유·출고한도·멱등성 검증을 생략하지 않는다. 초기에는 2단계 표준 흐름을 구현하고 직접출고/포장 경로는 후속 승인 후 추가한다.

## 3. 기존 설계와 통합 경계

### 3.1 반입 V1.2: 승인 엔터티 유지

| 엔터티 | 판단 | 근거 |
|---|---|---|
| INBOUND_ORDER, INBOUND_LINE | 유지 | 최초 예정 및 상품별 약속 |
| ARRIVAL, ARRIVAL_LINE | 유지 | 무예정 도착, 실제 상품, 오배송, LOT, 수량 |
| INSPECTION | 유지 | 부분 검수와 재검, 인수 판단 |
| RECEIPT, RECEIPT_LINE | 유지 | 확정재고 인수 및 승인 근거 |
| CUSTODY_MOVEMENT | 유지 | 미인수 실물의 위치·반송·인수 전환 |
| 독립 PUTAWAY 지시/상세(구상) | 공통화 후보 | 확정재고 적치 지시를 공통 작업으로 구현 |

반입확정상세는 도착상세를 필수 참조한다. 예정상세 연결은 선택이며 검사 면제는 증빙이 있는 경우만 허용한다. 오배송 상품은 실제 상품으로 기록하되 원예정 수량을 자동 소진하지 않는다. 반입확정의 이벤트 귀속은 `RECEIPT_LINE.EVENT_ID`를 유지한다.

```mermaid
erDiagram
    INBOUND_ORDER ||--o{ INBOUND_LINE : 예정
    INBOUND_LINE o|--o{ ARRIVAL_LINE : 선택연결
    ARRIVAL ||--o{ ARRIVAL_LINE : 실제도착
    ARRIVAL_LINE ||--o{ INSPECTION : 검수
    ARRIVAL_LINE ||--o{ RECEIPT_LINE : 인수출처
    INSPECTION o|--o{ RECEIPT_LINE : 판정
    RECEIPT ||--o{ RECEIPT_LINE : 승인묶음
    STOCK_SLICE ||--o{ RECEIPT_LINE : 인수구획
    WORK_EVENT o|--o| RECEIPT_LINE : 인수반영
    ARRIVAL_LINE ||--o{ CUSTODY_MOVEMENT : 미인수실물
    RECEIPT_LINE o|--o{ CUSTODY_MOVEMENT : 인수전환
    RECEIPT_LINE o|--o{ WAREHOUSE_TASK_LINE : 적치요청근거
```

### 3.2 반출 V1.3: 주문별 점유 유지

| 엔터티 | 판단 | 근거 |
|---|---|---|
| OUTBOUND_ORDER, OUTBOUND_LINE | 유지 | ERP 요청, 분할 주문 및 최초 요청량 |
| RESERVATION | 유지 | 지시상세당 1행, 미할당 예약 포함 |
| ALLOCATION | 유지 | 예약이 어느 구획을 점유하는지 추적 |
| STOCK_AVAIL_CTRL | 유지 | 센터·화주·상품 제어행 및 미할당 예약량 |
| RESERVATION_TXN, COMMAND_RECEIPT | 유지 | 증감 이력, 요청 멱등성 |
| STOCK_HOLD | 유지 | 부족·파손 등 보류(할당과 중복 차감 금지) |
| OUTBOUND_CHECK, SHIP_CHECK_USE | 유지 | 피킹 후 할당별 판정 및 검수 소진 추적 |
| SHIPMENT, SHIPMENT_LINE | 유지 | 분할 반출 증빙과 주문·할당·구획 귀속 |
| 독립 PICK_MOVE / 피킹실적 | 미도입 | V1.3대로 이벤트와 원장에서 조회 |
| 피킹·복귀·이동 지시(구상) | 공통화 | WAREHOUSE_TASK 계열 사용 |

```mermaid
erDiagram
    OUTBOUND_ORDER ||--o{ OUTBOUND_LINE : 요청
    OUTBOUND_LINE ||--|| RESERVATION : 예약행
    STOCK_AVAIL_CTRL ||--o{ RESERVATION : 범위
    RESERVATION ||--o{ ALLOCATION : 구획점유
    STOCK_SLICE ||--o{ ALLOCATION : 재고구획
    ALLOCATION o|--o{ WAREHOUSE_TASK_LINE : 피킹복귀근거
    ALLOCATION ||--o{ OUTBOUND_CHECK : 피킹후검수
    ALLOCATION ||--o{ SHIPMENT_LINE : 출고귀속
    OUTBOUND_LINE ||--o{ SHIPMENT_LINE : 주문귀속
    SHIPMENT ||--o{ SHIPMENT_LINE : 확정상세
    OUTBOUND_CHECK ||--o{ SHIP_CHECK_USE : 판정소진
    SHIPMENT_LINE ||--o{ SHIP_CHECK_USE : 사용량
    WORK_EVENT ||--o| SHIPMENT : 출고반영
    RESERVATION ||--o{ RESERVATION_TXN : 증감이력
    COMMAND_RECEIPT ||--o{ RESERVATION_TXN : 요청근거
```

`STOCK_IDENTITY`, `STOCK_POOL`, `RESERVE_COVERAGE`는 반출 V1.3의 제거 기준을 뒤집지 않는다. 재고 구획은 `STOCK_SLICE`를 기준으로 한다. 피킹 완료 시 출발 할당의 일부를 도착 할당으로 이전하고 주문 귀속을 유지한다. 출고대기장의 재고를 다른 주문에게 새로 할당하지 않는다.

## 4. 공통 물류작업 ERD — V1.0 구현 후보

```mermaid
erDiagram
    WAREHOUSE_TASK {
        number TASK_ID PK
        string TASK_NO UK
        string TASK_TYPE
        number WAREHOUSE_ID FK
        number OWNER_ID FK
        string STATUS
        number ASSIGNED_USER_ID
        timestamp CREATED_AT
    }
    WAREHOUSE_TASK_LINE {
        number TASK_LINE_ID PK
        number TASK_ID FK
        number LINE_NO
        number PRODUCT_ID FK
        number FROM_SLICE_ID FK
        number TO_LOCATION_ID FK
        number RECEIPT_LINE_ID FK
        number ALLOCATION_ID FK
        number REQUEST_QTY
        number COMPLETED_QTY
        number CANCELLED_QTY
        string STATUS
    }
    WORK_EVENT {
        number EVENT_ID PK
        string SOURCE_SYSTEM
        string SOURCE_KEY
        string PAYLOAD_HASH
        string EVENT_TYPE
        number TASK_LINE_ID FK
        number ORIGINAL_EVENT_ID FK
        date EFFECTIVE_DATE
        timestamp POSTED_AT
    }
    STOCK_LEDGER {
        number EVENT_ID PK,FK
        number LEG_NO PK
        number SLICE_ID FK
        number ALLOCATION_ID FK
        number QTY_DELTA
    }
    STOCK_SLICE {
        number SLICE_ID PK
        number WAREHOUSE_ID FK
        number OWNER_ID FK
        number PRODUCT_ID FK
        number LOCATION_ID FK
        number LOT_ID FK
        string STOCK_STATUS
    }
    STOCK_BALANCE {
        number SLICE_ID PK,FK
        number ON_HAND_QTY
        number ALLOCATED_QTY
    }
    WAREHOUSE_TASK ||--o{ WAREHOUSE_TASK_LINE : 구성
    WAREHOUSE_TASK_LINE o|--o{ WORK_EVENT : 분할실행
    WORK_EVENT ||--|{ STOCK_LEDGER : 원장행
    STOCK_SLICE ||--o{ STOCK_LEDGER : 수불구획
    STOCK_SLICE ||--|| STOCK_BALANCE : 현재고
    STOCK_SLICE ||--o{ WAREHOUSE_TASK_LINE : 출발구획
    LOCATION ||--o{ WAREHOUSE_TASK_LINE : 도착위치
    RECEIPT_LINE o|--o{ WAREHOUSE_TASK_LINE : 적치근거
    ALLOCATION o|--o{ WAREHOUSE_TASK_LINE : 점유근거
    ALLOCATION o|--o{ STOCK_LEDGER : 주문추적
    WORK_EVENT o|--o{ WORK_EVENT : 역분개원사건
```

> [!note] 도식 범위
> 이 그림은 재고를 실제 변경하는 이벤트와 작업의 통합 경계만 표시한다. 인수 전 실물 이력, 예약만 변경하는 명령, 비수불 작업 등은 별도 도식/모델에 유지한다. `WORK_EVENT` 전체에 항상 원장행이 필수라고 확대 해석하지 않는다. 기존 이벤트 타입 정의와 대조가 필요하다.

### 4.1 WAREHOUSE_TASK — 작업 지시 헤더

한 센터, 한 화주, 한 작업유형의 작업 묶음 한 건. 작성 중에는 상세 0행을 허용하고 지시 시 1행 이상을 검증한다. 한 작업에 여러 주문의 작업상세를 담을 수 있지만, 한 상세는 하나의 출발 구획과 하나의 귀속 근거만 사용한다.

| 컬럼 | Oracle 타입(제안) | 제약 / 의미 |
|---|---|---|
| TASK_ID | NUMBER(19) | PK, 시퀀스 또는 프로젝트 ID 정책 |
| TASK_NO | VARCHAR2(50 CHAR) | NOT NULL, UK |
| TASK_TYPE | VARCHAR2(20 CHAR) | PUTAWAY / PICK / RETURN_TO_STOCK / INTERNAL_MOVE |
| WAREHOUSE_ID, OWNER_ID | NUMBER(19) | NOT NULL, FK, 센터·화주 경계 |
| STATUS | VARCHAR2(20 CHAR) | DRAFT / READY / IN_PROGRESS / DONE / CANCELLED / CLOSED_PARTIAL |
| ASSIGNED_USER_ID | NUMBER(19) | 선택, 담당 작업자 |
| CREATED_AT, STARTED_AT, COMPLETED_AT | TIMESTAMP(6) | 지시/착수/완료 시각(시각 표준은 기존 정책 준수) |

### 4.2 WAREHOUSE_TASK_LINE — 작업 지시 명세

한 행은 동일 상품·출발구획·도착위치·작업 근거의 요청수량이다. 같은 상품을 A-01과 A-02에서 집품하면 두 행이다. 목적 위치가 변경되면 미처리 잔량을 취소하고 새 명세를 발행하는 것을 기본으로 한다. 확정된 지시의 수량·근거는 덮어쓰지 않는다.

| 컬럼 | Oracle 타입(제안) | 제약 / 의미 |
|---|---|---|
| TASK_LINE_ID | NUMBER(19) | PK |
| TASK_ID | NUMBER(19) | 필수 FK |
| LINE_NO | NUMBER(10) | UK(TASK_ID, LINE_NO) |
| PRODUCT_ID | NUMBER(19) | 필수 FK, 출발구획 상품과 일치 |
| FROM_SLICE_ID | NUMBER(19) | 필수 FK, 기존 구획 |
| TO_LOCATION_ID | NUMBER(19) | 필수 FK, 같은 센터의 허용 위치 |
| RECEIPT_LINE_ID | NUMBER(19) | 선택 FK, 적치 요청의 출처 |
| ALLOCATION_ID | NUMBER(19) | 선택 FK, 피킹·주문 복귀의 출발 점유 |
| REQUEST_QTY | NUMBER(18,3) | > 0, 최초 요청량, 기준단위 |
| COMPLETED_QTY | NUMBER(18,3) | >= 0, 유효 실행 합계 캐시 |
| CANCELLED_QTY | NUMBER(18,3) | >= 0, 승인된 지시 취소량 |
| STATUS | VARCHAR2(20 CHAR) | 진행상태 캐시/제어 |

행 제약: `COMPLETED_QTY + CANCELLED_QTY <= REQUEST_QTY`. ID의 선택 여부는 유형별로 제한한다.

| TASK_TYPE | RECEIPT_LINE_ID | ALLOCATION_ID | 실행 정책 |
|---|---|---|---|
| PUTAWAY | 필수 | NULL | 인수된 상품만, 미점유 이동 가능량 내 |
| PICK | NULL | 필수 | 출발 할당을 사용, 도착 PICKED 할당 생성/증가 |
| RETURN_TO_STOCK | NULL | 조건부 | 주문 취소 전 점유 복귀 또는 취소 후 귀속된 복귀 작업. 후자는 잔량 0인 원할당 참조 및 미복귀량 검증 필수 |
| INTERNAL_MOVE | NULL | NULL | 초기에는 미할당·미보류의 이동 가능량만 |

RETURN_TO_STOCK은 초기에는 주문 귀속 복귀만 허용하여 ALLOCATION_ID를 필수로 둘 것을 권장한다. 출고대기장에 여러 주문의 물량이 섞일 경우 취소 후 할당이 0이어도 원할당별 미복귀량은 `RESERVATION_TXN`과 복귀 이벤트로 검증해야 한다. 추적 근거가 확정되기 전에는 복귀 자동화 구현을 보류한다. 일반 이동으로 이 규칙을 우회하지 않는다.

`FROM_SLICE_ID`, `PRODUCT_ID`는 의도적인 중복 참조이다. 서비스 또는 복합 FK로 일치 보장한다. 동일 센터·화주·상품을 강제하며 LOT/상태가 바뀌는 작업은 일반 이동에서 허용하지 않는다. 단일 행 CHECK는 다른 테이블의 유형이나 합계를 검사할 수 없으므로 서비스와 트랜잭션 검증이 필요하다.

### 4.3 실적을 별도 테이블로 만들지 않는 이유

`WORK_EVENT`는 실제 반영 사건, `STOCK_LEDGER`는 사건별 부호 수량이다. 여기에 `WORK_EVENT.TASK_LINE_ID` 선택 FK를 추가하는 안을 제안한다. 한 작업상세가 60개, 40개로 나누어 실행되면 이벤트가 두 개 생기고 각 이동마다 원장 두 행이 생성된다. 작업자·발생 시각은 기존 WORK_EVENT의 감사 속성을 사용하고, 없다면 실제 컬럼을 확인한 뒤 추가한다.

`COMPLETED_QTY`는 편의상 보관하는 집계값으로 원장과 이벤트에서 재생성할 수 있어야 한다. 이동 사건의 출발 음수와 도착 양수를 둘 다 합산하면 0이므로 실적은 한쪽 leg만 기준으로 집계한다. 역분개는 원사건 참조와 역방향 leg를 사용하고 실적은 유효 완료량에서 차감한다. 동일 사건의 중복 역분개 또는 원수량 초과 정정을 금지한다. 반려·부족 신고는 성공 이동 사건으로 기록하지 않는다.

작업 실패, 실물 부족, 작업자 시도까지 모두 기록할 별도 실행 로그가 필요할 경우 후속 엔터티를 검토한다. 현재 제안은 **성공한 재고 이동 실적**만 원장으로 대체한다.

### 4.4 왜 TASK_DEMAND_LINK를 지금 만들지 않는가

초기에는 피킹 상세 1행당 출발 할당 1행을 참조한다. 여러 주문을 한 작업 헤더로 묶더라도 각 상세를 주문별로 분리하면 된다. 예를 들어 주문 A 30개와 B 20개를 같은 위치에서 집품하면 한 TASK 아래 두 LINE을 생성한다. 동일 작업상세 자체가 여러 주문을 통합하여 실행되고 나중에 수량을 배분해야 하는 Wave 피킹을 도입할 때 `TASK_DEMAND_LINK`와 귀속수량을 별도로 설계한다. M:N 요구가 확인되기 전에는 선제 도입하지 않는다.

### 4.5 테이블 수 비교 — 동일 범위 기준

| 방식 | 지시/실적 전용 신규 테이블 |
|---|---:|
| 적치·피킹·복귀·센터내 이동 각각 헤더+상세+실적 | 12 (가상의 독립 구현) |
| 공통 헤더+상세+실적 | 3 |
| 공통 헤더+상세, 기존 이벤트/원장 실적 재사용 | 2 |

12→2는 가상 신규 구현 비교이지 기존 운영 테이블 10개 삭제라는 의미가 아니다. 반입·반출·예약·검수·원장·보류·예외처리는 별도 범위라 포함하지 않는다. 전체 WMS 테이블 수를 확정하지 않는다.

## 5. 실제 데이터 흐름 — 반입 100개에서 반출 80개까지

가정: 센터 W1, 화주 O1, 상품 P001, LOT L01, 기본단위 EA, 최초 재고 0, 보류 없음. 입고장은 신규 할당 불가, 보관장 A01은 할당 가능, 출고장 OUT은 신규 할당 불가. 같은 센터 내 위치 이동은 회사 및 센터 총 보유량을 바꾸지 않는다.

```mermaid
flowchart LR
    A[반입예정] --> B[실제도착] --> C[검수] --> D[반입확정]
    D --> E[입고장 재고]
    E -->|PUTAWAY| F[보관장 재고]
    G[반출요청] --> H[예약] --> I[할당]
    F --> I
    I -->|PICK| J[출고장 재고와 주문 점유]
    J --> K[출고검수] --> L[반출확정]
    L --> M[고객 출고]
```

### 5.1 반입 전표 및 재고구획

| 업무 기록 | 식별자 | 수량 | 비고 |
|---|---|---:|---|
| INBOUND_LINE | IL1 | 100 | 예정 |
| ARRIVAL_LINE | AR1 | 100 | 실제 도착 |
| INSPECTION | IN1 | 100 | 전량 합격 |
| RECEIPT_LINE | RL1 | 100 | 입고장 S1으로 인수, E01 참조 |

| SLICE_ID | 위치 | 상품 | LOT | 신규할당 |
|---|---|---|---|---|
| S1 | 입고장 | P001 | L01 | 불가 |
| S2 | A01 | P001 | L01 | 가능 |
| S3 | OUT | P001 | L01 | 불가 |

도착 시 CUSTODY_MOVEMENT에 +100에 해당하는 외부→미인수 실물 이동을 남긴다. 인수 시 해당 실물 잔량은 0이 되고 확정재고 S1이 100 증가한다. 둘을 동시에 확정재고로 집계하지 않는다. 적치로 S1의 재고를 S2로 이동한다.

### 5.2 공통 작업 헤더/상세

| TASK_ID | TYPE | 상태(최종) |
|---|---|---|
| T01 | PUTAWAY | DONE |
| T02 | PICK | DONE |

| TASK_LINE_ID | TASK | 출발 | 도착 | 인수근거 | 출발할당 | 요청 | 완료(최종) |
|---|---|---|---|---|---|---:|---:|
| TL01 | T01 | S1 | A01 | RL1 | — | 100 | 100 |
| TL02 | T02 | S2 | OUT | — | AL1 | 80 | 80 |

적치 TL01은 60, 40으로 분할 실행한다. 반출요청 OL1은 80개를 예약하고 S2에 전량 할당(AL1)한다. 피킹 TL02는 50, 30으로 분할 실행한다. 출고장에는 동일 예약 R1의 AL2를 생성/갱신한다.

### 5.3 WORK_EVENT 및 STOCK_LEDGER

| EVENT_ID | 유형 | TASK_LINE_ID | 근거 / 설명 |
|---|---|---|---|
| E01 | RECEIPT | — | RL1 인수 100 |
| E02 | PUTAWAY | TL01 | 60 적치 |
| E03 | PUTAWAY | TL01 | 40 적치 |
| E04 | PICK | TL02 | 50 피킹 |
| E05 | SHIP | — | SH1 30 출고, 검수 통과 가정 |
| E06 | PICK | TL02 | 30 피킹 |
| E07 | SHIP | — | SH2 50 출고, 검수 통과 가정 |

| EVENT | LEG_NO | 구획 | ALLOCATION_ID | QTY_DELTA |
|---|---:|---|---|---:|
| E01 | 1 | S1 | — | +100 |
| E02 | 1 | S1 | — | -60 |
| E02 | 2 | S2 | — | +60 |
| E03 | 1 | S1 | — | -40 |
| E03 | 2 | S2 | — | +40 |
| E04 | 1 | S2 | AL1 | -50 |
| E04 | 2 | S3 | AL2 | +50 |
| E05 | 1 | S3 | AL2 | -30 |
| E06 | 1 | S2 | AL1 | -30 |
| E06 | 2 | S3 | AL2 | +30 |
| E07 | 1 | S3 | AL2 | -50 |

SHIPMENT SH1/SH2는 각각 이벤트 E05/E07과 연결하고, SHIPMENT_LINE은 OL1, AL2, S3 및 확정량을 참조한다. 출고검수의 유효 합격량을 소진하는 SHIP_CHECK_USE는 생략 표기했으나 실제 구현에서 생략하지 않는다.

### 5.4 예약·할당·가용수량 검산

`OPEN_QTY = 미할당 예약 + 피킹 전 점유 + 피킹 후 점유`이며 신규 가용 원값은 **할당 가능 구획의 (보유−할당−유효 보류) 합계−미할당 예약량**이다. 출고대기장 점유를 두 번 차감하지 않는다. 신규 가용 원값이 음수이면 부족 상태로 검출하고, 화면에서 신규 예약 허용량만 0으로 표시한다.

| 사건 | 입고장 | A01 보유 | OUT 보유 | 총보유 | 미할당 예약 | 피킹 전 할당 | 피킹 후 할당 | 예약잔량 | 누적 출고 | 신규 가용 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 인수 100 | 100 | 0 | 0 | 100 | 0 | 0 | 0 | 0 | 0 | 0 |
| 적치 60 | 40 | 60 | 0 | 100 | 0 | 0 | 0 | 0 | 0 | 60 |
| 적치 40 | 0 | 100 | 0 | 100 | 0 | 0 | 0 | 0 | 0 | 100 |
| 예약 80 | 0 | 100 | 0 | 100 | 80 | 0 | 0 | 80 | 0 | 20 |
| 할당 80 | 0 | 100 | 0 | 100 | 0 | 80 | 0 | 80 | 0 | 20 |
| 피킹 50 | 0 | 50 | 50 | 100 | 0 | 30 | 50 | 80 | 0 | 20 |
| 출고 30 | 0 | 50 | 20 | 70 | 0 | 30 | 20 | 50 | 30 | 20 |
| 피킹 30 | 0 | 20 | 50 | 70 | 0 | 0 | 50 | 50 | 30 | 20 |
| 출고 50 | 0 | 20 | 0 | 20 | 0 | 0 | 0 | 0 | 80 | 20 |

피킹 후 다른 주문 B가 OUT의 50개를 할당할 수 없다. S2에 남은 20개만 신규 예약 가능하다. 피킹은 출고가 아니다. 실제 확정 출고만 센터 보유량을 차감한다.

### 5.5 검수 불량 10개의 별도 사례

예정 100, 도착 100, 합격 90, 불합격 10이면 RECEIPT_LINE 및 원장에는 +90만 남는다. CUSTODY_MOVEMENT에서 미인수 실물 10은 반송대기 후 공급업체 회수로 0이 된다. 불합격 10을 STOCK_LEDGER의 일반 이동으로 기록하지 않는다. 인수 후 파손이라면 별도의 상태 전환 이벤트로 정상 구획 -10, 불량 구획 +10을 기록한다. 총 확정 보유량은 그대로이며 가용량만 감소한다.

## 6. 트랜잭션 및 서비스 설계

### 6.1 명령과 서비스의 책임

```mermaid
flowchart TD
    A[Hotwire 작업화면 또는 AI 업무명령] --> B[권한 및 입력 검증]
    B --> C[Command service]
    C --> D[예약·할당 서비스]
    C --> E[물류작업 서비스]
    C --> F[반입·반출 확정 서비스]
    D --> G[Inventory engine]
    E --> G
    F --> G
    G --> H[(Oracle 19c 원장 및 현재고)]
```

서비스는 업무 의미를 분리하되 같은 트랜잭션 안에서 공통 재고 엔진을 호출한다. AI가 UPDATE/INSERT를 직접 생성해 수량을 변경하지 않는다. 서비스의 이름은 제안이며 기존 코드 네이밍과 맞춘다.

| 명령 | 책임 | 자동 반영 |
|---|---|---|
| ReceiveStock | 인수 한도·판정·승인 검증 | RECEIPT_LINE, CUSTODY_MOVEMENT, WORK_EVENT, STOCK_LEDGER, STOCK_BALANCE |
| ReserveStock | 예약 가능한 수량 검증 | RESERVATION, STOCK_AVAIL_CTRL, RESERVATION_TXN |
| AllocateStock | LOT·위치·보류 정책 검증 | ALLOCATION, STOCK_BALANCE 점유, RESERVATION 및 제어행 |
| ExecuteWarehouseTask | 작업잔량과 유형별 한도 확인 | WORK_EVENT, STOCK_LEDGER, STOCK_BALANCE, 해당 할당, 작업완료량 |
| ConfirmShipment | 피킹 후 주문점유와 합격 미사용량 검증 | SHIPMENT, SHIP_CHECK_USE, 원장, 보유·예약·할당 감소 |
| ReverseEvent | 원사건/기간/후속 사용량 검증 | 반대 원장행, 관련 집계 및 역분개 이력 |

### 6.2 ExecuteWarehouseTask 의사코드 (Rails 8)

```ruby
# 설계용 의사코드: 프로젝트 모델명/Oracle 어댑터에 맞게 구현 및 테스트 필요
ApplicationRecord.transaction do
  command = command_receipts.claim!(source_system:, request_key:, payload_hash:)
  if command.replayed?
    command.saved_result
  else
    # 불변의 센터·화주·상품 키를 얻고 모든 쓰기 경로가 동일 순서로 잠근다.
    locks.acquire_scope_rows!(scope_keys.sort)
    task_line = task_lines.lock_and_reload!(task_line_id)
    task = task_line.task
    policy = policies.fetch(task.task_type)
    policy.validate_task!(task, task_line, quantity)

    # 출발/도착 구획, 필요한 예약 및 할당을 공통 규약으로 잠근다.
    context = policy.lock_and_validate_inventory!(task_line, quantity)
    event = events.create_for_task!(command, task_line, context)
    inventory.post_legs!(event, context.ledger_legs)
    policy.apply_allocation_changes!(context, event)
    task_progress.apply!(task_line, event)
    command_receipts.complete!(command, event.id)
  end
end
```

이 코드는 실행 가능한 완성 소스가 아니다. `post_legs!`와 할당 갱신 순서는 실제 DB CHECK 제약을 위반하지 않도록 조정한다. 예를 들어 피킹 출발 구획은 보유와 할당을 한 UPDATE에서 함께 감소시키거나 할당을 먼저 감소시키고 도착 구획은 보유 증가 후 할당을 증가시킨다. 어떠한 경우에도 커밋은 하나이며 실패 시 전체 롤백한다.

### 6.3 잠금·동시성 원칙

- 전역 잠금 계층을 확정한다: 명령 접수 → K(센터, 화주, 상품) 제어행 정렬 → 관련 업무/예약/할당 행 → 재고구획/잔고 행 정렬. 동일 계층 내 ID 순서를 통일한다. 실제 모든 명령의 lock graph를 검증한 뒤 최종 확정한다. 여러 상세의 헤더 상태를 동시 갱신하는 경우 헤더도 일관된 계층에서 잠그거나 집계 조회 방식으로 시작한다.
- 동일 K의 예약, 할당, 입고, 이동, 출고, 보류 변경은 동일 제어행 규약을 사용한다. 구획/잔고/예약을 변경할 때만 잠그고 작업자 확인 대기 동안 트랜잭션을 유지하지 않는다.
- 신규 구획 생성은 업무키 UK와 동시 삽입 충돌 처리가 필요하다. Oracle MERGE만으로 중복 경쟁이 해결된다고 가정하지 않는다. 저장점 또는 트랜잭션 재시도는 프로젝트 서비스 규약에서 검증한다.
- 미할당 예약량이 존재할 때 할당 가능 위치에서 할당 불가 위치로 일반 이동하면 가용량이 부족해질 수 있다. 출발 구획의 여유뿐 아니라 이동 후 K 범위 가용량을 확인한다. 일반 이동이 주문 예약을 침범하면 거절하거나 별도 승인된 예약 해제/재할당 경로를 사용한다.
- `COMMAND_RECEIPT`의 요청 UK와 `WORK_EVENT`의 사건 UK는 다른 수준이다. 한 명령이 복수 이벤트를 만들면 명령 키와 안정적인 사건 순번으로 개별 SOURCE_KEY를 생성한다. 동일 요청 키·동일 해시는 기존 결과 반환, 다른 해시는 충돌 처리한다.

### 6.4 상태 및 취소

```mermaid
stateDiagram-v2
    [*] --> DRAFT
    DRAFT --> READY: 작업지시
    READY --> IN_PROGRESS: 일부실행
    READY --> DONE: 전량실행
    IN_PROGRESS --> DONE: 전량실행
    DRAFT --> CANCELLED: 미실행취소
    READY --> CANCELLED: 미실행취소
    IN_PROGRESS --> CLOSED_PARTIAL: 미실행잔량취소
```

작업 지시 취소는 작업을 더 하지 않는다는 의미이며 주문 취소나 예약 해제를 자동 의미하지 않는다. 주문 취소 명령은 예약·할당·검수 유효량·복귀 작업을 함께 처리한다. 피킹 완료분을 취소할 때는 출고대기장에 남은 재고를 다른 주문이 즉시 쓰지 못하도록 하고 복귀 완료 후 가용으로 전환한다. 이미 출고한 분은 업무 정정 또는 고객 반품으로 처리한다. 역분개로 완료 작업을 다시 열지 또는 새 보정 작업을 생성할지는 승인 정책으로 결정한다. 원사건 및 과거 작업 기록은 유지한다.

## 7. 물리 설계 / 대용량 검토

목표 일수불 100만 건이 원장 leg 수인지 업무 이벤트 수인지 먼저 확정한다. 이벤트 100만 건 중 모두 내부 이동이면 원장 200만 leg가 발생한다. 연 365일 기준 일 100만 leg는 3억 6500만 행이다. 작업지시량은 별도로 측정한다.

| 객체 | 인덱스 후보 | 목적 |
|---|---|---|
| WAREHOUSE_TASK | UK(TASK_NO), (WAREHOUSE_ID, STATUS, TASK_TYPE, CREATED_AT) | 작업 대기열 |
| WAREHOUSE_TASK_LINE | UK(TASK_ID, LINE_NO), (ALLOCATION_ID), (RECEIPT_LINE_ID) | 상세/업무 추적 |
| WORK_EVENT | UK(SOURCE_SYSTEM, SOURCE_KEY), (TASK_LINE_ID, EVENT_ID), (ORIGINAL_EVENT_ID) | 멱등성 및 실적 |
| STOCK_LEDGER | PK(EVENT_ID, LEG_NO), (SLICE_ID, EFFECTIVE_DATE, EVENT_ID) 후보 | 구획별 기간 수불 |
| STOCK_SLICE | 업무키 유일성, K 범위 조회 인덱스 | 신규 구획 중복 방지/할당 후보 검색 |
| STOCK_BALANCE | PK(SLICE_ID) | 단일 구획 잠금/잔고 |
| ALLOCATION | UK(RESERVATION_ID, SLICE_ID), (SLICE_ID) | 예약·구획별 점유 합계 |

원장의 EFFECTIVE_DATE가 현재 원장에 없고 이벤트에만 있는 경우 위 인덱스는 그대로 만들 수 없다. 기간 파티션이나 구획 기간 조회에 필요하다면 원장에 업무일자를 복제할지 검토하고 이벤트 날짜와 일치시킨다. 19c의 파티션 사용 가능 에디션/라이선스, 로컬 유일 인덱스의 파티션키 포함 조건, 글로벌 PK 인덱스 관리 비용을 확인한 뒤 설계한다. 기존 원장 PK(EVENT_ID, LEG_NO)는 이번에 변경하지 않는다.

월마감+원장 기반 과거재고 전략은 유지한다. 소급 정정은 유효일자·반영일자를 구분하고 영향을 받는 집계 및 후속 이동을 재검증한다. 마감 이후 정책, 정정 시 실제 출고 또는 적치된 수량의 처리 정책은 미확정이다.

성능 실험에서는 평균 TPS뿐 아니라 피크 처리량, K 단위 lock wait, hot SKU 경쟁, 배치 병행, 원장 증가량, 복구시간, p95/p99 지연과 실행계획을 측정한다. K 직렬화가 병목이면 분산 제어의 정확성부터 검증하고 변경한다. 무작정 제어행을 제거하지 않는다.

## 8. 화면 설계 — 테이블 수와 화면 수를 분리한다

| 사용자 업무 화면 | 사람이 수행하는 행동 | 시스템이 자동으로 처리하는 영역 |
|---|---|---|
| 반입관리 | 예정/도착/검수/인수 탭, 승인 | 실물 이력·원장·현재고·적치 지시(설정 시) |
| 반출관리 | 요청/예약 현황, 확정·취소 | 예약·할당·원장·현재고·주문 진행량 |
| 공통 작업관리 | 작업 목록, 스캔, 부분 완료 | 이벤트·재고 이동·할당 이전·완료량 |
| 재고조회 | 현재고·가용·수불 이력 조회 | 집계 조회 및 대사 |
| 예외/승인 | 부족, 파손, 정정, 반송 등 검토 | 보류·재할당·역분개 및 이력 |

초기 사용자 화면을 위 5개 업무 영역으로 구성할 수 있다. 실제 페이지 수나 작업자 권한은 현장 검토 후 확정한다. 작업 화면은 모바일 스캔과 키보드 작업에 적합하게 구현하고, 에이전트는 자연어 질의·명령 구성·미리보기·승인을 지원한다. 자동화가 어려운 물리 확인을 AI가 대신 했다고 기록하지 않는다.

## 9. 구현 승인 전 검증 목록

| ID | 테스트 | 기대 결과 |
|---|---|---|
| T01 | 적치 100을 60/40 분할 | 이벤트 2건, 원장 4행, 총보유 불변 |
| T02 | 요청 100에 60 완료 후 50 추가 | 잔량 초과 거절, 수량 변화 없음 |
| T03 | 예약 80, 할당 80, 피킹 50 | OUT 점유 50, 신규 가용 20 |
| T04 | 다른 주문이 출고장 50을 할당 | 정책상 거절 |
| T05 | 피킹 50 중 30 분할출고 | 총보유 70, 예약잔량 50, 신규 가용 20 |
| T06 | 동일 요청 재전송 및 payload 변경 | 동일 내용 기존 결과, 변경 내용 충돌 |
| T07 | 검수불량 10(인수 전) | 확정재고 미포함 |
| T08 | 원장 기록 후 강제 예외 | 모든 잔고·할당·실적·이벤트 롤백 |
| T09 | 서로 다른 주문이 동시 예약 80/80, 재고 100 | 합계 100 이하, 초과 예약 없음 |
| T10 | 재고구획 동시 신규 생성 | 동일 업무키에 구획 1행 및 잔고 1행 |
| T11 | 이미 피킹한 상품의 주문 취소 | 복귀 전 타 주문 사용 불가, 복귀 후 가용 회복 |
| T12 | 실제 45/지시 50 부족 | 성공량 45만 반영, 부족 5 별도 신고, 보류/재할당 검증 |
| T13 | 잘못된 센터·화주·상품·LOT 연결 | 거절 및 무변경 |
| T14 | 확정 이후 역분개 중 후속 사용 존재 | 원수량/후속 상태 검증, 단순 음수 재고 유발 금지 |
| T15 | 일반 이동으로 예약 가능 위치 재고를 비가용 위치로 이동 | 이미 약속한 미할당 예약 침해 시 거절 |
| T16 | 원장 기반 재생성과 현재고 비교 | 차이 0, 작업 실적 및 할당 집계 일치 |

본 문서 작성 과정에서 Python으로 5절의 상태 9개와 이벤트 7개의 산술 검산을 실행했다. 총보유+누적출고=100, 예약잔량 구성, 구획별 점유 한도, 신규 가용 공식, 내부 이동의 순변동 0 및 최종 구획잔고(0, 20, 0) 검증을 모두 통과했다. Oracle 19c 트랜잭션·동시성 및 Rails 코드 실행은 별도이며, 위 표는 구현 시 실행할 인수 테스트 목록이다.

## 10. 단계별 구현 계획 (제안)

1. 기존 승인 모델 및 반출 V1.3 명칭 정합성 확인. 재고 엔진의 이벤트/원장/멱등성 계약 확정.
2. 공통 작업 테이블 2개와 이벤트 작업상세 FK 도입. PUTAWAY와 PICK 정상·분할·재시도 구현.
3. 반출검수 및 SHIPMENT 연결, 부족 신고, 재할당, 주문 복귀의 인수 테스트 수행.
4. 작업자 UI와 에이전트 명령 미리보기/승인 연동.
5. 실측 기반 튜닝 및 직접출고, Wave, 포장, 센터 간 이동 확장.

공통화는 실제 업무 코드가 중복되는 지점부터 진행한다. 처음부터 범용 전표엔진·워크플로우 DSL·모든 유형의 동적 규칙 테이블을 만들지 않는다.

## 11. ADR 검토 후보 — 채택할 사항과 보류할 사항

| 제안 ID | 결정 후보 | 상태 |
|---|---|---|
| CWT-01 | 작업 지시 헤더/상세 2개 공통화 | 승인 요청 |
| CWT-02 | 성공 실적은 WORK_EVENT와 STOCK_LEDGER 재사용 | 승인 요청 |
| CWT-03 | 업무 전표, 검수, 인수 전 이력, 예약/할당 유지 | 기존 기준 유지 |
| CWT-04 | 상세당 단일 귀속 근거, Wave M:N 연결은 나중 | 승인 요청 |
| CWT-05 | 초기 표준 2단계 흐름, 직접출고/포장 추후 | 승인 요청 |
| CWT-06 | 취소 후 미복귀량 귀속/처리 정책 | 현업·모델 검토 필요 |
| CWT-07 | 입고장 적치 귀속/풀링, FIFO 발생원천 추적 정책 | 현업·모델 검토 필요 |
| CWT-08 | 소급 및 마감 이후 정정/재개 상태 정책 | 현업·회계 확인 필요 |

중요한 보완점: 적치 지시의 RECEIPT_LINE_ID는 업무 요청 근거이며 동일 구획에 여러 인수 건이 섞이면 이 FK만으로 물리적인 인수 건별 재고 귀속을 보증할 수 없다. 초기에는 입고 작업장 구획의 실제 이동 가능량 및 인수 근거별 발행·실행 한도를 함께 검증한다. 개별 인수 건별 실물 추적, FIFO 원천 보존이 필수라면 별도 추적 단위/레이어가 필요한지 추가 인터뷰 후 결정한다. 출고 예약의 제거된 STOCK_POOL/IDENTITY를 무조건 다시 도입하지 않는다.

## 12. 학습 과제

- 동일 상품 100개를 A01 60, A02 40으로 분할 적치한 뒤 80개를 피킹하는 TASK/LINE/EVENT/LEDGER 샘플을 직접 작성한다.
- 두 주문이 동일 구획을 각각 30, 20개 점유하는 경우 하나의 작업 헤더로 묶고 상세는 주문별로 분리해 본다.
- 위 모델에서 작업지시 취소, 주문취소, 재고역분개를 하나의 상태코드로 처리할 때 어떤 모순이 발생하는지 설명한다.

## 13. 참고 자료

Odoo 19.0 공식 문서 및 소스(2026-12-15 조회, 브랜치는 변경될 수 있어 재현이 필요한 개발 검토 시 commit SHA 고정 권장):

- [Inbound and outbound flows](https://www.odoo.com/documentation/19.0/applications/inventory_and_mrp/inventory/shipping_receiving/daily_operations.html)
- [Two-step receipt and delivery](https://www.odoo.com/documentation/19.0/applications/inventory_and_mrp/inventory/shipping_receiving/daily_operations/receipts_delivery_two_steps.html)
- [Three-step receipt](https://www.odoo.com/documentation/19.0/applications/inventory_and_mrp/inventory/shipping_receiving/daily_operations/receipts_three_steps.html)
- [Three-step delivery](https://www.odoo.com/documentation/19.0/applications/inventory_and_mrp/inventory/shipping_receiving/daily_operations/delivery_three_steps.html)
- [Routes and push/pull rules](https://www.odoo.com/documentation/19.0/applications/inventory_and_mrp/inventory/shipping_receiving/daily_operations/use_routes.html)
- [Reservation methods](https://www.odoo.com/documentation/19.0/applications/inventory_and_mrp/inventory/shipping_receiving/reservation_methods.html)
- [stock_picking.py](https://github.com/odoo/odoo/blob/19.0/addons/stock/models/stock_picking.py)
- [stock_move.py](https://github.com/odoo/odoo/blob/19.0/addons/stock/models/stock_move.py)
- [stock_move_line.py](https://github.com/odoo/odoo/blob/19.0/addons/stock/models/stock_move_line.py)
- [stock_quant.py](https://github.com/odoo/odoo/blob/19.0/addons/stock/models/stock_quant.py)

내부 기준: INBOUND-ERD-Approved-v1.2.md (ADR-002 승인 파생본), PRJ-001-Outbound-v1.3.pdf (수정 기준안), PRJ-001 반출 데이터 모델 독립 검토.md. 본 문서는 새로운 통합 설계 제안이며 기존 승인 범위를 변경하지 않는다.
