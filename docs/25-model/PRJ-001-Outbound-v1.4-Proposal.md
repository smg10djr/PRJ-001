---
project: PRJ-001
id: PRJ-001-ERD-003
version: "1.4"
status: proposed
created: 2026-12-15
engine: A8
stack: [Oracle 19c, Rails 8]
tags: [PRJ-001, WMS, outbound, ERD, A8]
---
# 반출 업무 데이터 모델 V1.4 — 수정 제안

> [!abstract] 제안 요약
> 반출확정(SHIPMENT)은 반드시 하나의 반출지시(OUTBOUND_ORDER)에 귀속한다. 지시 1건에 대해 0~N건 분할 확정을 허용한다. 상세 간 추적은 유지하고 복합 FK로 헤더·상세의 지시 일치를 강제한다. ERP 확장을 위해 채택한 A8의 WORK_EVENT 및 STOCK_LEDGER 분리 구조를 유지한다. 합배송은 추후 배송/상차 영역에서 여러 확정을 묶는 방식으로 처리한다. 이 문서는 승인 요청용이며 운영 DDL 또는 기존 승인 문서를 대체하지 않는다.

## 0. 기준과 승인 경계

- 반출 V1.3: `PRJ-001-Outbound-v1.3.pdf` 1~9쪽. 피킹 이후 주문별 점유, K 제어행, 검수 소진, 부족·복귀, 멱등성 및 대사 규칙을 계승한다. 9쪽 Q8(합배송 허용 여부)은 미확정이었다.
- [[ADR-DB-001-A8]]: 사용자가 2026-12-15에 채택한 재고 엔진 저장 아키텍처. 8개 엔진 테이블 선택은 승인되었으나 업무 정책/운영 DDL은 승인되지 않았다.
- [[PRJ-001-Integrated-ERD-v1.0]], [[PRJ-001-Common-Warehouse-Task-Design-v1.0]], [[PRJ-001-DB-001-Oracle-Physical-Model-v1.0]], DB-001 A8 `01_schema.sql`: 관계 및 물리 초안의 입력. 실습 OUTBOUND_LINE은 테스트 대역이지 운영 테이블이 아니다.
- [[INBOUND-ERD-Approved-v1.2]]: 반입 승인 범위 유지. 반입 확정 헤더에 예정 ID를 추가하지 않는다. 이번 단일 지시 정책을 반입에 일반화하지 않는다.
- 로컬 원본 카드, AGENTS.md 및 실제 Oracle 인스턴스는 확인할 수 없으므로 신규 제안 파일만 작성한다.

## 1. 왜 변경하는가

V1.3의 연결 경로는 OUTBOUND_ORDER → OUTBOUND_LINE → SHIPMENT_LINE → SHIPMENT이다. 지시와 확정의 업무 관계는 이미 존재하지만 헤더 간 직접 FK가 없고 여러 지시를 한 확정에 섞을 수 있는 모델이다. ERD-005 개요 그림에서는 상세 교차 관계까지 일부 생략되어 혼동을 유발했다.

V1.4 제안은 단일 지시별 확정을 명시한다. 하나의 지시는 아직 확정되지 않았거나 여러 차례 분할 출고될 수 있다. 확정은 반드시 지시 한 건에 속한다. 전량 취소한 지시는 확정 0건도 정상이다. 지시 처리완료는 유효 출고와 유효 취소의 합이 요청량에 이른 상태이지 반드시 전량 출고했다는 뜻은 아니다.

| 항목 | V1.3 | V1.4 제안 |
|---|---|---|
| 지시 → 확정 | 상세를 통한 간접 관계 | SHIPMENT.OUTBOUND_ID 필수 FK, 1:0..N |
| 확정상세 → 지시상세 | 필수 참조 | 유지, OUTBOUND_ID 복합 FK로 일치 강제 |
| 예약·할당 | RESERVATION + ALLOCATION | STOCK_COMMITMENT (A8) |
| 현재고 | STOCK_BALANCE | STOCK_SLICE (A8) |
| 확보 이력 | RESERVATION_TXN | STOCK_COMMITMENT_TXN (A8) |
| 검수·피킹·원장 귀속 | ALLOCATION_ID | COMMITMENT_ID |
| 확정과 사건 | SHIPMENT.EVENT_ID 필수 UK | 유지, 다품목 확정도 사건 1건과 원장 N행 |
| 합배송 | 정책 미확정 | 한 확정에 여러 지시는 금지 후보. 배송 묶음은 후속 영역 |
| 취소 수량 | RESERVATION.CANCELLED_QTY | OUTBOUND_LINE.CANCELLED_QTY 캐시 후보 + 독립 취소 증빙 |

## 2. 반출 핵심 ERD

![[PRJ-001-Outbound-v1.4-ERD.svg]]

```mermaid
erDiagram
    OUTBOUND_ORDER ||..|{ OUTBOUND_LINE : 지시상세
    OUTBOUND_ORDER ||..o{ SHIPMENT : 분할확정
    SHIPMENT ||--|{ SHIPMENT_LINE : 확정상세
    OUTBOUND_LINE ||..o{ SHIPMENT_LINE : 지시귀속
    OUTBOUND_LINE ||..o{ STOCK_COMMITMENT : 주문별확보
    STOCK_SLICE o|..o{ STOCK_COMMITMENT : 구획지정
    STOCK_COMMITMENT ||..o{ OUTBOUND_CHECK : 피킹후검수
    STOCK_COMMITMENT ||..o{ SHIPMENT_LINE : 확보소진
    STOCK_SLICE ||..o{ SHIPMENT_LINE : 실제반출구획
    OUTBOUND_CHECK ||--o{ SHIP_CHECK_USE : 검수소진
    SHIPMENT_LINE ||--|{ SHIP_CHECK_USE : 검수근거
    WAREHOUSE_TASK ||..o{ WAREHOUSE_TASK_LINE : 작업명세
    STOCK_COMMITMENT o|..o{ WAREHOUSE_TASK_LINE : 작업귀속
    WAREHOUSE_TASK_LINE o|..o{ WORK_EVENT : 실행
    WORK_EVENT ||..o| SHIPMENT : 출고반영
    WORK_EVENT ||--|{ STOCK_LEDGER : 수량증감
    STOCK_SLICE ||..o{ STOCK_LEDGER : 증감대상
    STOCK_COMMITMENT o|..o{ STOCK_LEDGER : 주문귀속
```

그림은 확정 완료 상태를 기준으로 한다. 작성 중 전표는 상세 0건을 허용할 수 있지만 제출한 지시 및 확정된 출고는 상세 1건 이상이어야 한다. SHIPMENT는 실제 확정 시 생성하는 정책을 우선 제안한다. 실선은 식별관계, 점선은 비식별관계다. 검수 면제는 본 초기안에서 허용하지 않는다. A8의 COMMAND_RECEIPT, STOCK_AVAIL_CTRL, STOCK_HOLD, STOCK_COMMITMENT_TXN 관계 및 부족/취소/복귀의 후속 관계는 §6~8에서 정의한다.

## 3. 엔터티 목록 및 Grain

| 엔터티 | 한 행의 의미 | PK | 업무 유일키/주요 참조 |
|---|---|---|---|
| OUTBOUND_ORDER | 한 센터·화주에 지시한 출고 전표 | OUTBOUND_ID | (SOURCE_SYSTEM, EXT_ORDER_NO, SPLIT_NO) |
| OUTBOUND_LINE | 지시 내 상품/조건/수량 한 줄 | OUTBOUND_LINE_ID | (OUTBOUND_ID, LINE_NO), 지시 FK |
| OUTBOUND_CHECK | 피킹 후 확보 물량의 한 판정/차수 | CHECK_ID | 확보 FK, 물량·재검 식별자 후보 |
| SHIPMENT | 단일 지시의 한 번의 확정 | SHIPMENT_ID | OUTBOUND_ID 필수 FK, EVENT_ID 필수 UK |
| SHIPMENT_LINE | 확정 내 지시상세·확보·구획별 소진 명세 | SHIPMENT_ID, SEQ_NO | 지시·확보·구획 복합 참조 |
| SHIP_CHECK_USE | 한 확정상세가 한 검수에서 소진한 수량 | SHIPMENT_ID, SEQ_NO, CHECK_ID | 확정상세 및 검수 FK, 확보 일치 |

반출 기본 업무 6개, 공통 작업 2개, A8 엔진 8개, 기준정보 참조 5개, 반입 8개 = 통합 ERD 기본 범위 29개. OUTBOUND_ID 관계 추가 자체는 테이블 증가가 없다. 단, 기존 V1.3의 RETURN_TASK, DISCREPANCY, ISSUE_ACTION, ADJ_DECISION 및 신규 취소 증빙 후보 등은 이 29개 범위 밖이다. 운영 전체 테이블 수를 확정한 것이 아니다.

## 4. 속성 사전 (논리/물리 초안)

모든 ID는 NUMBER(19), 수량은 기준단위 NUMBER(18,3), 업무 순번 NUMBER(10), 날짜 DATE, 시각 TIMESTAMP(6)을 기본으로 한다. PK·필수 FK는 NOT NULL. 수량의 음수 허용은 원장과 명시적 증감 이력에 한정한다. 코드 길이 및 발번 범위는 물리 설계 시 확정한다.

| 엔터티 | 주요 필수 속성 | 조건·선택 속성 및 비고 |
|---|---|---|
| OUTBOUND_ORDER | OUTBOUND_ID, SOURCE_SYSTEM, EXT_ORDER_NO, SPLIT_NO, WAREHOUSE_ID, OWNER_ID, SHIP_TO_PARTY_ID, STATUS | OUTBOUND_NO(내부 문서번호 후보), REQUEST_DATE, 지시일시; 내부 생성 시에도 안정적인 원천 식별자 발급. 분할번호 기본 1 |
| OUTBOUND_LINE | OUTBOUND_LINE_ID, OUTBOUND_ID, LINE_NO, WAREHOUSE_ID, OWNER_ID, PRODUCT_ID, REQUEST_QTY, CANCELLED_QTY(기본 0) | REQUIRED_LOT_ID, MIN_EXPIRY_DATE, 입력단위·환산량(필요 시), ISSUED_QTY 캐시 후보(실습 대역과 구분). 최초 지시량 불변, 증량은 추가 상세 |
| OUTBOUND_CHECK | CHECK_ID, COMMITMENT_ID, PASS_QTY, FAIL_QTY, STATUS, INSPECTED_AT, INSPECTOR_ID | PORTION_NO, REVISION_NO, PREVIOUS_CHECK_ID, FAIL_EVENT_ID 후보. 판정 물량 식별·유효성 및 재검 규칙 별도 검증 |
| SHIPMENT | SHIPMENT_ID, OUTBOUND_ID, EVENT_ID, CONFIRMED_AT, STATUS | SHIPMENT_NO(내부 문서번호 후보), CONFIRM_BASIS(상차/출문/인계: 현업 확정 필요), CONFIRMED_BY |
| SHIPMENT_LINE | SHIPMENT_ID, SEQ_NO, OUTBOUND_ID, OUTBOUND_LINE_ID, COMMITMENT_ID, SLICE_ID, SHIP_QTY | 상품·LOT는 구획에서 추적. SHIP_QTY > 0. 확정 증빙 불변 |
| SHIP_CHECK_USE | SHIPMENT_ID, SEQ_NO, CHECK_ID, COMMITMENT_ID, USE_QTY | USE_QTY > 0. COMMITMENT_ID는 두 부모의 동일 확보를 강제하기 위한 중복 FK 후보 |

OUTBOUND_ORDER의 원천 업무 유일키를 보존한다. 기존 V1.3의 외부 주문 분할 추적이 내부 문서번호로 대체되어서는 안 된다. LOT/유통기한 제한이 있는 주문은 전체 가용과 조건 구획 여유를 모두 검사하고 즉시 할당하는 기존 제안을 유지한다. 구획 위치·상태·LOT·상품·화주 등은 과거 원장을 위해 불변으로 관리한다.

## 5. 관계 및 DB 제약조건

### 5.1 직접 연결의 핵심

```text
OUTBOUND_ORDER OB001
  ├─ OUTBOUND_LINE OL001 (100개)
  ├─ SHIPMENT SH001 (30개) → SHIPMENT_LINE → OL001
  └─ SHIPMENT SH002 (70개) → SHIPMENT_LINE → OL001
```

지시가 0..N개의 확정을 가질 수 있지만 확정은 반드시 지시 1건에 속한다. 확정 헤더의 OUTBOUND_ID와 확정상세의 OUTBOUND_LINE_ID에서 도출되는 OUTBOUND_ID는 같아야 한다.

| 부모 | 자식 | 부모 한 건당 자식 | 자식에서 부모 | FK 또는 검증 |
|---|---|---|---|---|
| OUTBOUND_ORDER | OUTBOUND_LINE | 0..N(작성), 1..N(지시) | 1 | OUTBOUND_ID 및 센터·화주 일치 |
| OUTBOUND_ORDER | SHIPMENT | 0..N | 1 | SHIPMENT.OUTBOUND_ID |
| SHIPMENT | SHIPMENT_LINE | 1..N(확정) | 1 | (SHIPMENT_ID, OUTBOUND_ID) |
| OUTBOUND_LINE | SHIPMENT_LINE | 0..N | 1 | (OUTBOUND_LINE_ID, OUTBOUND_ID) |
| STOCK_COMMITMENT | SHIPMENT_LINE | 0..N | 1 | (COMMITMENT_ID, OUTBOUND_LINE_ID, SLICE_ID) |
| STOCK_SLICE | SHIPMENT_LINE | 0..N | 1 | SLICE_ID |
| STOCK_COMMITMENT | OUTBOUND_CHECK | 0..N | 1 | COMMITMENT_ID |
| OUTBOUND_CHECK | SHIP_CHECK_USE | 0..N | 1 | (CHECK_ID, COMMITMENT_ID) |
| SHIPMENT_LINE | SHIP_CHECK_USE | 1..N(검수필수 확정) | 1 | (SHIPMENT_ID, SEQ_NO, COMMITMENT_ID) |
| WORK_EVENT | SHIPMENT | 0..1 | 1 | EVENT_ID 필수 UK FK |
| WORK_EVENT | STOCK_LEDGER | 1..N(수량변동) | 1 | EVENT_ID, LEG_NO |

### 5.2 복합 FK 규약 (Oracle DDL 설계 조각)

다음은 전체 CREATE TABLE에 반영할 제약조건 정의 조각이다. 아직 승인·실행되지 않았으므로 기존 DB에 일괄 실행하지 않는다. 모든 자식의 아래 복합 FK 구성 컬럼은 필수 NOT NULL로 정의한다. STOCK_COMMITMENT.SLICE_ID는 미할당일 때만 NULL이며 확정에서 참조하는 구획은 필수다.

```sql
-- 부모의 참조 가능 키
ALTER TABLE OUTBOUND_ORDER ADD CONSTRAINT UK_OB_SCOPE
  UNIQUE (OUTBOUND_ID, WAREHOUSE_ID, OWNER_ID);
ALTER TABLE OUTBOUND_LINE ADD CONSTRAINT UK_OL_ORDER
  UNIQUE (OUTBOUND_LINE_ID, OUTBOUND_ID);
ALTER TABLE SHIPMENT ADD CONSTRAINT UK_SH_ORDER
  UNIQUE (SHIPMENT_ID, OUTBOUND_ID);
ALTER TABLE STOCK_COMMITMENT ADD CONSTRAINT UK_COM_OB_SLICE
  UNIQUE (COMMITMENT_ID, OUTBOUND_LINE_ID, SLICE_ID);
ALTER TABLE OUTBOUND_CHECK ADD CONSTRAINT UK_OC_COM
  UNIQUE (CHECK_ID, COMMITMENT_ID);
ALTER TABLE SHIPMENT_LINE ADD CONSTRAINT UK_SL_COM
  UNIQUE (SHIPMENT_ID, SEQ_NO, COMMITMENT_ID);

-- 관계의 일치 강제
ALTER TABLE OUTBOUND_LINE ADD CONSTRAINT FK_OL_SCOPE
  FOREIGN KEY (OUTBOUND_ID, WAREHOUSE_ID, OWNER_ID)
  REFERENCES OUTBOUND_ORDER (OUTBOUND_ID, WAREHOUSE_ID, OWNER_ID);
ALTER TABLE SHIPMENT ADD CONSTRAINT FK_SH_ORDER
  FOREIGN KEY (OUTBOUND_ID) REFERENCES OUTBOUND_ORDER (OUTBOUND_ID);
ALTER TABLE SHIPMENT_LINE ADD CONSTRAINT FK_SL_SH_ORDER
  FOREIGN KEY (SHIPMENT_ID, OUTBOUND_ID)
  REFERENCES SHIPMENT (SHIPMENT_ID, OUTBOUND_ID);
ALTER TABLE SHIPMENT_LINE ADD CONSTRAINT FK_SL_OL_ORDER
  FOREIGN KEY (OUTBOUND_LINE_ID, OUTBOUND_ID)
  REFERENCES OUTBOUND_LINE (OUTBOUND_LINE_ID, OUTBOUND_ID);
ALTER TABLE SHIPMENT_LINE ADD CONSTRAINT FK_SL_COM_SCOPE
  FOREIGN KEY (COMMITMENT_ID, OUTBOUND_LINE_ID, SLICE_ID)
  REFERENCES STOCK_COMMITMENT (COMMITMENT_ID, OUTBOUND_LINE_ID, SLICE_ID);
ALTER TABLE SHIP_CHECK_USE ADD CONSTRAINT FK_SCU_SL_COM
  FOREIGN KEY (SHIPMENT_ID, SEQ_NO, COMMITMENT_ID)
  REFERENCES SHIPMENT_LINE (SHIPMENT_ID, SEQ_NO, COMMITMENT_ID);
ALTER TABLE SHIP_CHECK_USE ADD CONSTRAINT FK_SCU_OC_COM
  FOREIGN KEY (CHECK_ID, COMMITMENT_ID)
  REFERENCES OUTBOUND_CHECK (CHECK_ID, COMMITMENT_ID);
```

A8의 기존 K=(WAREHOUSE_ID,OWNER_ID,PRODUCT_ID) 복합 FK 및 STOCK_LEDGER(COMMITMENT_ID,SLICE_ID) 참조를 그대로 유지한다. 원장의 COMMITMENT_ID는 일반 반입/적치 등에서는 NULL 가능하지만 피킹/출고 원장행에는 필수다. 출고 이벤트 유형, 원장 음수량, 동일 주문별 소진, 검수 사용 합계, 판정 유효성은 교차 행 검증을 추가해야 한다. FK만으로 이를 보장할 수 없다.

### 5.3 인덱스 후보

SHIPMENT(OUTBOUND_ID, CONFIRMED_AT, SHIPMENT_ID), SHIPMENT_LINE(OUTBOUND_LINE_ID, OUTBOUND_ID), SHIPMENT_LINE(COMMITMENT_ID, OUTBOUND_LINE_ID, SLICE_ID), OUTBOUND_CHECK(COMMITMENT_ID), SHIP_CHECK_USE(CHECK_ID, COMMITMENT_ID). 기존 PK/UK 인덱스와 선두 컬럼 중복 여부 및 실제 실행계획 검토 후 생성한다. SHIPMENT_LINE의 PK는 (SHIPMENT_ID,SEQ_NO)라서 헤더별 조회를 지원한다. 인덱스 추가가 무조건 성능 향상을 의미하지 않는다.

## 6. A8 연계와 업무 규칙

| 엔진 엔터티 | 반출에서의 역할 |
|---|---|
| STOCK_SLICE | 보유·전체 할당수량, 구획 식별 조건 |
| STOCK_COMMITMENT | 미할당, 피킹 전, 피킹 후 주문별 확보 잔량 |
| STOCK_COMMITMENT_TXN | 확보행별 부호 증감 및 명령·사건 참조 |
| STOCK_AVAIL_CTRL | K별 잠금 및 미할당 예약 집계 |
| STOCK_HOLD | 부족·리콜 등 사용 제한 |
| COMMAND_RECEIPT | 요청 단위 멱등성과 결과 |
| WORK_EVENT | 피킹·반출 등 실제 변동 사건 |
| STOCK_LEDGER | 구획별 부호 수량 증감, 주문 확보 귀속 |

주문별 `Σ OPEN_QTY + 유효출고 + 유효취소 <= REQUEST_QTY`. 미처리=요청-유효출고-유효취소. 미예약=미처리-전체 확보잔량. 구획별 `ALLOCATED_QTY = Σ 구획이 지정된 확보잔량`(PICKED 포함), `ALLOCATED_QTY + 유효보류 <= ON_HAND_QTY`. K별 `UNALLOC_RESERVED_QTY = Σ UNALLOCATED.OPEN_QTY`.

신규 가용 원값 = 할당 가능 위치 및 AVAILABLE 상태 구획의 Σ(보유-할당-중복되지 않는 유효보류) - K의 미할당 예약량. 부족 원값은 음수 그대로 경보로 보존하고 신규 예약은 제한한다. 피킹 후 출고대기장 신규 할당 금지. 주문·구획별 0 확보행은 과거 참조를 위해 보존한다. 확보행의 주문, 구획, 단계는 바꾸지 않는다. 피킹은 출발 확보 감소 및 도착 확보 증가다.

`WAREHOUSE_TASK_LINE.ALLOCATION_ID`를 `COMMITMENT_ID`로 변경 제안. PICK은 출발 확보 필수, PUTAWAY는 반입확정상세 참조 유지. 동일 확보의 열린 피킹 작업 잔량 합이 작업가능량을 초과하지 않게 제어한다. 정상 피킹 완료 시 WORK_EVENT(PICK), STOCK_LEDGER 두 행, 확보이력 두 행, 구획 잔고 및 작업실적을 동시 반영한다. 작업지시 자체는 수불이 아니다.

## 7. 업무 처리 및 트랜잭션

1. 지시 등록: 헤더·상세 생성. 아직 재고수불 없음. 예약 없는 상태 허용.
2. 예약: K 잠금 후 주문 잔량·신규 가용 검사. 미할당 확보행 증액 및 제어행·확보이력 반영. 지정 LOT 주문은 조건 구획 확인/즉시 할당 정책 후보 유지.
3. 할당: 미할당 감소와 구획 확보 증가, STOCK_SLICE.ALLOCATED_QTY 증가. 전체 확보잔량과 가용은 정상 전환에서 불변.
4. 작업지시: 확보·구획·목적지·요청량 검증. 미완료 작업의 중복 지시 제한.
5. 피킹: 실제 작업량만큼 출발/도착 보유와 점유를 함께 변경한다. 센터 총보유 불변. 원장에는 동일 사건의 음수·양수 행, 각각의 COMMITMENT_ID를 기록한다.
6. 검수: PICKED 확보별 유효 물량 판정. 유효 미판정량 한도, 재검의 이전 판정 무효화, 이미 사용된 합격량의 중복 재검/무효화 차단. 불합격 전환은 별도 수불과 확보 변화로 처리한다.
7. 확정: 명령 접수 → 잠금 → 지시/구획/확보/검수 한도 검증 → WORK_EVENT(SHIP) → SHIPMENT(지시 FK 포함) → SHIPMENT_LINE/SHIP_CHECK_USE → STOCK_LEDGER → 보유·할당 및 확보잔량 감소 → 확보이력 및 업무상태/결과 기록 → COMMIT. 하나라도 실패하면 전체 ROLLBACK.

확정 수량은 각 지시의 미처리량, 해당 PICKED 확보의 잔량, 유효 합격 미사용량 모두 이하여야 한다. 명세 전체를 확보·지시상세·검수별로 합산하여 검사한다(한 행씩만 검증하면 중복 소진 가능). 확정상세별 사용량 합 = SHIP_QTY. 한 SHIPMENT의 EVENT_ID 아래 원장 출고 음수량을 지시/확보/구획별로 비교한다. 일반 SHIP 사건에 양수 원장행 금지. 다품목 확정도 한 사건으로 묶되 서로 다른 상품의 수량을 단순 합계로 대사하지 않는다.

잠금 순서 후보(DB-001/ERD-005 기반): 명령 키 → 마감 게이트(도입 시) → 전체 K 정렬 → 업무행(헤더·상세 타입/ID 순) → 구획 ID 순 → 확보 ID 순 → 작업/검수/보류 등 관련 행. 같은 대상에 접근하는 모든 서비스 및 배치가 동일 규약을 지켜야 한다. 잠금 후 재조회, 잠금 집합 변경 시 전체 재시작. 초기에는 정상 피킹·확정도 K 잠금을 사용한다. 교착/일시적 잠금 실패는 전체 롤백 후 동일 요청키 제한 재시도. 멱등키 동일·내용 동일이면 기존 결과, 내용 다르면 오류. 새 분할확정은 새로운 요청키 사용. 실제 Oracle 동시성 검증 후 잠금 계층 승인 필요.

## 8. 취소·부족·정정 (V1.3 요구를 삭제하지 않음)

### 8.1 주문취소 증빙

A8의 STOCK_COMMITMENT_TXN은 확보행의 수량 증감 이력이다. 미예약 주문을 취소할 경우 확보행 자체가 없을 수 있어 주문취소 원본으로 대체할 수 없다. OUTBOUND_LINE.CANCELLED_QTY는 캐시 후보이며 단독 수정은 금지한다. 별도의 `OUTBOUND_CANCEL_TXN`(제안: CANCEL_ID PK, OUTBOUND_LINE_ID FK, COMMAND_ID FK, SEQ_NO, CANCEL_QTY 양수, REASON_CODE, 승인자/일시, UK(COMMAND_ID,SEQ_NO))으로 취소 원본을 보존하는 안을 권장한다. 초기에는 취소 확정 후 다시 주문이 필요하면 신규 지시상세를 발행한다. 취소 철회 요구가 있으면 보상 이력 구조를 별도로 결정한다. 이 후보를 채택하면 기본 29개에 1개가 추가되며 엔진 A8 자체는 8개 유지한다. 승인된 기존 취소 증빙 모델이 로컬에 있으면 우선 재사용 여부를 대조한다.

### 8.2 피킹 후 취소/복귀

V1.3 방식(취소 시 점유 해제 + 미복귀 작업 생성)을 후보로 유지한다. 취소량만큼 확보·구획 할당을 감소시키고 주문취소 증빙과 복귀지시를 한 트랜잭션으로 생성한다. 보유수량은 그대로다. 취소분의 미사용 검수량은 무효화하고, 물량이 실제 일반 보관위치로 복귀할 때만 신규 가용이 증가한다. 같은 출고대기 구획의 여러 주문이 섞일 수 있으므로 복귀 작업은 원래 COMMITMENT_ID와 취소 증빙을 참조해야 한다. 미복귀량 = 요청 복귀량-유효 복귀실적(작업 단순 취소로 없애지 않는다). 출고장 보유 = PICKED 점유 + 미복귀량 + 별도 격리분(서로 중복하지 않음). 기존 RETURN_TASK는 공통 작업으로 완전히 대체할 수 있는지 검증 전 제거하지 않는다.

### 8.3 부족·파손

실물 부족은 DISCREPANCY, 조사 ISSUE_ACTION, 조정 승인 ADJ_DECISION으로 처리한다(V1.3). 단순 부족 신고로 현재고를 차감하지 않는다. 잔여 점유 해제 및 미할당 복원, STOCK_HOLD 생성, 필요 시 대체 할당. 승인된 분실 조정에서 원장 감소와 보류 해제를 함께 반영한다. 피킹 후 파손은 정상 대기구획에서 불량구획으로 이동시키고 해당 확보 해제/미할당 복원, 유효 검수 무효화를 함께 처리한다.

### 8.4 역분개와 실제 반품

실물 인계 전 오확정만 정정 정책에 따라 원사건의 보상 원장을 만든다. 원장과 원확정 증빙을 삭제하거나 수량 덮어쓰기 금지. 역분개 시 확보 복원 및 유효 검수 사용량 복원, 주문 진행상태 재계산이 필요하다. 실제 고객 반품은 원확정상세 참조 및 반품입고(RETURN_QC)로 처리하고 원주문 출고 실적을 자동 복원하지 않는다. 초기 학습에서는 후속 사용 없는 전체 역분개만 검증 후보로 둔다. 운영 전 부분 역분개를 원확정상세/원원장행/검수사용 행별로 연결하고 누적 정정한도·마감 정책을 구현해야 한다. 전체 역분개와 부분 역분개의 동일 사건 중복 처리 차단 방법은 별도 설계 게이트다. `STATUS='CONFIRMED'` 필터만으로 부분 정정 후 유효 출고량을 계산할 수 없다.

## 9. 샘플 데이터 — 단일 지시의 분할 반출

W1/O1/P1, 일반 보관 S1, 대기 S2, LOT 동일, 보유 100. OB001의 OL001 요청 80. C0 미할당, C1 S1 할당, C2 S2 피킹. 검수 필수, 불합격 없음.

| 단계 | S1 보유/할당 | S2 보유/할당 | C0 | C1 | C2 | 유효 출고 | 신규 가용 |
|---|---|---|---:|---:|---:|---:|---:|
| 지시 | 100/0 | 0/0 | 0 | 0 | 0 | 0 | 100 |
| 예약 80 | 100/0 | 0/0 | 80 | 0 | 0 | 0 | 20 |
| 할당 80 | 100/80 | 0/0 | 0 | 80 | 0 | 0 | 20 |
| 피킹 50 | 50/30 | 50/50 | 0 | 30 | 50 | 0 | 20 |
| 검수 50 | 50/30 | 50/50 | 0 | 30 | 50 | 0 | 20 |
| 1차 반출 30 | 50/30 | 20/20 | 0 | 30 | 20 | 30 | 20 |
| 추가 피킹 30 | 20/0 | 50/50 | 0 | 0 | 50 | 30 | 20 |
| 추가 검수 30 | 20/0 | 50/50 | 0 | 0 | 50 | 30 | 20 |
| 최종 반출 50 | 20/0 | 0/0 | 0 | 0 | 0 | 80 | 20 |

| SHIPMENT_ID | OUTBOUND_ID | EVENT_ID |
|---|---|---|
| SH1 | OB001 | E2 |
| SH2 | OB001 | E4 |

| SHIPMENT_ID | SEQ_NO | OUTBOUND_ID | OUTBOUND_LINE_ID | COMMITMENT_ID | SLICE_ID | SHIP_QTY |
|---|---:|---|---|---|---|---:|
| SH1 | 1 | OB001 | OL001 | C2 | S2 | 30 |
| SH2 | 1 | OB001 | OL001 | C2 | S2 | 50 |

| CHECK_ID | COMMITMENT_ID | PASS_QTY | FAIL_QTY |
|---|---|---:|---:|
| Q1 | C2 | 50 | 0 |
| Q2 | C2 | 30 | 0 |

| SHIPMENT_ID | SEQ_NO | CHECK_ID | COMMITMENT_ID | USE_QTY |
|---|---:|---|---|---:|
| SH1 | 1 | Q1 | C2 | 30 |
| SH2 | 1 | Q1 | C2 | 20 |
| SH2 | 1 | Q2 | C2 | 30 |

| EVENT_ID | 유형 | LEG_NO | SLICE_ID | COMMITMENT_ID | QTY_DELTA |
|---|---|---:|---|---|---:|
| E1 | PICK | 1 | S1 | C1 | -50 |
| E1 | PICK | 2 | S2 | C2 | +50 |
| E2 | SHIP | 1 | S2 | C2 | -30 |
| E3 | PICK | 1 | S1 | C1 | -30 |
| E3 | PICK | 2 | S2 | C2 | +30 |
| E4 | SHIP | 1 | S2 | C2 | -50 |

기초 보유 100 + 이후 원장 순증감 -80 = 최종 보유 20. 지시 80 = 유효 출고 80 + 취소 0 + 미처리 0. Q1 50, Q2 30 전량 소진. 보유 및 할당의 원본/캐시를 각각 대사한다. 예약/할당/검수 자체는 보유 수불을 생성하지 않는다.

## 10. 조회와 상태 관리

```sql
SELECT SHIPMENT_ID, EVENT_ID, CONFIRMED_AT, STATUS
  FROM SHIPMENT
 WHERE OUTBOUND_ID = :OUTBOUND_ID
 ORDER BY CONFIRMED_AT, SHIPMENT_ID;
```

최초 지시량, 유효 출고량, 유효 취소량, 미처리량, 전체 확보량, 미할당, 피킹 전/후, 유효 검수 미사용량을 별도 계산한다. 단일 상태는 진행 요약으로만 사용한다. 예: REQUESTED, IN_PROGRESS, PARTIALLY_SHIPPED, COMPLETED, CANCELLED. 완료는 모든 상세의 미처리량=0, 전량 취소이면 CANCELLED로 구분하는 안이다. 부분 반출 후 추가 피킹·검수는 동시에 발생할 수 있으므로 단일 STATUS로 실행 가능 여부를 결정하지 않는다. 미복귀 작업은 주문 처리완료와 별도 진행상태로 추적한다. 상태 캐시는 동일 트랜잭션에서 갱신하고 대사한다.

## 11. 검증 및 인수 조건

| ID | 테스트 | 기대 결과 |
|---|---|---|
| O14-01 | 한 지시 2회 분할확정 | 동일 지시 1:N, 총 80 |
| O14-02 | 존재하지 않는 지시로 확정 | FK 거절 |
| O14-03 | 확정 헤더 OB1, 상세 OL(OB2) | 복합 FK 거절 |
| O14-04 | 지시가 다른 확보 또는 구획 혼입 | 복합 FK 거절 |
| O14-05 | 다른 확보의 검수 사용 | 복합 FK 거절 |
| O14-06 | 다품목 단일 지시 확정 | SHIPMENT 1, EVENT 1, 원장 N, 상품별 일치 |
| O14-07 | 피킹 50의 검수합격 40, 출고 50 | 서비스 거절 |
| O14-08 | 검수 50을 30+20 소진 후 1 추가 | 서비스 거절 |
| O14-09 | 동일 확보에 피킹지시 중복/동시 | 작업 잔량 한도 적용 |
| O14-10 | 출고 30 중복 요청 | 같은 키는 결과 재사용, 다른 내용은 거절 |
| O14-11 | 출고와 취소 동시 경합 | 동일 수량 이중 소진 방지 |
| O14-12 | 미예약 주문 취소 | 확보 이력 없이도 취소 증빙 보존 |
| O14-13 | 피킹 후 취소/복귀 | 복귀 전 신규 가용 증가 없음 |
| O14-14 | 부족 5 신고 및 승인 조정 | 승인 전 보유 불변, 승인 후 원장 -5/보류 해제 |
| O14-15 | 오류 주입 후 롤백 | 전표·검수·원장·현재고·확보 함께 원복 |
| O14-16 | 오확정 역분개 vs 실제 반품 | 원사건/주문/실물 귀속 구분 |
| O14-17 | 서로 다른 지시 합배송 | 확정 전표는 분리, 배송 묶음 후속 설계 |
| O14-18 | 대용량 동시 처리 | 실제 Oracle 19c 부하 측정 및 대사 |

이번에 수행한 검증은 샘플 수량과 관계 핵심의 SQLite 축소 모형 검사에 한정한다. 결과 및 재현 소스는 `PRJ-001-Outbound-v1.4-Check.md`, `verify_outbound_v14.py` 참고. 전체 운영 DDL이나 Oracle 19c·Rails 8 구현/부하 테스트를 완료한 것이 아니다.

## 12. 승인 요청 및 후속 반영

| 결정번호 | 승인 요청 사항 | 상태 |
|---|---|---|
| O14-D01 | 확정은 단일 지시 필수, 분할확정 허용, 합배송 별도 | 제안 |
| O14-D02 | SHIPMENT_LINE.OUTBOUND_ID 및 복합 FK로 지시·확보·검수 일치 | 제안 |
| O14-D03 | A8 참조 전환, SHIPMENT.EVENT_ID 필수 UK 유지 | 엔진 아키텍처 채택, 업무 매핑 제안 |
| O14-D04 | 주문취소 증빙 모델/캐시, 미복귀 추적 | 별도 결정 필요 |
| O14-D05 | 잠금 규약, 검수/정정/마감의 상세 계약 | 별도 검증 필요 |

승인 후 반출 원본 카드·ERD-005 파생 통합 모델·공통작업·DB-001 A8 외부 업무 참조를 함께 개정한다. 승인 전 기존 문서는 덮어쓰지 않는다. 로컬 저장: `docs/25-model/PRJ-001-Outbound-v1.4-Proposal.md` 및 같은 폴더의 SVG. 검증 결과 및 재현 스크립트는 `docs/50-results/`. 기존 V1.3은 비교 근거로 보존한다.
