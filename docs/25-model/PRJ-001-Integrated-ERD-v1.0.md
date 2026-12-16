---
project: PRJ-001
id: PRJ-001-ERD-005
version: "1.0"
status: proposed
created: 2026-12-15
stack: [Oracle 19c, Rails 8, Hotwire]
tags: [PRJ-001, WMS, ERD, 엔터티표준화, 재고엔진]
---
# PRJ-001-ERD-005 · WMS 전체 통합 ERD 및 엔터티 표준화 V1.0

> [!abstract] 설계 결론
> 입고와 출고의 업무 사실은 독립적으로 유지하고, 물류작업 지시는 2개 엔터티로 공통화하며, 재고 반영은 10개 엔진 엔터티로 통일한다. 기존 반입 V1.2 승인 범위는 변경하지 않는다. 반출 V1.3 및 공통 작업 V1.0·재고 엔진 V2.0은 통합 제안의 기준이다. 이 문서의 신규·상충 결정은 ADR 승인 전 구현 확정이 아니다.

## 0. 문서 관리

- 파일 위치: `D:\Development\PRJ-001\docs\25-model\PRJ-001-Integrated-ERD-v1.0.md`
- 실제 ERD 그림: [[PRJ-001-ERD-005-Overview.svg]] (같은 폴더, 확대해서 확인). Mermaid 원본은 본문에 포함.
- 기준 문서: [[INBOUND-ERD-Approved-v1.2]] (ADR-002 승인 파생본 전문), [[PRJ-001-Outbound-v1.3.pdf|반출 V1.3]] (9쪽 전문 및 2·3쪽 ERD), [[PRJ-001-Common-Warehouse-Task-Design-v1.0]] 전문, [[PRJ-001-Inventory-Engine-v2.0]] 전문.
- 외부 제품의 스키마를 새로 분석하거나 복제한 문서가 아니다. 공통 물류작업 V1.0의 Odoo 참고 결론을 재사용한다.
- 로컬 원본 카드, AGENTS.md, ADR-002 원문, 실제 DDL 및 DB는 접근하지 못했다. 따라서 표준화 후보를 작성하되 기존 파일을 덮어쓰거나 승인된 원본 카드를 수정하지 않는다.
- 목표 규모: 현재고 500만 행, 일 수불원장 100만 leg. 실측 아님. 본 문서는 논리 통합 설계이며 DDL, 운영 승인, 전체 WMS 최종 범위가 아니다.

## 1. 학습 목표 — 무엇을 통합하는가

| 구분 | 잘못된 접근 | 이번 통합 기준 |
|---|---|---|
| 엔터티 | 이름이 비슷하면 하나로 합침 | Grain·생명주기·검증 규칙이 같은 경우만 공통화 |
| 관계 | 모든 상위 키를 모든 하위 테이블에 저장 | 의미 있는 직접 FK만 유지; 성능/무결성 목적 중복은 명시 |
| 수량 | 예약=할당=출고 | 약속·점유·보유·실물의 의미 분리 |
| 이력 | 수정할 때 원래 수량 덮어쓰기 | 최초 사실, 원장, 역분개, 변경 증감 이력 보존 |
| 화면 | 테이블별 CRUD | 업무 명령 단위 화면; 원장·현재고·변경 이력 자동처리 |

핵심 학습: 한 행이 무엇인지 설명하지 못하면 PK를 정할 수 없다. 관계의 필수 여부는 작성 중 상태와 확정 후 상태를 구분해야 한다. 단일 엔터티에 역할이 다른 수량을 모으는 것보다 원본과 집계가 어디인지 구분하는 것이 중요하다.

## 2. 도메인 경계와 엔터티 수

| 영역 | 개수 | 범위 |
|---|---:|---|
| 기준정보 참조 | 5 | PARTY, PRODUCT, WAREHOUSE, LOCATION, LOT (최소 참조, 물리 속성 미확정) |
| 반입 | 8 | 예정, 도착, 검수, 확정, 인수 전 실물 |
| 반출 | 6 | 지시, 검수, 출고확정, 검수사용 (예약·할당은 엔진에서 계산) |
| 공통 작업 | 2 | 작업 헤더·상세 (제안) |
| 재고 엔진 | 10 | 사건·원장·구획·잔고·예약·할당·제어·보류·명령·변경이력 |
| **합계** | **31** | 업무/엔진 26 + 기준정보 참조 5. 중복 엔터티 없이 센 개수 |

V1.3에 존재하는 부족 처리 3개(DISCREPANCY, ISSUE_ACTION, ADJ_DECISION), 독립 RETURN_TASK의 전환 검토, 반입 변경·마감 등은 §10 별도 범위다. 이 31개에 포함하지 않는다. 기존 31개 운영 테이블이 존재한다거나 실제 WMS 테이블 총수를 확정했다는 뜻이 아니다. 사용자가 조작하는 화면 수도 아니다.

## 3. 전체 통합 ERD (업무/엔진 26개)

![[PRJ-001-ERD-005-Overview.svg]]

전체 그림은 주요 관계를 나타낸 개요이며 일부 교차 FK와 기준정보 5개는 가독성을 위해 생략했다. 아래 영역별 ERD 및 §5 관계 사전이 상세 기준이다. Crow's foot: 1=필수 하나, 0..1=선택 하나, 0..N=선택 다수, 1..N=필수 다수. Mermaid 실선은 부모 PK가 자식 PK에 포함되는 식별관계, 점선은 비식별관계. 조건부 필수는 서비스 규칙을 함께 참조한다.

```mermaid
erDiagram
    INBOUND_ORDER["반입예정 (INBOUND_ORDER)"]
    INBOUND_LINE["반입예정상세 (INBOUND_LINE)"]
    ARRIVAL["상품도착 (ARRIVAL)"]
    ARRIVAL_LINE["상품도착상세 (ARRIVAL_LINE)"]
    INSPECTION["반입검수 (INSPECTION)"]
    RECEIPT["반입확정 (RECEIPT)"]
    RECEIPT_LINE["반입확정상세 (RECEIPT_LINE)"]
    CUSTODY_MOVEMENT["인수 전 실물 이동 (CUSTODY_MOVEMENT)"]
    OUTBOUND_ORDER["반출지시 (OUTBOUND_ORDER)"]
    OUTBOUND_LINE["반출지시상세 (OUTBOUND_LINE)"]
    OUTBOUND_CHECK["반출검수 (OUTBOUND_CHECK)"]
    SHIPMENT["반출확정 (SHIPMENT)"]
    SHIPMENT_LINE["반출확정상세 (SHIPMENT_LINE)"]
    SHIP_CHECK_USE["반출검수사용 (SHIP_CHECK_USE)"]
    WAREHOUSE_TASK["물류작업 (WAREHOUSE_TASK)"]
    WAREHOUSE_TASK_LINE["물류작업상세 (WAREHOUSE_TASK_LINE)"]
    STOCK_AVAIL_CTRL["가용재고제어 (STOCK_AVAIL_CTRL)"]
    STOCK_SLICE["재고구획 (STOCK_SLICE)"]
    STOCK_BALANCE["현재고 (STOCK_BALANCE)"]
    STOCK_HOLD["재고보류 (STOCK_HOLD)"]
    RESERVATION["재고예약 (RESERVATION)"]
    ALLOCATION["재고할당 (ALLOCATION)"]
    COMMAND_RECEIPT["업무명령접수 (COMMAND_RECEIPT)"]
    WORK_EVENT["업무발생이벤트 (WORK_EVENT)"]
    STOCK_LEDGER["재고수불원장 (STOCK_LEDGER)"]
    RESERVATION_TXN["예약·할당변경이력 (RESERVATION_TXN)"]
    INBOUND_ORDER ||..o{ INBOUND_LINE : "예정명세"
    ARRIVAL ||..o{ ARRIVAL_LINE : "도착명세"
    INBOUND_LINE o|..o{ ARRIVAL_LINE : "선택연결"
    ARRIVAL_LINE ||..o{ INSPECTION : "판정"
    ARRIVAL_LINE ||..o{ RECEIPT_LINE : "인수출처"
    INSPECTION o|..o{ RECEIPT_LINE : "검수근거"
    RECEIPT ||..o{ RECEIPT_LINE : "인수명세"
    WORK_EVENT o|..|o RECEIPT_LINE : "반영"
    ARRIVAL_LINE ||..o{ CUSTODY_MOVEMENT : "미인수실물"
    RECEIPT_LINE o|..o{ CUSTODY_MOVEMENT : "인수전환"
    OUTBOUND_ORDER ||..|{ OUTBOUND_LINE : "지시명세(제출)"
    OUTBOUND_LINE ||..|| RESERVATION : "예약행"
    ALLOCATION ||..o{ OUTBOUND_CHECK : "피킹후판정"
    WORK_EVENT ||..|o SHIPMENT : "출고반영"
    SHIPMENT ||--|{ SHIPMENT_LINE : "확정명세"
    ALLOCATION ||..o{ SHIPMENT_LINE : "점유소진"
    OUTBOUND_CHECK ||--o{ SHIP_CHECK_USE : "검수사용"
    SHIPMENT_LINE ||--o{ SHIP_CHECK_USE : "확정귀속"
    WAREHOUSE_TASK ||..o{ WAREHOUSE_TASK_LINE : "작업명세"
    STOCK_SLICE ||..o{ WAREHOUSE_TASK_LINE : "출발구획"
    RECEIPT_LINE o|..o{ WAREHOUSE_TASK_LINE : "적치근거"
    ALLOCATION o|..o{ WAREHOUSE_TASK_LINE : "피킹복귀근거"
    WAREHOUSE_TASK_LINE o|..o{ WORK_EVENT : "분할실행"
    STOCK_AVAIL_CTRL ||..o{ STOCK_SLICE : "재고범위"
    STOCK_SLICE ||--|| STOCK_BALANCE : "현재고"
    STOCK_BALANCE ||..o{ STOCK_HOLD : "보류"
    RESERVATION ||..o{ ALLOCATION : "구획점유"
    STOCK_SLICE ||..o{ ALLOCATION : "점유구획"
    COMMAND_RECEIPT ||..o{ WORK_EVENT : "실행사건(제안)"
    COMMAND_RECEIPT ||..o{ RESERVATION_TXN : "요청이력"
    RESERVATION ||..o{ RESERVATION_TXN : "예약증감"
    WORK_EVENT ||--o{ STOCK_LEDGER : "수불행"
    STOCK_SLICE ||..o{ STOCK_LEDGER : "변동구획"
```

### 3.1 반입 영역 — 예정과 실물, 인수의 분리

```mermaid
erDiagram
    INBOUND_ORDER["반입예정 (INBOUND_ORDER)"]
    INBOUND_LINE["반입예정상세 (INBOUND_LINE)"]
    ARRIVAL["상품도착 (ARRIVAL)"]
    ARRIVAL_LINE["상품도착상세 (ARRIVAL_LINE)"]
    INSPECTION["반입검수 (INSPECTION)"]
    RECEIPT["반입확정 (RECEIPT)"]
    RECEIPT_LINE["반입확정상세 (RECEIPT_LINE)"]
    CUSTODY_MOVEMENT["인수 전 실물 이동 (CUSTODY_MOVEMENT)"]
    STOCK_SLICE["재고구획 (STOCK_SLICE)"]
    WORK_EVENT["업무발생이벤트 (WORK_EVENT)"]
    INBOUND_ORDER ||..o{ INBOUND_LINE : "예정명세"
    ARRIVAL ||..o{ ARRIVAL_LINE : "도착명세"
    INBOUND_LINE o|..o{ ARRIVAL_LINE : "선택연결"
    ARRIVAL_LINE ||..o{ INSPECTION : "판정"
    ARRIVAL_LINE ||..o{ RECEIPT_LINE : "인수출처"
    INSPECTION o|..o{ RECEIPT_LINE : "검수근거"
    RECEIPT ||..o{ RECEIPT_LINE : "인수명세"
    STOCK_SLICE ||..o{ RECEIPT_LINE : "인수구획"
    WORK_EVENT o|..|o RECEIPT_LINE : "반영"
    ARRIVAL_LINE ||..o{ CUSTODY_MOVEMENT : "미인수실물"
    RECEIPT_LINE o|..o{ CUSTODY_MOVEMENT : "인수전환"
```

- INBOUND_LINE → ARRIVAL_LINE은 선택 관계. 예정 없는 도착과 오배송을 보존한다. 도착 헤더는 예정 헤더를 직접 참조하지 않는다.
- RECEIPT_LINE의 도착상세 FK는 필수, INSPECTION FK는 증빙 있는 면제 시만 NULL. (ARRIVAL_LINE_ID, INSPECTION_ID) 복합 FK를 유지한다.
- 반입확정은 RECEIPT_LINE당 1개 이벤트. 확정 전에는 이벤트 0개 가능, 확정 반영 시 필수·유일. CUSTODY_MOVEMENT 미인수 감소와 원장 증가를 한 커밋으로 처리한다.
- 100개 중 불량 10은 미인수에 남고 확정 원장에는 +90만 기록. 확정 후 불량은 다른 재고구획으로 전환한다.

### 3.2 반출 영역 — 지시와 확정, 검수 소진의 분리

```mermaid
erDiagram
    OUTBOUND_ORDER["반출지시 (OUTBOUND_ORDER)"]
    OUTBOUND_LINE["반출지시상세 (OUTBOUND_LINE)"]
    OUTBOUND_CHECK["반출검수 (OUTBOUND_CHECK)"]
    SHIPMENT["반출확정 (SHIPMENT)"]
    SHIPMENT_LINE["반출확정상세 (SHIPMENT_LINE)"]
    SHIP_CHECK_USE["반출검수사용 (SHIP_CHECK_USE)"]
    STOCK_SLICE["재고구획 (STOCK_SLICE)"]
    RESERVATION["재고예약 (RESERVATION)"]
    ALLOCATION["재고할당 (ALLOCATION)"]
    WORK_EVENT["업무발생이벤트 (WORK_EVENT)"]
    OUTBOUND_ORDER ||..|{ OUTBOUND_LINE : "지시명세(제출)"
    ALLOCATION ||..o{ OUTBOUND_CHECK : "피킹후판정"
    WORK_EVENT o|..o{ OUTBOUND_CHECK : "불합격전환"
    WORK_EVENT ||..|o SHIPMENT : "출고반영"
    SHIPMENT ||--|{ SHIPMENT_LINE : "확정명세"
    OUTBOUND_LINE ||..o{ SHIPMENT_LINE : "지시귀속"
    ALLOCATION ||..o{ SHIPMENT_LINE : "점유소진"
    STOCK_SLICE ||..o{ SHIPMENT_LINE : "실제출고구획"
    OUTBOUND_CHECK ||--o{ SHIP_CHECK_USE : "검수사용"
    SHIPMENT_LINE ||--o{ SHIP_CHECK_USE : "확정귀속"
    OUTBOUND_LINE ||..|| RESERVATION : "예약행"
```

- OUTBOUND_LINE당 RESERVATION 1행을 지시 생성과 함께 만든다. 작성 중 헤더의 상세 0행 허용 여부는 별도 결정, 제출 상태는 1행 이상.
- V1.3의 SHIPMENT PK와 EVENT_ID 필수 UK를 유지한다. 확정 전 임시 입력 화면은 DB에 SHIPMENT를 미리 생성하지 않는 초기 제안이다(초안 저장 요구가 있으면 별도 검토).
- SHIPMENT_LINE은 할당의 예약→지시상세, 구획→LOT를 추적한다. 중복 FK인 지시상세·구획은 대사와 무결성을 위한 의도적 참조다. ALLOCATION과의 일치 필수.
- 한 검수에서 여러 번 출고하거나 여러 검수를 한 확정으로 소진할 수 있으므로 SHIP_CHECK_USE로 수량을 관리한다. V1.3은 검수 필수 흐름; 검수 면제는 미승인.

### 3.3 공통 물류작업 영역 — 지시와 실행의 분리

```mermaid
erDiagram
    LOCATION["보관위치 (LOCATION)"]
    RECEIPT_LINE["반입확정상세 (RECEIPT_LINE)"]
    WAREHOUSE_TASK["물류작업 (WAREHOUSE_TASK)"]
    WAREHOUSE_TASK_LINE["물류작업상세 (WAREHOUSE_TASK_LINE)"]
    STOCK_SLICE["재고구획 (STOCK_SLICE)"]
    ALLOCATION["재고할당 (ALLOCATION)"]
    WORK_EVENT["업무발생이벤트 (WORK_EVENT)"]
    WAREHOUSE_TASK ||..o{ WAREHOUSE_TASK_LINE : "작업명세"
    STOCK_SLICE ||..o{ WAREHOUSE_TASK_LINE : "출발구획"
    RECEIPT_LINE o|..o{ WAREHOUSE_TASK_LINE : "적치근거"
    ALLOCATION o|..o{ WAREHOUSE_TASK_LINE : "피킹복귀근거"
    WAREHOUSE_TASK_LINE o|..o{ WORK_EVENT : "분할실행"
    LOCATION ||..o{ WAREHOUSE_TASK_LINE : "도착위치"
```

- PUTAWAY / PICK / INTERNAL_MOVE / RETURN_TO_STOCK의 공통 지시. 한 상세에 한 출발구획·한 도착위치·한 근거. 여러 주문은 상세를 나눠 하나의 헤더에 담는다.
- 실제 성공 실행은 WORK_EVENT+STOCK_LEDGER에서 조회한다. 별도 작업실적 테이블은 만들지 않는다. 실패·부족 시도는 예외 업무로 분리한다.
- 작업실적은 원장 양쪽의 합(0)이 아니라 출발 또는 도착 한쪽 유효수량과 역분개를 집계한다. 지시 취소와 주문취소 및 실제 이동의 취소는 다르다.

### 3.4 공통 재고 엔진 영역 — 10개 엔터티

```mermaid
erDiagram
    OUTBOUND_LINE["반출지시상세 (OUTBOUND_LINE)"]
    WAREHOUSE_TASK_LINE["물류작업상세 (WAREHOUSE_TASK_LINE)"]
    STOCK_AVAIL_CTRL["가용재고제어 (STOCK_AVAIL_CTRL)"]
    STOCK_SLICE["재고구획 (STOCK_SLICE)"]
    STOCK_BALANCE["현재고 (STOCK_BALANCE)"]
    STOCK_HOLD["재고보류 (STOCK_HOLD)"]
    RESERVATION["재고예약 (RESERVATION)"]
    ALLOCATION["재고할당 (ALLOCATION)"]
    COMMAND_RECEIPT["업무명령접수 (COMMAND_RECEIPT)"]
    WORK_EVENT["업무발생이벤트 (WORK_EVENT)"]
    STOCK_LEDGER["재고수불원장 (STOCK_LEDGER)"]
    RESERVATION_TXN["예약·할당변경이력 (RESERVATION_TXN)"]
    OUTBOUND_LINE ||..|| RESERVATION : "예약행"
    WAREHOUSE_TASK_LINE o|..o{ WORK_EVENT : "분할실행"
    STOCK_AVAIL_CTRL ||..o{ STOCK_SLICE : "재고범위"
    STOCK_SLICE ||--|| STOCK_BALANCE : "현재고"
    STOCK_BALANCE ||..o{ STOCK_HOLD : "보류"
    WORK_EVENT o|..o{ STOCK_HOLD : "해제근거"
    STOCK_AVAIL_CTRL ||..o{ RESERVATION : "예약범위"
    RESERVATION ||..o{ ALLOCATION : "구획점유"
    STOCK_SLICE ||..o{ ALLOCATION : "점유구획"
    COMMAND_RECEIPT ||..o{ WORK_EVENT : "실행사건(제안)"
    COMMAND_RECEIPT ||..o{ RESERVATION_TXN : "요청이력"
    RESERVATION ||..o{ RESERVATION_TXN : "예약증감"
    ALLOCATION o|..o{ RESERVATION_TXN : "할당증감"
    WORK_EVENT o|..o{ RESERVATION_TXN : "수불연계"
    WORK_EVENT o|..o{ WORK_EVENT : "원사건"
    WORK_EVENT ||--o{ STOCK_LEDGER : "수불행"
    STOCK_SLICE ||..o{ STOCK_LEDGER : "변동구획"
    ALLOCATION o|..o{ STOCK_LEDGER : "주문귀속"
```

- STOCK_BALANCE는 STOCK_SLICE와 식별관계 1:1. 구획 생성과 동시에 잔고 생성. FK만으로 최소 1행은 보장하지 못하므로 생성 트랜잭션과 대사가 필요하다.
- STOCK_AVAIL_CTRL은 K 단위 제어행; K=(WAREHOUSE_ID, OWNER_ID, PRODUCT_ID). 구획·예약이 같은 K를 참조한다. 구획→제어행 FK 및 WORK_EVENT→COMMAND_RECEIPT FK는 V2.0 통합 후보.
- STOCK_HOLD는 반출 V1.3 2쪽의 현재고 참조를 채택 후보로 표시했다. SLICE_ID가 잔고의 PK이므로 구획에도 간접 연결된다. V2.0의 구획 직접 참조와 차이는 §11에서 명시.
- WORK_EVENT 0..N STOCK_LEDGER는 비수불 사건을 허용하는 상위 모델. 재고변동 유형은 1행 이상 필수, 내부 이동은 정확히 한 출발·한 도착 leg를 기본으로 한다. 예약/할당만 변경하면 명령과 예약이력만으로 충분하다.

### 3.5 기준정보 참조 관계

기준정보의 전체 속성과 코드체계는 별도 기준정보 설계로 남긴다. PARTY는 역할별 참조(OWNER_ID/SOURCE_PARTY_ID/SHIP_TO_PARTY_ID)이고 하나의 업체가 복수 역할을 할 수 있다. OWNER_ID는 법적 소유자/화주로 정의하며 공급처와 혼동하지 않는다. PRODUCT_ID는 계획 상품 또는 실제 상품(ARRIVAL_LINE.ACTUAL_PRODUCT_ID)이다. LOCATION은 센터에 속하며 신규 할당 가능 여부를 제어한다. LOT는 상품에 속하며 유통기한 등 추적의 근거다. LOCATION과 LOT는 각각 센터·상품 일치 복합 FK 후보를 적용한다.

## 4. 통합 엔터티 사전 — Grain·식별자 표준화

`?` 선택 FK 또는 조건부 필수, `*` 정책/신규 FK 검토. K는 3개 컬럼의 조합이며 실제 단일 컬럼이 아니다. 기준정보 5개 속성/업무키는 통합 모델용 최소 후보로 기존 물리명 확인 필요. 아래 PK와 UK는 논리 사전이며 SQL 타입·길이·인덱스 확정은 DB-001에서 한다.

### 기준정보 (참조)

| 엔터티 (한글명) | 한 행이 뜻하는 것 | PK | 주요 FK | UK / 제약 |
|---|---|---|---|---|
| `PARTY` (거래주체) | 화주·공급처·고객 등 거래주체 한 건 | `PARTY_ID` | — | 업무코드 범위 미확정 |
| `PRODUCT` (상품) | 상품 정의 한 건 | `PRODUCT_ID` | — | 상품코드 범위 미확정 |
| `WAREHOUSE` (물류센터) | 센터 한 곳 | `WAREHOUSE_ID` | — | 센터코드 범위 미확정 |
| `LOCATION` (보관위치) | 센터 내 위치 한 곳 | `LOCATION_ID` | WAREHOUSE_ID | (WAREHOUSE_ID, LOCATION_CODE) 후보; ALLOCATABLE |
| `LOT` (LOT) | 특정 상품의 LOT 한 건 | `LOT_ID` | PRODUCT_ID | (PRODUCT_ID, LOT_NO) 후보; 제조/유통기한 |

### 반입 · 인수 전 실물

| 엔터티 (한글명) | 한 행이 뜻하는 것 | PK | 주요 FK | UK / 제약 |
|---|---|---|---|---|
| `INBOUND_ORDER` (반입예정) | 센터·화주별 예정 전표 한 장 | `INBOUND_ID` | WAREHOUSE_ID, OWNER_ID, SOURCE_PARTY_ID? | DOC_NO 유일 범위 미확정 |
| `INBOUND_LINE` (반입예정상세) | 예정 상품 명세 한 줄 | `INBOUND_LINE_ID` | INBOUND_ID, PRODUCT_ID | UK(INBOUND_ID, LINE_NO) |
| `ARRIVAL` (상품도착) | 센터에 실물이 도착한 사건 한 건 | `ARRIVAL_ID` | WAREHOUSE_ID, DOCK_LOCATION_ID | 예정 헤더 직접 FK 없음 |
| `ARRIVAL_LINE` (상품도착상세) | 실상품·화주·LOT·단위·처리조건이 같은 실물 한 묶음 | `ARRIVAL_LINE_ID` | ARRIVAL_ID, INBOUND_LINE_ID?, OWNER_ID, ACTUAL_PRODUCT_ID*, LOT_ID? | UK(ARRIVAL_ID, LINE_NO); *미식별 허용 여부 미정 |
| `INSPECTION` (반입검수) | 도착 물량 한 부분의 판정 한 차수 | `INSPECTION_ID` | ARRIVAL_LINE_ID | UK(ARRIVAL_LINE_ID, PORTION_NO, REVISION_NO) |
| `RECEIPT` (반입확정) | 같은 화주·센터의 인수 승인 묶음 | `RECEIPT_ID` | OWNER_ID, WAREHOUSE_ID | INBOUND_ID 없음 |
| `RECEIPT_LINE` (반입확정상세) | 도착상세에서 구획 하나로 한 번 인수한 분량 | `RECEIPT_LINE_ID` | RECEIPT_ID, ARRIVAL_LINE_ID, INSPECTION_ID?, SLICE_ID, EVENT_ID? | UK(RECEIPT_ID, LINE_NO), UK(EVENT_ID); 반영 완료 시 EVENT 필수 |
| `CUSTODY_MOVEMENT` (인수 전 실물 이동) | 도착상세의 미인수 실물 이동·회수·인수전환 사건 | `CUSTODY_MOVE_ID` | ARRIVAL_LINE_ID, FROM_LOCATION_ID?, TO_LOCATION_ID?, RECEIPT_LINE_ID? | 인수전환 시 확정상세 필수 |

### 반출 · 출고확정

| 엔터티 (한글명) | 한 행이 뜻하는 것 | PK | 주요 FK | UK / 제약 |
|---|---|---|---|---|
| `OUTBOUND_ORDER` (반출지시) | ERP 요청에서 분리된 센터·화주별 출고지시 | `OUTBOUND_ID` | WAREHOUSE_ID, OWNER_ID, SHIP_TO_PARTY_ID | UK(SOURCE_SYSTEM, EXT_ORDER_NO, SPLIT_NO) |
| `OUTBOUND_LINE` (반출지시상세) | 출고지시 상품 명세 한 줄 | `OUTBOUND_LINE_ID` | OUTBOUND_ID, K, REQUIRED_LOT_ID? | UK(OUTBOUND_ID, LINE_NO); UK(OUTBOUND_LINE_ID,K,REQUEST_QTY) |
| `OUTBOUND_CHECK` (반출검수) | 피킹 후 할당에 대한 판정 한 건 | `CHECK_ID` | ALLOCATION_ID, FAIL_EVENT_ID? | 합격 미소진량·재검 무효 이력 검증 |
| `SHIPMENT` (반출확정) | 실제로 출고 확정된 한 묶음 | `SHIPMENT_ID` | EVENT_ID | UK(EVENT_ID); 확정된 행만 저장하는 안 |
| `SHIPMENT_LINE` (반출확정상세) | 확정 내 주문·할당·구획별 출고 명세 | `SHIPMENT_ID + SEQ_NO` | SHIPMENT_ID, OUTBOUND_LINE_ID, ALLOCATION_ID, SLICE_ID | 할당 및 검수 사용량 한도 |
| `SHIP_CHECK_USE` (반출검수사용) | 확정상세가 특정 검수에서 소진한 수량 | `SHIPMENT_ID + SEQ_NO + CHECK_ID` | (SHIPMENT_ID, SEQ_NO), CHECK_ID | 확정·검수의 할당 일치 |

### 공통 물류작업

| 엔터티 (한글명) | 한 행이 뜻하는 것 | PK | 주요 FK | UK / 제약 |
|---|---|---|---|---|
| `WAREHOUSE_TASK` (물류작업) | 센터·화주·유형별 작업 묶음 | `TASK_ID` | WAREHOUSE_ID, OWNER_ID | UK(TASK_NO) 후보 |
| `WAREHOUSE_TASK_LINE` (물류작업상세) | 출발구획·도착위치·귀속 근거별 지시 한 줄 | `TASK_LINE_ID` | TASK_ID, PRODUCT_ID, FROM_SLICE_ID, TO_LOCATION_ID, RECEIPT_LINE_ID?, ALLOCATION_ID? | UK(TASK_ID, LINE_NO); 유형별 FK 필수 |

### 공통 재고 엔진

| 엔터티 (한글명) | 한 행이 뜻하는 것 | PK | 주요 FK | UK / 제약 |
|---|---|---|---|---|
| `STOCK_AVAIL_CTRL` (가용재고제어) | 센터·화주·상품 범위(K) 한 건 | `K` | WAREHOUSE_ID, OWNER_ID, PRODUCT_ID | 제어행 선생성 |
| `STOCK_SLICE` (재고구획) | K·위치·LOT·상태가 같은 재고구분 한 건 | `SLICE_ID` | K, LOCATION_ID, LOT_ID? | UK(K, LOCATION_ID, LOT_ID, STOCK_STATUS) |
| `STOCK_BALANCE` (현재고) | 한 구획의 현재 보유·점유량 | `SLICE_ID` | SLICE_ID | 구획 생성 시 1행 |
| `STOCK_HOLD` (재고보류) | 구획의 사유별 보류 건 | `HOLD_ID` | SLICE_ID, RELEASED_BY_EVENT_ID? | 점유/보류 중복 금지 |
| `RESERVATION` (재고예약) | 반출지시상세 한 줄의 약속·진행 잔량 | `RESERVATION_ID` | OUTBOUND_LINE_ID, K | UK(OUTBOUND_LINE_ID); 지시와 K·요청량 일치 |
| `ALLOCATION` (재고할당) | 예약 하나가 구획 하나를 점유한 잔량 | `ALLOCATION_ID` | RESERVATION_ID, SLICE_ID, K | UK(RESERVATION_ID, SLICE_ID) |
| `COMMAND_RECEIPT` (업무명령접수) | 처리 요청 한 건과 결과 | `COMMAND_ID` | — | UK(SOURCE_SYSTEM, REQUEST_KEY) |
| `WORK_EVENT` (업무발생이벤트) | 확정된 업무 사건 한 건 | `EVENT_ID` | COMMAND_ID*, TASK_LINE_ID?, ORIGINAL_EVENT_ID? | UK(SOURCE_SYSTEM, SOURCE_KEY); *명령 FK 제안 |
| `STOCK_LEDGER` (재고수불원장) | 사건의 구획별 수량 증감 한 행 | `EVENT_ID + LEG_NO` | EVENT_ID, SLICE_ID, ALLOCATION_ID? | 수량 0 불가; 피킹/출고 시 할당 필수 |
| `RESERVATION_TXN` (예약·할당변경이력) | 명령 내 예약·할당 증감 한 행 | `TXN_ID` | COMMAND_ID, RESERVATION_ID, ALLOCATION_ID?, EVENT_ID?, 불일치 참조? | UK(COMMAND_ID, SEQ_NO) |

## 5. 관계 사전 — 부모, 자식, 카디널리티

표의 부모 쪽 수는 자식 한 행이 참조할 부모 수, 자식 쪽 수는 부모 한 행이 가질 자식 수다. 동일 테이블에 복수 역할 FK가 있으면 개별 FK마다 관계를 해석한다. 생성/제출 시점 제약은 DB의 FK만으로 보장할 수 없다. 작성 중 0개 허용과 제출 시 1개 이상을 별도로 검증한다.

| 부모 | 자식 | 부모 수 | 자식 수 | 의미 |
|---|---|---|---|---|
| `WAREHOUSE` | `LOCATION` | 1 | 0..N | 센터 |
| `PRODUCT` | `LOT` | 1 | 0..N | 상품 |
| `WAREHOUSE` | `INBOUND_ORDER` | 1 | 0..N | 센터 |
| `PARTY` | `INBOUND_ORDER` | 1 | 0..N | 화주 |
| `PARTY` | `INBOUND_ORDER` | 0..1 | 0..N | 공급처(조건) |
| `INBOUND_ORDER` | `INBOUND_LINE` | 1 | 0..N | 예정명세 |
| `PRODUCT` | `INBOUND_LINE` | 1 | 0..N | 예정상품 |
| `WAREHOUSE` | `ARRIVAL` | 1 | 0..N | 도착센터 |
| `LOCATION` | `ARRIVAL` | 1 | 0..N | 하역장 |
| `ARRIVAL` | `ARRIVAL_LINE` | 1 | 0..N | 도착명세 |
| `INBOUND_LINE` | `ARRIVAL_LINE` | 0..1 | 0..N | 선택연결 |
| `PARTY` | `ARRIVAL_LINE` | 1 | 0..N | 화주 |
| `PRODUCT` | `ARRIVAL_LINE` | 0..1 | 0..N | 실상품(미식별 정책) |
| `LOT` | `ARRIVAL_LINE` | 0..1 | 0..N | LOT |
| `ARRIVAL_LINE` | `INSPECTION` | 1 | 0..N | 판정 |
| `ARRIVAL_LINE` | `RECEIPT_LINE` | 1 | 0..N | 인수출처 |
| `INSPECTION` | `RECEIPT_LINE` | 0..1 | 0..N | 검수근거 |
| `PARTY` | `RECEIPT` | 1 | 0..N | 화주 |
| `WAREHOUSE` | `RECEIPT` | 1 | 0..N | 센터 |
| `RECEIPT` | `RECEIPT_LINE` | 1 | 0..N | 인수명세 |
| `STOCK_SLICE` | `RECEIPT_LINE` | 1 | 0..N | 인수구획 |
| `WORK_EVENT` | `RECEIPT_LINE` | 0..1 | 0..1 | 반영 |
| `ARRIVAL_LINE` | `CUSTODY_MOVEMENT` | 1 | 0..N | 미인수실물 |
| `RECEIPT_LINE` | `CUSTODY_MOVEMENT` | 0..1 | 0..N | 인수전환 |
| `LOCATION` | `CUSTODY_MOVEMENT` | 0..1 | 0..N | 출발/도착(각 FK) |
| `WAREHOUSE` | `OUTBOUND_ORDER` | 1 | 0..N | 센터 |
| `PARTY` | `OUTBOUND_ORDER` | 1 | 0..N | 화주/납품처(각 FK) |
| `OUTBOUND_ORDER` | `OUTBOUND_LINE` | 1 | 1..N | 지시명세(제출) |
| `PRODUCT` | `OUTBOUND_LINE` | 1 | 0..N | 요청상품 |
| `LOT` | `OUTBOUND_LINE` | 0..1 | 0..N | 지정LOT |
| `OUTBOUND_LINE` | `RESERVATION` | 1 | 1 | 예약행 |
| `ALLOCATION` | `OUTBOUND_CHECK` | 1 | 0..N | 피킹후판정 |
| `WORK_EVENT` | `OUTBOUND_CHECK` | 0..1 | 0..N | 불합격전환 |
| `WORK_EVENT` | `SHIPMENT` | 1 | 0..1 | 출고반영 |
| `SHIPMENT` | `SHIPMENT_LINE` | 1 | 1..N | 확정명세 |
| `OUTBOUND_LINE` | `SHIPMENT_LINE` | 1 | 0..N | 지시귀속 |
| `ALLOCATION` | `SHIPMENT_LINE` | 1 | 0..N | 점유소진 |
| `STOCK_SLICE` | `SHIPMENT_LINE` | 1 | 0..N | 실제출고구획 |
| `OUTBOUND_CHECK` | `SHIP_CHECK_USE` | 1 | 0..N | 검수사용 |
| `SHIPMENT_LINE` | `SHIP_CHECK_USE` | 1 | 0..N | 확정귀속 |
| `WAREHOUSE` | `WAREHOUSE_TASK` | 1 | 0..N | 센터 |
| `PARTY` | `WAREHOUSE_TASK` | 1 | 0..N | 화주 |
| `WAREHOUSE_TASK` | `WAREHOUSE_TASK_LINE` | 1 | 0..N | 작업명세 |
| `PRODUCT` | `WAREHOUSE_TASK_LINE` | 1 | 0..N | 작업상품 |
| `STOCK_SLICE` | `WAREHOUSE_TASK_LINE` | 1 | 0..N | 출발구획 |
| `LOCATION` | `WAREHOUSE_TASK_LINE` | 1 | 0..N | 도착위치 |
| `RECEIPT_LINE` | `WAREHOUSE_TASK_LINE` | 0..1 | 0..N | 적치근거 |
| `ALLOCATION` | `WAREHOUSE_TASK_LINE` | 0..1 | 0..N | 피킹복귀근거 |
| `WAREHOUSE_TASK_LINE` | `WORK_EVENT` | 0..1 | 0..N | 분할실행 |
| `WAREHOUSE` | `STOCK_AVAIL_CTRL` | 1 | 0..N | 센터 |
| `PARTY` | `STOCK_AVAIL_CTRL` | 1 | 0..N | 화주 |
| `PRODUCT` | `STOCK_AVAIL_CTRL` | 1 | 0..N | 상품 |
| `STOCK_AVAIL_CTRL` | `STOCK_SLICE` | 1 | 0..N | 재고범위 |
| `LOCATION` | `STOCK_SLICE` | 1 | 0..N | 위치 |
| `LOT` | `STOCK_SLICE` | 0..1 | 0..N | LOT |
| `STOCK_SLICE` | `STOCK_BALANCE` | 1 | 1 | 현재고 |
| `STOCK_BALANCE` | `STOCK_HOLD` | 1 | 0..N | 보류 |
| `WORK_EVENT` | `STOCK_HOLD` | 0..1 | 0..N | 해제근거 |
| `STOCK_AVAIL_CTRL` | `RESERVATION` | 1 | 0..N | 예약범위 |
| `RESERVATION` | `ALLOCATION` | 1 | 0..N | 구획점유 |
| `STOCK_SLICE` | `ALLOCATION` | 1 | 0..N | 점유구획 |
| `COMMAND_RECEIPT` | `WORK_EVENT` | 1 | 0..N | 실행사건(제안) |
| `COMMAND_RECEIPT` | `RESERVATION_TXN` | 1 | 0..N | 요청이력 |
| `RESERVATION` | `RESERVATION_TXN` | 1 | 0..N | 예약증감 |
| `ALLOCATION` | `RESERVATION_TXN` | 0..1 | 0..N | 할당증감 |
| `WORK_EVENT` | `RESERVATION_TXN` | 0..1 | 0..N | 수불연계 |
| `WORK_EVENT` | `WORK_EVENT` | 0..1 | 0..N | 원사건 |
| `WORK_EVENT` | `STOCK_LEDGER` | 1 | 0..N | 수불행 |
| `STOCK_SLICE` | `STOCK_LEDGER` | 1 | 0..N | 변동구획 |
| `ALLOCATION` | `STOCK_LEDGER` | 0..1 | 0..N | 주문귀속 |

## 6. 표준 명칭과 중복 제거

| 과거 학습/대안 명칭 | 통합 표준 | 처리 |
|---|---|---|
| INBOUND_PLAN / INBOUND_PLAN_LINE | INBOUND_ORDER / INBOUND_LINE | 같은 예정 개념, 신규 중복 테이블 미도입 |
| INBOUND_ARRIVAL / INBOUND_ARRIVAL_LINE | ARRIVAL / ARRIVAL_LINE | V1.2 이름 유지 |
| INBOUND_INSPECTION | INSPECTION | 반입검수; 반출 OUTBOUND_CHECK와 별개 |
| INBOUND_CONFIRM / INBOUND_CONFIRM_LINE | RECEIPT / RECEIPT_LINE | V1.2 이름 유지 |
| OUTBOUND_REQUEST 등 | OUTBOUND_ORDER / OUTBOUND_LINE | V1.3 이름 유지 |
| OUTBOUND_CONFIRM / OUTBOUND_CONFIRM_LINE | SHIPMENT / SHIPMENT_LINE | V1.3 이름 유지 |
| STOCK_TXN | WORK_EVENT | 재고 사건 수준에서 대체; 실제 테이블 삭제 지시 아님 |
| STOCK_MOVEMENT | STOCK_LEDGER | 확정재고 원장; CUSTODY_MOVEMENT와 다름 |
| STOCK_RESERVATION / STOCK_ALLOCATION | RESERVATION / ALLOCATION | 기존 V1.3 사용 |
| STOCK_BALANCE.RESERVED_QTY | STOCK_BALANCE.ALLOCATED_QTY | 특정 구획 점유량. 미할당 예약은 제어행 |
| STOCK_LEDGER.SIGNED_QTY (V1.3 그림) | STOCK_LEDGER.QTY_DELTA (V2.0) | 논리 통합 후보; 물리명 확인 후 ADR |
| PICK_MOVE / 작업실적 테이블 | WORK_EVENT + STOCK_LEDGER | 성공 수불 실적 재사용 |
| PUTAWAY / PICK_TASK / RETURN_TASK / 내부이동 지시 | WAREHOUSE_TASK / WAREHOUSE_TASK_LINE | 공통화 후보, RETURN_TASK 전환 조건 별도 |
| STOCK_POOL / STOCK_IDENTITY / RESERVE_COVERAGE | 도입 안 함 | 반출 V1.3 기준; 원천 FIFO 등 별도 요구 확정 전 |
| TASK_DEMAND_LINK | 도입 보류 | 상세당 단일 할당; Wave 통합실행 시 재검토 |

이 표는 데이터 이관 매핑이나 DROP TABLE 명령이 아니다. 기존 엔터티가 실제 DB에 존재하는지 확인 전 물리명 변경 금지.

## 7. 공통 컬럼 및 무결성 표준

| 항목 | 표준 후보 | 설명 |
|---|---|---|
| 식별자 | NUMBER(19) | Oracle 시퀀스/발번 정책은 물리 설계 단계. Rails 어댑터 복합키 검증 |
| 명세 순번 | LINE_NO / SEQ_NO / LEG_NO | 기존 명칭 유지, 양수 정수, 업무별 복합 유일키 |
| 수량 | NUMBER(18,3) | 엔진 기준단위, 부호 증감 허용. 수량 정밀도/반올림 검증 |
| 단위 | UOM_CODE, 입력수량, 기준수량 | V1.2의 PLAN_QTY/PLAN_BASE_QTY, ARRIVED_QTY/ARRIVED_BASE_QTY 보존. 거래시점 환산값 불변 |
| 업무일자 | EFFECTIVE_DATE (DATE) | 일 단위 귀속. DATE 시간부 정규화 후보. 마감 정책 연계 |
| 실행 시각 | OCCURRED_AT / POSTED_AT / CREATED_AT | 실물 발생과 DB 반영·등록 구분; 시간대 규칙은 별도 결정 |
| 상태 | 업무별 STATUS, STOCK_STATUS, ALLOC_STAGE | 서로 다른 상태를 공통 코드 하나로 통합하지 않음 |
| 외부 키 | SOURCE_SYSTEM + REQUEST_KEY / SOURCE_KEY | 요청과 사건은 별도 유일키; 각 분할 실행마다 새 요청키 |

### 7.1 수량 필드의 의미와 원본

| 엔터티 | 주요 수량 | 저장 성격 / 검증 |
|---|---|---|
| INBOUND_LINE | PLAN_QTY, PLAN_BASE_QTY | 최초 예정량, 취소 시 덮어쓰지 않음 |
| ARRIVAL_LINE | ARRIVED_QTY, ARRIVED_BASE_QTY | 실제 도착, 오배송은 예정 소진 아님 |
| INSPECTION | PASS_QTY, FAIL_QTY | 물량·판정차수별 사실, 유효 판정만 합산 |
| RECEIPT_LINE | CONFIRMED_QTY | 인수 확정, 정정 이력 별도 |
| CUSTODY_MOVEMENT | QTY | 미인수 실물 이동량 양수, 방향/유형으로 해석 |
| OUTBOUND_LINE | REQUEST_QTY | 원지시량, 증량 시 추가 상세 후보 |
| WAREHOUSE_TASK_LINE | REQUEST_QTY, COMPLETED_QTY, CANCELLED_QTY | 최초 지시·유효실행 캐시·미실행 취소. 완료+취소≤요청 |
| OUTBOUND_CHECK | PASS_QTY, FAIL_QTY | 유효 판정 합계·이미 소진량 확인 |
| SHIPMENT_LINE | SHIP_QTY | 확정 출고량; 할당·검수 사용량 한도 |
| SHIP_CHECK_USE | 사용수량(물리명 후보 USED_QTY) | 검수별 출고 소진, 역분개 반영한 유효 합계 |
| STOCK_LEDGER | QTY_DELTA | 부호 있는 불변 수불 원본, 0 불가 |
| STOCK_BALANCE | ON_HAND_QTY, ALLOCATED_QTY | 현재고 캐시; 원장·할당과 대사 |
| RESERVATION | REQUEST_QTY, OPEN_QTY, ALLOCATED_QTY, ISSUED_QTY, CANCELLED_QTY | 주문별 잔량/누계; 변경이력 재구성 가능 |
| ALLOCATION | ALLOC_QTY | 구획별 주문 점유 잔량, 0행 삭제 금지 |
| STOCK_AVAIL_CTRL | UNALLOC_RESERVED_QTY | 미할당 예약 캐시 및 잠금행 |
| STOCK_HOLD | HOLD_QTY | 활성 보류 및 사유, 해제 근거 유지 |
| RESERVATION_TXN | D_OPEN_QTY, D_ALLOCATED_QTY, D_ISSUED_QTY, D_CANCELLED_QTY | 예약·할당·출고·취소 증감 원본 |

### 7.2 PK, FK, UK 및 제약 구분

- 대부분 대리키 + 비식별관계. 예: ARRIVAL_LINE PK는 ARRIVAL_LINE_ID, ARRIVAL_ID는 FK, (ARRIVAL_ID, LINE_NO)는 UK. 같은 상품이라도 여러 줄로 등록 가능하다.
- 식별관계: STOCK_BALANCE의 PK=SLICE_ID=FK. STOCK_LEDGER PK(EVENT_ID, LEG_NO), SHIPMENT_LINE PK(SHIPMENT_ID, SEQ_NO), SHIP_CHECK_USE PK(SHIPMENT_ID, SEQ_NO, CHECK_ID), 부모 PK를 상속한다.
- 범위 K 일치: ALLOCATION의 (RESERVATION_ID,K)와 (SLICE_ID,K)를 양쪽 복합 UK에 연결. RESERVATION의 (OUTBOUND_LINE_ID,K,REQUEST_QTY)도 원지시의 복합 UK와 FK 연결. 잔고/예약의 동일 K 교차 참조를 방어한다.
- 구획 업무 UK: (K, LOCATION_ID, LOT_ID, STOCK_STATUS). LOT 없는 상품의 동일 구획도 중복 금지. 나머지 키는 NOT NULL, 19c 실제 NULL/동시 삽입 테스트 필요.
- 원장에 ALLOCATION_ID가 있다면 구획 ID 일치; 피킹 출발과 도착 각각 해당 할당을 기록한다. SHIPMENT_LINE과 SHIP_CHECK_USE의 주문·할당·구획/검수 귀속도 일치해야 한다.
- 단일행 CHECK: 잔고 0≤점유≤보유; 예약 0≤할당≤OPEN, OPEN+ISSUED+CANCELLED≤REQUEST; 작업완료+취소≤요청; 수량의 부호/필수 여부. CHECK의 NULL 통과를 막기 위해 필수 수량 NOT NULL.
- 다중행 합계(도착·검수·인수, 작업잔량, 출고 검수 소진, 보류와 점유, 가용재고)는 FK/CHECK만으로 불충분. 같은 범위 잠금과 트랜잭션으로 강제한다. 복합 FK에서 일부 NULL을 허용할 경우 우회 가능성 검토.

### 7.3 정규화 및 의도적 비정규화

INBOUND_LINE의 반복 도착 컬럼을 ARRIVAL_LINE의 행으로 분리한다(반복 제거). 헤더와 상세는 서로 다른 Grain/함수 종속으로 분리한다. 상품명·센터명은 기준정보 참조로 관리한다. 단, 거래 시점 증빙용 표시명 스냅샷은 별도 요구 확인. K와 원지시량 복제는 복합 FK로 일관성을 보장하기 위한 의도적 중복. 현재고/진행량은 변경 원본에서 재생성 가능한 투영값이므로 캐시임을 명시한다. 단순히 모든 엔터티가 3NF라는 주장을 하지 않는다.

## 8. 수량 계약 및 데이터 흐름

```text
보유 = 기초 기준 잔고 + 기준점 이후 모든 유효 원장 증감(역분개 포함)
구획 점유 = Σ ALLOCATION.ALLOC_QTY (피킹 후 포함)
예약 점유 = Σ 해당 예약 ALLOCATION.ALLOC_QTY
미할당예약(K) = Σ (RESERVATION.OPEN_QTY - RESERVATION.ALLOCATED_QTY)
구획여유 = 보유 - 점유 - 점유와 중복되지 않는 활성 보류
신규 가용 원값(K) = 할당가능 위치 & AVAILABLE 구획의 여유 합 - 미할당예약(K)
신규 예약 허용량 = max(0, 신규 가용 원값)
```

가용 원값 음수는 부족 경보; 숨기지 않는다. 출고장·입고장 제외 정책은 예제 전제. 일반 이동이 미할당 약속을 침해하면 거절. LOT 지정/최소 유통기한 주문은 전체 신규가용 및 조건 적합 구획 여유를 동시에 확인해 즉시 할당하는 V1.3 제안 유지. 모든 수량은 동일 기준단위.

### 8.1 통합 사례: 예정 100, 도착 100, 검수불량 10, 인수 90, 주문 80, 출고 30+50

기초 0, W1·O1·P1·L1, 보관장 A01만 신규 할당 가능, 보류 0. 불량 10은 공급처 회수 전까지 미인수 실물. 주문 A는 80개 전량 예약, 검수 합격을 가정한다.

| 단계 | 미인수 | 입고장 보유 | A01 보유 | 출고장 보유 | 확정 보유 | 예약 OPEN | 전체 점유 | 미할당 | 신규 가용 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 도착 100 | 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 검수 90/10 | 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 인수 90 | 10 | 90 | 0 | 0 | 90 | 0 | 0 | 0 | 0 |
| 적치 90 | 10 | 0 | 90 | 0 | 90 | 0 | 0 | 0 | 90 |
| 예약 80 | 10 | 0 | 90 | 0 | 90 | 80 | 0 | 80 | 10 |
| 할당 80 | 10 | 0 | 90 | 0 | 90 | 80 | 80 | 0 | 10 |
| 피킹 50 | 10 | 0 | 40 | 50 | 90 | 80 | 80 | 0 | 10 |
| 출고 30 | 10 | 0 | 40 | 20 | 60 | 50 | 50 | 0 | 10 |
| 피킹 30 | 10 | 0 | 10 | 50 | 60 | 50 | 50 | 0 | 10 |
| 출고 50 | 10 | 0 | 10 | 0 | 10 | 0 | 0 | 0 | 10 |
| 공급처 불량 회수 10 | 0 | 0 | 10 | 0 | 10 | 0 | 0 | 0 | 10 |

#### 업무 증빙 샘플 (ID는 이해용 가상값)

| 테이블 | 샘플 행 / 참조 |
|---|---|
| INBOUND_ORDER / INBOUND_LINE | I1 / IL1 예정 P1 100 |
| ARRIVAL / ARRIVAL_LINE | D1 / DL1 실도착 P1 100, IL1 참조 |
| INSPECTION | QC1, DL1, PASS=90 FAIL=10 |
| RECEIPT / RECEIPT_LINE | RC1 / RL1, DL1·QC1·S1·E1 참조, 90 |
| CUSTODY_MOVEMENT | CM1 도착 100, CM2 RL1 인수전환 90, CM3 공급처 회수 10 |
| OUTBOUND_ORDER / OUTBOUND_LINE | OB1 / OL1 P1 80 (화주 O1과 별도 식별자) |
| RESERVATION / ALLOCATION | R1(OL1), A1(R1,S2), A2(R1,S3) |
| WAREHOUSE_TASK / WAREHOUSE_TASK_LINE | T1/TL1 PUTAWAY 90(RL1), T2/TL2 PICK 80(A1) |
| OUTBOUND_CHECK | Q1(A2) 50 합격, Q2(A2) 30 합격 |
| SHIPMENT / SHIPMENT_LINE | SH1(E4)/1 A2 30, SH2(E6)/1 A2 50; 모두 OL1/S3 |
| SHIP_CHECK_USE | (SH1,1,Q1) 30; (SH2,1,Q1) 20; (SH2,1,Q2) 30 |

#### 사건과 수불원장

| 이벤트 | 타입 | 작업상세 | 원장 (순번, 구획, 증감, 할당) |
|---|---|---|---|
| E1 | RECEIPT | — | (1,S1,+90,–) |
| E2 | PUTAWAY | TL1 | (1,S1,−90,–), (2,S2,+90,–) |
| E3 | PICK | TL2 | (1,S2,−50,A1), (2,S3,+50,A2) |
| E4 | SHIP | — | (1,S3,−30,A2) |
| E5 | PICK | TL2 | (1,S2,−30,A1), (2,S3,+30,A2) |
| E6 | SHIP | — | (1,S3,−50,A2) |

미인수 도착/회수는 확정 수불 원장에 없음. E1~E6 6개 수불사건, 9개 원장행. 예약·할당 명령은 별도 COMMAND_RECEIPT와 RESERVATION_TXN을 기록하고 보유 원장은 생성하지 않는다. 최종 S1=0, S2=10, S3=0, A1/A2=0(행 보존), R1 ISSUED=80, OPEN=0. 미인수 10은 회수하여 0. 예정 미확정량 10은 별도 취소/추가 반입 정책 대상(자동 종료 아님).

#### 두 주문이 동일 구획을 공유하는 반례

A 주문 출고대기 50, B 주문 출고대기 40이 같은 S3·LOT에 섞여도 ALLOCATION은 주문별로 구분된다. A가 60을 출고하려면 총 대기재고 90이 아니라 A의 점유 및 합격 미소진량 50을 비교해 거절한다. B의 40을 사용하면 안 된다. S3는 신규 할당 금지라 신규 주문 C의 할당 후보에서도 제외된다. 구획을 주문별로 새로 만들 필요는 없다.

## 9. 트랜잭션·서비스·화면 통합

| 업무 명령 | 업무 근거 / 지시 | 함께 반영되는 재고 엔진 | 화면 |
|---|---|---|---|
| Receive | RECEIPT_LINE + CUSTODY_MOVEMENT | WORK_EVENT, STOCK_LEDGER, STOCK_BALANCE (필요시 구획 생성) | 반입 |
| Putaway | WAREHOUSE_TASK_LINE | WORK_EVENT, STOCK_LEDGER, STOCK_BALANCE | 공통 작업 |
| Reserve | OUTBOUND_LINE | RESERVATION, STOCK_AVAIL_CTRL, RESERVATION_TXN | 반출 |
| Allocate | RESERVATION | ALLOCATION, STOCK_BALANCE 점유, RESERVATION, STOCK_AVAIL_CTRL, RESERVATION_TXN | 자동 또는 반출 |
| Pick | WAREHOUSE_TASK_LINE + 출발 ALLOCATION | WORK_EVENT, STOCK_LEDGER, STOCK_BALANCE, 출발/도착 ALLOCATION, RESERVATION_TXN | 공통 작업 |
| Ship | SHIPMENT_LINE, SHIP_CHECK_USE | WORK_EVENT, STOCK_LEDGER, STOCK_BALANCE, ALLOCATION, RESERVATION, RESERVATION_TXN | 반출 |
| Hold / Adjust | 예외·승인 근거 | 보류 또는 조정 원장 및 필요한 예약 조정 | 예외/승인 |

모든 변경 명령에 COMMAND_RECEIPT 멱등키. 재고 변경을 여러 서비스의 독립 COMMIT으로 나누지 않는다. 한 Oracle 트랜잭션에서 업무 증빙·이벤트·원장·잔고·예약·작업실적·결과를 같이 반영한다. AI는 자연어를 검증 가능한 업무 명령으로 변환하고 승인·권한은 Application Service에서 확인한다. 사용자 임의 SQL/수불 leg 입력은 금지. 현장 물리 작업은 스캔 중심 화면이 적합하다.

잠금 순서 통합 제안: 명령접수 → 마감 통제(도입 시) → 전체 K 정렬 → 업무 헤더/상세(변경 대상) → 잔고/구획 ID순(신규 구획 UK 확보 포함) → 예약 ID순 → 할당 ID순 → 검수·보류·복귀 등 관련 행. 기존 V1.3은 잔고가 예약보다 먼저, V2.0은 예약이 먼저였다. 이 문서에서는 V1.3의 잔고 우선에 업무행 계층을 추가한 후보를 택한다. 실제 모든 쓰기 경로 lock graph 검증 및 ADR 승인 필요. 초기에는 모든 K 변경에 제어행 잠금(정상 피킹/확정 생략 최적화는 보류). 잠금 후 다시 조회, 집합 변화 시 전체 재시도. 인기 SKU 경쟁은 실측 후 최적화한다.

## 10. 예외 처리와 후속 모델 — 31개 기본 범위 밖

| 영역 | 기존 근거 / 후보 | 통합 판단 및 남은 사항 |
|---|---|---|
| 부족 신고 | DISCREPANCY | V1.3 유지 필요. 실제 부족 사실과 재고조정 분리. 원본 카드 PK/FK 대조 전 속성 확정 금지 |
| 조사 처리 | ISSUE_ACTION | V1.3 실사/조사 이력. DISCREPANCY 연결 후보 |
| 조정 승인 | ADJ_DECISION | V1.3 승인 후 원장 및 보류 해제 동시 반영. 이벤트 연결 후보 |
| 피킹 후 취소·복귀 | RETURN_TASK (V1.3) | WAREHOUSE_TASK_LINE 전환 후보. 취소 변경행/원할당별 미복귀량 대사 확보 전 제거 금지 |
| 반입 취소·초과·정정 | INBOUND_CHANGE 및 승인 근거 | 반입 승인본 범위 밖. BR-016~021 상세 정책·귀속·수량 이력 필요 |
| 센터 간 이동 | 이동 요청/운송중 재고/수령 | 동일 센터 일반 이동과 다름. 운송 중 구획, 소유·마감·부분 인수 설계 필요 |
| 재고실사 | 실사 지시·계수·조정 승인 | 기준시점, 동시 수불, 재실사 정책 확정 필요 |
| 일재고·월마감 | STOCK_DAILY/STOCK_MONTHLY 후보 | 희소 집계 또는 월 기준점+원장, 마감 버전/소급 정정 별도 설계 |
| 기타 | 시리얼, 포장, Wave, ERP 전송함, 구매발주, 재고대사, 권한 | 후속 설계. 현재 엔터티가 완전한 WMS 모델은 아님 |

V1.3의 부족 5 사례: 피킹 성공량만 기록, 미피킹 5의 할당 해제·미할당 복원·보류와 불일치 접수 동시 커밋. 재할당은 미할당을 소진. 조사 결과 실제 분실 확정 시 조정 원장 −5와 보류 해제. 상품 발견 시 보류만 해제. 정상 경로 구현과 별개로 예외 경로의 DB 검증이 필수다.

## 11. 문서 간 차이 및 ADR 후보 (승인 전)

| ID | 충돌/결정 | 채택 후보 | 검증 / 영향 |
|---|---|---|---|
| U01 | 반입 헤더·실상품·인수 전 실물 | 승인 V1.2 그대로 | 무발주/오배송/검수면제 테스트; 반입 원본 변경 없음 |
| U02 | 반출 점유와 가용 | V1.3 그대로 | 피킹 후 점유 유지, 출고장 신규 할당 제외, 미할당 제어 |
| U03 | 작업 공통화 | 2개 지시 테이블, 성공 실적 이벤트 재사용 | 공통 작업 V1.0 신규 승인 필요 |
| U04 | V1.3 STOCK_HOLD→잔고 vs V2.0→구획 | 잔고 PK(SLICE_ID) 직접 FK 후보 | 1:1 잔고 생성 정책과 일치, 원본 카드 대조 후 물리 FK 결정 |
| U05 | V1.3 잠금 잔고 우선 vs V2.0 예약 우선 | §9 단일 순서 제안 | 모든 명령·배치의 lock graph 및 19c 동시성 검증 |
| U06 | V1.3 취소 후 점유 해제·복귀 vs V2.0 점유 유지 복귀 후 취소 | 두 흐름 혼합 금지. 기존 V1.3 업무 요구 유지, 공통 작업 전환은 미복귀량 추적·승인 전 보류 | 물리 복귀 전 타 주문 사용 금지; RETURN_TASK 제거 금지 |
| U07 | V1.3 SIGNED_QTY vs V2.0 QTY_DELTA | 논리 표준 QTY_DELTA 후보 | 실제 DB/코드명 대조. 이름만 보고 컬럼 추가 금지 |
| U08 | 명령·이벤트 관계 및 원장 필수성 | 명령당 사건 0..N; 사건당 원장 0..N, 재고변동 사건 ≥1 | COMMAND_ID FK 신규 제안. 기존 사건 정의 검증 |
| U09 | SHIPMENT의 EVENT_ID | V1.3 필수·UK 유지, 확정 시 생성 | 초안 저장 필요 여부 미확정 |
| U10 | 입고 원천 FIFO / 동일구획 내 실물 귀속 | 현재 구획 단위까지만 보장 | 원천별 추적 필요 시 별도 레이어. RECEIPT_LINE_ID만으로는 부족 |
| U11 | 조정·정정 및 월마감 | 기존 이력 불변, 역분개 원칙 유지 | 후속 사용/마감 후 정책 없이 단순 역분개 금지 |
| U12 | 다중 작업 지시 및 미복귀 귀속 | 동일 출발 할당의 열린 작업잔량 합계≤가능량, 적치는 인수별 한도+구획 여유 | 동시 작업 지시가 같은 할당을 중복 지시하지 않도록 잠금. 실패/취소 이력 및 귀속 확인 |

U01~U02는 선행 기준 유지(반출 V1.3 자체는 운영 승인 전). U03~U12의 새 제안은 독립 검토 후 ADR에 기록한다. 승인 전 운영 스키마 변경 금지.

## 12. 대사 및 성능 검증

| 검증 ID | 불변조건 / 검증 대상 | 구분 |
|---|---|---|
| R1 | 원장 증감과 보유 잔고 일치(역분개 포함) | 원장 대사 |
| R2/R3 | 구획별/예약별 ALLOCATION 합과 각 점유 캐시 일치 | 점유 대사 |
| R4 | K별 미할당 예약 합과 제어행 일치 | 가용 대사 |
| R5 | 예약 이력 4개 증감합과 OPEN/ALLOCATED/ISSUED/CANCELLED 일치 | 변경 대사 |
| R6 | 할당별 유효 출고 원장·확정상세·검수 소진량 일치 | 업무 대사 |
| R7 | 고아 FK·누락 잔고/예약/제어행·중복 요청·이동 반대 leg 누락 | 구조 대사 |
| R8/R9 | 할당 위치 정책 위반·오래된 피킹·미복귀·귀속 없는 대기수량 | 예외 대사 |
| R10 | 미인수 실물 이동 합과 도착-인수-회수 잔량, 인수 원장 증가 일치 | 반입 대사 후보 |
| R11 | 작업별 유효 성공량과 COMPLETED_QTY 및 열린 지시 한도 일치 | 작업 대사 후보 |

대사는 같은 기준 SCN 또는 일관된 읽기 시점으로 수행해야 서로 다른 트랜잭션의 중간 데이터를 비교하지 않는다. 대량 대사는 범위/기간/배치 단위로 분리, 차이 발견 시 원인 검증 후 복구. 캐시를 임의 UPDATE해 이력을 숨기지 않는다.

일 100만 leg × 365일=연 3억6500만 행. 원장 기간 파티션 및 인덱스는 Oracle 에디션/라이선스와 PK 유지 비용 검토 후 DB-001에서 확정. WORK_EVENT의 EFFECTIVE_DATE를 원장에 복제할지 여부도 실제 조회·정합성·파티션 설계와 함께 판단. 현재고 조회는 STOCK_BALANCE를 사용하고 과거 재고는 월 기준점+수불 전략을 우선 검토. 처리량, p95/p99, hot K lock wait, 최대 동시 사용자, 원장 재생성 시간은 실측해야 한다.

## 13. 개발 착수 전 인수 테스트

| ID | 사례 | 기대 결과 |
|---|---|---|
| T01 | 예정 100에 60/40 분할 도착 | 각 도착일·수량 보존 |
| T02 | 예정 없이 도착, 실제 B 오배송 | 실제 B 별도 기록; A 예정 자동 소진 금지 |
| T03 | 도착 100, 검수 90/10 | 인수 90, 미인수 10 |
| T04 | 다른 도착의 검수 연결 | 복합 FK 또는 서비스 거절 |
| T05 | 재검 후 과거 판정 재사용 | 유효 판정만 소진, 이중 인수 금지 |
| T06 | 90 적치, 예약 80, 피킹 50 | 센터 보유 90, 가용 10 |
| T07 | 같은 출고장/LOT의 A 50, B 40, A 60 출고 | A 주문 한도 위반 거절 |
| T08 | 한 검수 50을 30+20 소진 | 초과 사용 거절 |
| T09 | 두 검수 20+30을 한 확정에서 소진 | SHIP_CHECK_USE 2행, 합계 50 |
| T10 | 출고대기장 신규 할당 | 거절 |
| T11 | 작업지시 80에 50 완료 후 추가 40 | 잔량 초과 거절 |
| T12 | 열린 작업지시가 같은 할당을 중복 점유 | 한도 초과 거절 |
| T13 | 동일 요청 재전송 / 다른 payload | 기존 결과 / 충돌 거절 |
| T14 | 보유 100에서 동시 80/80 예약 | 초과예약 방지, 부분예약은 정책대로 |
| T15 | 원장 기록 후 오류 | 전체 롤백, 결과 없음 |
| T16 | NULL LOT 구획 동시 생성 | 구획·잔고 각각 1행 |
| T17 | 피킹 중 부족 5, 재할당, 승인조정 | V1.3의 보류·가용량 대사 일치 |
| T18 | 피킹 후 취소/복귀 전 | 타 주문 재할당·확정 불가, 귀속 대사 |
| T19 | 실제 반품과 오류 역분개 | 별도 경로 및 예약 변화 구분 |
| T20 | 마감 후 정정/마감 동시 경합 | 승인된 정책에 따라 차단·처리 |
| T21 | 원장·점유·이력 재생성 | R1~R11 정상 0건, 오류 주입 시 검출 |
| T22 | 500만 현재고·100만 일수불 부하 | 합의 목표에 따라 실측 |

이번 산출물의 자동 검증은 엔터티 중복/관계 대상 존재 여부/개수 및 §8 예제의 산술을 확인한 것이다. 19c DB 트랜잭션·Rails·Mermaid 렌더링(Obsidian)·실부하 테스트는 미실행. SVG는 별도로 생성했다. T01~T22는 구현 인수 테스트 목록이며 통과 결과가 아니다.

## 14. 학습 과제와 개발 순서

1. 예정 100과 실도착 90, 다른 상품 10이 있을 때 각 PK/FK의 샘플을 작성한다. 예정량은 왜 100을 유지하는가?
2. A 50, B 40이 동일 구획을 공유할 때 주문별 할당과 SHIP_CHECK_USE를 직접 작성한다. 잔고 90만으로는 출고 검증이 불가능한 이유는 무엇인가?
3. 원장과 현재고가 일치해도 예약이력에서 불일치가 발생할 수 있는 반례를 만들고 R2~R5 검증을 적용한다.
4. Claude/Codex 독립 검토: §11의 충돌 결정, 관계 사전·수량 계약을 검증하고 오류/누락/승인 경계를 보고한다. 실제 프로젝트 파일이 있으면 AGENTS.md와 원본 카드부터 확인한다. 기존 파일을 덮어쓰거나 DDL을 만들지 않는다.

다음 단계: 독립 검토 결과를 `docs/50-results`에 기록 → 의사결정 승인 후 `docs/30-decisions`의 ADR 갱신 → 원본 엔터티 카드 및 파생 ERD 일치 확인 → DB-001 Oracle 19c 물리 모델(DDL, 복합 FK, 인덱스, 파티션, 멱등성, 잠금) → DEV-001 Rails 8 구현 → TEST-001 자동검증 → PERF-001 실부하 검증. 초기 개발 범위는 반입/반출/적치/피킹 정상·분할 경로로 제한하되 운영 전 예외 처리 및 정정의 필수 요구를 구현한다.
