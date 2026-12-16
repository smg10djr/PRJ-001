---
project: PRJ-001
status: proposed
version: "2.3"
date: 2026-12-15
scope: inventory-engine-simplification
tags: [PRJ-001, WMS, ERD, inventory, design-review]
---
# PRJ-001 공통 재고 엔진 V2.3 — 재고구획·현재고 통합 및 7~8개 테이블 검토

기준: [[PRJ-001-Inventory-Engine-v2.0]], [[PRJ-001-Integrated-ERD-v1.0]], [[PRJ-001-Common-Warehouse-Task-Design-v1.0]], 반입 V1.2 승인본, 반출 V1.3 수정안 및 대화에서 제안한 V2.1/V2.2. 이 문서는 비교·승인 후보이며 기존 설계서나 승인 사항을 대체하지 않는다. Oracle 19c + Rails 8, 현재고 목표 500만 구획, 일 수불 목표 100만 원장행을 전제로 한다.

## 1. 결론과 설계 선택

- STOCK_SLICE와 STOCK_BALANCE의 통합은 세 가지 통합 후보 중 위험도가 가장 낮다. 구획 생성과 동시에 잔고를 만들고 PK가 동일한 필수 1:1 관계이기 때문이다. 두 속성군은 논리적으로 구별하되 한 행에 저장한다.
- 기본 물리명은 STOCK_SLICE, PK는 기존 SLICE_ID로 유지한다. ON_HAND_QTY, ALLOCATED_QTY, UPDATED_AT을 추가한다. STOCK_BALANCE는 조회 VIEW로 필요시 제공한다.
- 8개 모델을 우선 구현 후보로 삼는다: 구획·현재고, 예약·할당은 통합하고 물리 수불원장은 유지한다. 7개 모델은 이벤트·수불 통합까지 검증한 이후 선택한다.
- 기존 V2.0의 10개와 비교하면 8개는 20%, 7개는 30% 테이블 수 감소다. 개발시간·성능·저장량의 동일 비율 감소를 뜻하지 않는다. 주문 취소·미복귀·승인 등 외부 업무 모델은 별도이며 전체 WMS 테이블 개수가 아니다.

| V2.0 | 8개 후보 A | 7개 후보 B |
|---|---|---|
| STOCK_SLICE | STOCK_SLICE (통합) | STOCK_SLICE (통합) |
| STOCK_BALANCE | V_STOCK_BALANCE (선택) | V_STOCK_BALANCE (선택) |
| WORK_EVENT | WORK_EVENT (사건 헤더) | WORK_EVENT (단일 이동 사건) |
| STOCK_LEDGER | STOCK_LEDGER | V_STOCK_LEDGER |
| RESERVATION | STOCK_COMMITMENT | STOCK_COMMITMENT |
| ALLOCATION | STOCK_COMMITMENT | STOCK_COMMITMENT |
| RESERVATION_TXN | STOCK_COMMITMENT_TXN | STOCK_COMMITMENT_TXN |
| STOCK_AVAIL_CTRL | 유지 | 유지 |
| STOCK_HOLD | 유지 | 유지 |
| COMMAND_RECEIPT | 유지 | 유지 |
| 물리 테이블 수 | 8 | 7 |

안전한 단계별 순서는 먼저 구획·잔고만 합친 9개 → 확보 모델 합친 8개 A → 이동 사건 모델 합친 7개 B. 대화의 V2.2(8개, 이벤트/확보 통합)에서 구획·잔고만 합쳐도 7개 B가 된다. A는 V2.2의 다른 8개 대안임에 주의한다.

## 2. Grain 및 함수 종속

K=(WAREHOUSE_ID, OWNER_ID, PRODUCT_ID). 업무키=(K, LOCATION_ID, LOT_ID, STOCK_STATUS).

```text
기존 STOCK_SLICE: SLICE_ID → K, LOCATION_ID, LOT_ID, STOCK_STATUS
기존 STOCK_BALANCE: SLICE_ID → ON_HAND_QTY, ALLOCATED_QTY, UPDATED_AT
통합: SLICE_ID → 식별 조건 + 해당 구획의 현재 수량
```

양쪽 관리 단위는 동일한 재고구획 한 건이다. 비키 속성 간 별도 함수 종속이 없다면 통합으로 새로운 부분·이행 종속이 생기지 않는다. WAREHOUSE_ID는 LOCATION_ID가 전역 유일하고 센터를 결정한다는 전제에서 의도적으로 중복 저장한 값이므로 별도 검증 대상이다(복합 FK로 센터 일치 강제). LOT의 상품 일치도 복합 FK로 검증한다. 기간별 잔고나 한 구획에 여러 잔고 버전이 필요하다면 별도 테이블이 필요하다.

### Odoo 참고

Odoo 19.0 stock.quant는 상품, 위치, LOT, 패키지, 소유자 등의 식별 속성과 quantity, reserved_quantity를 같은 모델에 둔다. 이는 통합 구조의 실례이며 PRJ-001과 동일한 재고 정책·DB 성능을 증명하지는 않는다.

## 3. 통합 STOCK_SLICE 속성

| 속성 | 제약 | 의미 |
|---|---|---|
| SLICE_ID | PK | 영구 구획 ID |
| WAREHOUSE_ID, OWNER_ID, PRODUCT_ID | NOT NULL, FK | 관리범위 K |
| LOCATION_ID | NOT NULL, FK | 위치 |
| LOT_ID | 조건부 FK | LOT 미관리 시 NULL |
| STOCK_STATUS | NOT NULL | AVAILABLE / DAMAGED / QUARANTINE 등 |
| ON_HAND_QTY | NOT NULL, >=0 | 확정 보유 |
| ALLOCATED_QTY | NOT NULL, 0~보유 | 피킹 전후 구획 점유 |
| CREATED_AT | NOT NULL | 구획 생성 |
| UPDATED_AT | NOT NULL | 수량 갱신 |

한 행은 동일한 구획의 현재 수량이다. 식별 조건은 생성 후 수정하지 않는다. 정상 100개 중 5개 파손은 정상 구획 -5, 불량 구획 +5다. 위치·LOT·화주도 임의 UPDATE 금지. 0 수량은 기존 원장·검수·작업 FK 때문에 삭제하거나 SLICE_ID를 재사용하지 않는다. 과거 재고는 원장과 마감 기준점으로 조회한다. 기초/반입/반출/기말 집계, 개별 주문번호, 미할당 예약은 여기에 넣지 않는다.

```sql
-- Oracle 19c 설계 초안. 기존 기준정보 DDL과 FK를 대조한 후 실행한다.
CREATE TABLE STOCK_SLICE (
    SLICE_ID       NUMBER(19) NOT NULL,
    WAREHOUSE_ID   NUMBER(19) NOT NULL,
    OWNER_ID       NUMBER(19) NOT NULL,
    PRODUCT_ID     NUMBER(19) NOT NULL,
    LOCATION_ID    NUMBER(19) NOT NULL,
    LOT_ID         NUMBER(19),
    STOCK_STATUS   VARCHAR2(20 CHAR) NOT NULL,
    ON_HAND_QTY    NUMBER(18,3) DEFAULT 0 NOT NULL,
    ALLOCATED_QTY  NUMBER(18,3) DEFAULT 0 NOT NULL,
    CREATED_AT     TIMESTAMP(6) DEFAULT SYSTIMESTAMP NOT NULL,
    UPDATED_AT     TIMESTAMP(6) DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT PK_STOCK_SLICE PRIMARY KEY (SLICE_ID),
    CONSTRAINT UK_STOCK_SLICE_01 UNIQUE
      (WAREHOUSE_ID, OWNER_ID, PRODUCT_ID, LOCATION_ID, LOT_ID, STOCK_STATUS),
    CONSTRAINT CK_STOCK_SLICE_01 CHECK
      (ON_HAND_QTY >= 0 AND ALLOCATED_QTY >= 0 AND ALLOCATED_QTY <= ON_HAND_QTY),
    CONSTRAINT FK_STOCK_SLICE_CTRL FOREIGN KEY
      (WAREHOUSE_ID, OWNER_ID, PRODUCT_ID)
      REFERENCES STOCK_AVAIL_CTRL (WAREHOUSE_ID, OWNER_ID, PRODUCT_ID)
);

CREATE OR REPLACE VIEW V_STOCK_BALANCE AS
SELECT SLICE_ID, ON_HAND_QTY, ALLOCATED_QTY, UPDATED_AT
FROM STOCK_SLICE;
```

추가 FK: K의 기준정보, (LOCATION_ID, WAREHOUSE_ID) → LOCATION, (LOT_ID, PRODUCT_ID) → LOT. 부모 UK 필요. (SLICE_ID,K) UK는 확보·원장 복합 FK가 필요할 때 추가한다. Oracle의 부분 NULL 복합 UK는 나머지 동일 비NULL 값의 중복을 제한한다. LOT 필수 여부는 상품 정책을 검증한다. 뷰는 읽기 호환 용도이고 FK/잠금 대상은 물리 STOCK_SLICE이다. 업무 서비스 외부의 직접 수량 UPDATE를 차단하는 권한/코드 정책이 필요하다.

## 4. 조회와 갱신 비교

```sql
-- 기존
SELECT S.SLICE_ID, S.LOCATION_ID, S.LOT_ID, B.ON_HAND_QTY, B.ALLOCATED_QTY
FROM STOCK_SLICE S JOIN STOCK_BALANCE B ON B.SLICE_ID = S.SLICE_ID
WHERE S.WAREHOUSE_ID = :W AND S.OWNER_ID = :O AND S.PRODUCT_ID = :P;

-- 통합
SELECT SLICE_ID, LOCATION_ID, LOT_ID, ON_HAND_QTY, ALLOCATED_QTY
FROM STOCK_SLICE
WHERE WAREHOUSE_ID = :W AND OWNER_ID = :O AND PRODUCT_ID = :P;
```

구획 500만 개라면 기존 두 테이블의 행 합계는 1,000만, 통합은 500만이다(1:1, 동일 시점 기준). 저장공간 50% 감소를 뜻하지 않는다. 기존 구획의 단건 반입/출고는 잔고 UPDATE 1회, 통합도 UPDATE 1회다. 이동은 양쪽 모두 2행 UPDATE. 신규 구획은 2행 INSERT 대신 1행이다. UK의 선두 K를 활용하되 실행계획과 조회 패턴 확인 전 인덱스를 중복 생성하지 않는다. 보유·할당 컬럼에 불필요한 인덱스를 추가하지 않는다.

분리안은 좁은 잔고 행, 독립적 보관 정책, 별도 권한 관리에 유리할 가능성이 있다. 통합안은 PK 조인·신규 생성·누락 잔고 대사를 줄인다. Oracle의 행 잠금은 읽기 일반 SELECT를 막는다는 뜻이 아니다. 실제 경합/redo/undo/블록 수/인덱스 비용은 측정해야 한다.

## 5. 8개 후보 A ERD (물리 원장 유지)

```mermaid
erDiagram
    STOCK_AVAIL_CTRL ||..o{ STOCK_SLICE : 범위
    STOCK_AVAIL_CTRL ||..o{ STOCK_COMMITMENT : 범위
    OUTBOUND_LINE ||..o{ STOCK_COMMITMENT : 확보
    STOCK_SLICE o|..o{ STOCK_COMMITMENT : 구획
    STOCK_SLICE ||..o{ STOCK_HOLD : 보류
    COMMAND_RECEIPT ||..o{ WORK_EVENT : 사건
    WORK_EVENT ||--|{ STOCK_LEDGER : 수불
    STOCK_SLICE ||..o{ STOCK_LEDGER : 변동
    STOCK_COMMITMENT o|..o{ STOCK_LEDGER : 귀속
    STOCK_COMMITMENT ||..o{ STOCK_COMMITMENT_TXN : 이력
    COMMAND_RECEIPT ||..o{ STOCK_COMMITMENT_TXN : 요청
    WORK_EVENT o|..o{ STOCK_COMMITMENT_TXN : 수불연계
```

그림의 WORK_EVENT는 재고변동 사건만 표현한다. 순수 예약·할당·보류 해제 명령은 원장 없이 별도 명령·이력/보류에 기록할 수 있다. 비수불 사건을 WORK_EVENT에 저장할 정책이면 사건→원장은 0..N으로 바뀐다. OUTBOUND_LINE은 엔진 외부 업무 엔터티다.

## 6. 7개 후보 B ERD (이동 사건 통합)

```mermaid
erDiagram
    STOCK_AVAIL_CTRL ||..o{ STOCK_SLICE : 범위
    STOCK_AVAIL_CTRL ||..o{ STOCK_COMMITMENT : 범위
    OUTBOUND_LINE ||..o{ STOCK_COMMITMENT : 주문별확보
    STOCK_SLICE o|..o{ STOCK_COMMITMENT : 구획지정
    STOCK_SLICE ||..o{ STOCK_HOLD : 보류
    COMMAND_RECEIPT ||..o{ WORK_EVENT : 이동사건
    STOCK_SLICE o|..o{ WORK_EVENT : 출발구획
    STOCK_SLICE o|..o{ WORK_EVENT : 도착구획
    STOCK_COMMITMENT o|..o{ WORK_EVENT : 출발확보
    STOCK_COMMITMENT o|..o{ WORK_EVENT : 도착확보
    STOCK_COMMITMENT ||..o{ STOCK_COMMITMENT_TXN : 확보증감
    COMMAND_RECEIPT ||..o{ STOCK_COMMITMENT_TXN : 요청
    WORK_EVENT o|..o{ STOCK_COMMITMENT_TXN : 수불연계
```

| 테이블 | 한 행 | 핵심 키 |
|---|---|---|
| STOCK_SLICE | 한 구획의 식별 조건과 현재 수량 | SLICE_ID PK, 업무 UK |
| WORK_EVENT | 한 출발·도착 쌍의 실제 수량 이동 | EVENT_ID PK, (SOURCE_SYSTEM,SOURCE_KEY) UK |
| STOCK_COMMITMENT | 주문상세·구획별 확보잔량 | COMMITMENT_ID PK, (OUTBOUND_LINE_ID,SLICE_ID) UK |
| STOCK_COMMITMENT_TXN | 한 확보행의 증감 | TXN_ID PK, (COMMAND_ID,SEQ_NO) UK |
| STOCK_AVAIL_CTRL | K 단위 동시성·미할당량 | K 복합 PK |
| STOCK_HOLD | 구획별 보류 사유·수량·해제 근거 | HOLD_ID PK |
| COMMAND_RECEIPT | 요청 접수·멱등·처리결과 | COMMAND_ID PK, (SOURCE_SYSTEM,REQUEST_KEY) UK |

WORK_EVENT에 FROM_SLICE_ID, TO_SLICE_ID, MOVEMENT_QTY(양수), FROM_COMMITMENT_ID, TO_COMMITMENT_ID, COMMAND_ID, EFFECTIVE_DATE, POSTED_AT, 원사건 참조 및 업무 근거를 둔다. 적어도 한 구획 필수, 두 구획이 동일하면 거절. 일반 이동은 동일 상품·화주·LOT 및 허용 센터 조건을 검사한다. 부호수불은 출발 -/도착 +로 파생한다.

```sql
CREATE OR REPLACE VIEW V_STOCK_LEDGER AS
SELECT EVENT_ID, 1 LEG_NO, FROM_SLICE_ID SLICE_ID,
       FROM_COMMITMENT_ID COMMITMENT_ID, -MOVEMENT_QTY QTY_DELTA,
       EVENT_TYPE, EFFECTIVE_DATE, POSTED_AT
FROM WORK_EVENT WHERE FROM_SLICE_ID IS NOT NULL
UNION ALL
SELECT EVENT_ID, 2 LEG_NO, TO_SLICE_ID SLICE_ID,
       TO_COMMITMENT_ID COMMITMENT_ID, MOVEMENT_QTY QTY_DELTA,
       EVENT_TYPE, EFFECTIVE_DATE, POSTED_AT
FROM WORK_EVENT WHERE TO_SLICE_ID IS NOT NULL;
```

7개안은 단일 이동 사건으로 Grain이 달라진다. 기존 SHIPMENT.EVENT_ID 필수 UK(전표 하나당 사건 하나)를 그대로 둘 수 없다. 확정상세를 사건 단위로 분할하거나 상세-사건 연결을 설계하고 전표/COMMAND_ID로 묶는다. 반입 상세 단일 인수 사건과 CUSTODY_MOVEMENT의 기존 관계를 유지한다. 정정 시 전체 역분개 및 부분 누적 한도를 별도로 검증하며 실제 반품은 신규 반입이다. 구획별 조회는 출발/도착 인덱스 두 접근 경로가 필요하고 일/월 집계·ERP 생산/원가의 다중 수량 사건을 추가 검증해야 한다. 순수 보류해제에 가짜 수량 0 사건을 만들지 말고 해제 COMMAND_ID 등 근거 연결을 수정한다.

## 7. STOCK_COMMITMENT와 수량 계약

한 행은 주문상세·구획별 확보잔량이다. UNALLOCATED이면 SLICE_ID NULL, ALLOCATED/PICKED이면 NOT NULL. 위치 유형과 단계 일치 필수. 동일 주문·구획의 행은 재사용할 수 있지만 구획·주문·단계의 의미를 바꾸거나 0행을 삭제하지 않는다. 한 구획에서 여러 단계를 허용하는 정책이라면 UK부터 다시 검토한다. 주문과 K, 구획과 K의 복합 FK로 교차 상품·화주 오류를 차단한다. 주문별 한도는 OUTBOUND_LINE을 잠그고 검사한다. 기존 예약 한 행에 있던 출고·취소 누계는 유효 확정/취소 이력 또는 주문상세 캐시로 옮겨야 한다. 미예약 주문 취소도 기록해야 하므로 확보증감 이력만으로 주문 취소를 대체하지 않는다.

```text
주문 확보잔량 = Σ 모든 단계 OPEN_QTY
미할당 = Σ UNALLOCATED OPEN_QTY (K 단위)
구획 점유 = Σ ALLOCATED/PICKED OPEN_QTY (SLICE_ID 단위)
구획 여유 = ON_HAND_QTY - ALLOCATED_QTY - 유효 HOLD_QTY
신규 가용 원값 = 할당 허용 위치 & AVAILABLE 구획 여유 합계 - K 미할당
신규 예약 허용량 = max(0, 신규 가용 원값)
주문 확보잔량 + 유효 출고 + 취소 <= 최초 요청수량
```

구획 점유와 유효 보류는 중복 금지. 미할당량을 구획별 수량에 중복 배분하지 않는다. 가용 원값이 음수라면 약속 부족 경보를 보존한다. 피킹 후 다른 주문은 출고대기장에 신규 할당 불가. 지정 LOT 주문은 전체 가용과 조건구획 여유를 동시에 확인하고 즉시 할당하는 기존 정책을 유지한다.

## 8. 샘플: 노트북 100개, 고객 A 80개 확보

동일 센터·화주·상품·LOT. S1 입고장, S2 일반 보관장, S3 출고대기장. 입고·출고대기장은 신규 할당 불가. 처음 100개 인수 후 전량 적치, 예약 80, 전량 할당, 50 피킹, 30 출고, 자유수량 5 보류, 피킹 잔여 20 취소 및 복귀. 취소 시 점유 즉시 해제 후 별도 복귀작업을 유지하는 반출 V1.3 정책 후보로 검산한다.

| 사건 | 입고장 보유/점유 | 보관장 보유/점유 | 출고장 보유/점유 | 미할당 | 보류 | 총보유 | 신규가용 |
|---|---|---|---|---:|---:|---:|---:|
| 인수 100 | 100/0 | 0/0 | 0/0 | 0 | 0 | 100 | 0 |
| 적치 100 | 0/0 | 100/0 | 0/0 | 0 | 0 | 100 | 100 |
| 예약 80 | 0/0 | 100/0 | 0/0 | 80 | 0 | 100 | 20 |
| 할당 80 | 0/0 | 100/80 | 0/0 | 0 | 0 | 100 | 20 |
| 피킹 50 | 0/0 | 50/30 | 50/50 | 0 | 0 | 100 | 20 |
| 출고 30 | 0/0 | 50/30 | 20/20 | 0 | 0 | 70 | 20 |
| 보류 5 | 0/0 | 50/30 | 20/20 | 0 | 5 | 70 | 15 |
| 피킹 잔여 20 취소 | 0/0 | 50/30 | 20/0 | 0 | 5 | 70 | 15 |
| 복귀 20 | 0/0 | 70/30 | 0/0 | 0 | 5 | 70 | 35 |

취소 직후 출고장에는 주문 점유가 없는 미복귀 20이 있다. RETURN_TASK 또는 검증된 공통 작업의 미복귀 잔량과 대응해야 하며 복귀 전까지 타 주문의 신규 가용에 포함하지 않는다. 복귀 시 확보량은 증가하지 않는다. 최종 주문 80 = 출고 30 + 취소 20 + 확보 30. 최종 재고 70 = 인수 100 - 출고 30. 보관장 가용 70-30-5=35.

## 9. 동시성과 피킹 처리 계약

전역 잠금 순서 후보: 명령 접수 → 필요 시 마감 게이트 → K 오름차순 제어행 → 주문/업무 행(정해진 타입·ID 순서) → 구획 ID순 통합 행 → 확보 ID순 → 작업·검수·보류 관련 행. 기존 잠금 규약과 차이가 있으므로 모든 명령과 배치의 lock graph를 승인 전에 확정한다. K 행은 선등록하고 누락 시 오류 처리. 여러 K 잠금 필요 시 전체 집합 먼저 정렬한다. 잠금 이후 수량 재조회; 잠금 집합 변경 시 전체 롤백·재시작한다.

```sql
-- 이미 K와 관련 주문/구획/확보 행을 표준 순서로 잠그고,
-- 해당 주문의 출발 확보량 >= :Q, 작업/검수/위치/보류를 검사한 뒤 실행
UPDATE STOCK_SLICE
   SET ON_HAND_QTY = ON_HAND_QTY - :Q,
       ALLOCATED_QTY = ALLOCATED_QTY - :Q,
       UPDATED_AT = SYSTIMESTAMP
 WHERE SLICE_ID = :FROM_ID
   AND :Q > 0 AND ON_HAND_QTY >= :Q AND ALLOCATED_QTY >= :Q;
-- 영향행 1건 필수
UPDATE STOCK_SLICE
   SET ON_HAND_QTY = ON_HAND_QTY + :Q,
       ALLOCATED_QTY = ALLOCATED_QTY + :Q,
       UPDATED_AT = SYSTIMESTAMP
 WHERE SLICE_ID = :TO_ID;
-- 영향행 1건 필수. 출발/도착 다름, 양수 및 구획/주문 검증 선행.
```

동일 트랜잭션에서 출발 확보 -Q, 도착 확보 +Q, 이력 두 행, 사건 및 원장(A) 또는 사건(B), 작업 완료량, 명령 결과를 반영한다. 실패 시 전체 롤백. 원장/확보 이력과 집계는 별도 커밋하지 않는다. 주문별 점유 확인 없는 잔고 UPDATE만으로는 타 주문 재고를 보호할 수 없다.

## 10. 더 줄이지 않을 대상

| 엔터티 | 유지 이유 |
|---|---|
| STOCK_AVAIL_CTRL | 구획 없는 예약까지 포함한 K 단위 안정적인 잠금 대상. 수량 저장 여부만 선택 가능 |
| STOCK_HOLD | 보류 사유/조사/해제의 생명주기, 주문 없는 보류와 증빙 |
| COMMAND_RECEIPT | 수불 없는 명령 및 다중 사건, 재전송 멱등성 |
| STOCK_COMMITMENT_TXN | 예약·할당·피킹 귀속의 증감 및 복구 근거 |

STOCK_HOLD의 부분해제·변경 이력은 원본 수량 보존과 명령/해제 이력 설계가 필요하다. 테이블 수 절감을 이유로 보류 수량만 덮어쓰지 않는다. 보류와 확보를 유형 하나로 섞으면 주문 없는 보류와 주문별 한도/검수 제약이 복잡해진다. 6개 목표는 권장하지 않는다.

## 11. 인수 시험과 승인 조건

| ID | 테스트 | 기대 결과 |
|---|---|---|
| T01 | NULL LOT 동일 구획 동시 생성 | 구획 1행, 중복 요청/별도 반입을 구별 |
| T02 | 100 재고에서 80/80 동시 예약 | 전량 정책이면 하나만 성공, 부분이면 합계 <=100 |
| T03 | 주문 A/B 동일 구획 점유 | A 출고로 B 점유 감소 금지 |
| T04 | 피킹 이후 대기장 재할당 | 거절, 주문 귀속 유지 |
| T05 | 보류와 할당 경합 | 중복 점유 금지 |
| T06 | 부분 출고 30, 잔량 20 취소/복귀 | 샘플 수량 일치 |
| T07 | 미예약 주문 취소 | 확보 0이라도 취소 이력 보존 |
| T08 | 같은 요청 재전송·내용 변경 | 기존 결과/충돌 처리 |
| T09 | 출발 감소 직후 예외 | 잔고·확보·이력 모두 원복 |
| T10 | 전량 소진 후 재입고 | 기존 SLICE_ID와 과거 FK 유지 |
| T11 | 원장 대사 및 이력 대사 | 정상 0건, 오류 주입 탐지 |
| T12 | 다품목 합배송 및 분할/부분 역분개 | 증빙-사건-확보 추적 및 누적 한도 보존 |
| T13 | 월마감과 소급 정정 경합 | 승인된 마감 정책 적용, 원본 보존 |
| T14 | 500만 구획/일 100만 leg 조건 부하 | A/B의 TPS, p95/p99, logical reads, redo/undo, lock wait, 저장공간 및 조회·집계 비교 |
| T15 | LOT/SN/인수 원천 FIFO | 필요한 식별 차원과 계보를 보존; 범위 미확정 시 보장하지 않음 |

A/B 데이터는 동일 업무 사건 수·조회 조건·분포·동시성으로 생성한다. 이동 하나는 원장 두 leg로 환산하여 비교한다. 인기 K, 대기장 경합, 대량 조회/집계, 월마감, 0구획 누적을 포함한다. Oracle 19c 어댑터/라이선스/실행계획/실제 부하 확인 전 우열 수치를 단정하지 않는다.

## 12. 결정 후보 및 상태

- D23-01: STOCK_SLICE/BALANCE 통합 — 우선 채택 권장, 승인 전.
- D23-02: STOCK_COMMITMENT 통합 — 주문취소와 복귀, 검수 참조, 주문별 한도 및 대사 계약 완성 후 승인.
- D23-03: WORK_EVENT/LEDGER 통합 — 사건 단위와 SHIPMENT 연계 수정 및 조회·정정 검증 후 결정.
- D23-04: STOCK_AVAIL_CTRL는 유지, 미할당 집계 저장 여부는 성능 실험으로 결정.
- D23-05: 8개 A 구현 후보, 7개 B 최적화 후보. 기존 승인 문서 및 실제 DB를 변경하지 않는다.

이 문서는 설계 초안이며 Oracle DDL 실행, Rails 구현, 동시성 및 성능 실측은 수행하지 않았다. ERP 생산·원가·재고 원천 추적 및 월마감 정책은 별도 검토 대상이다.

## 참고자료

- Odoo 19.0 stock.quant: https://github.com/odoo/odoo/blob/19.0/addons/stock/models/stock_quant.py
- Oracle 19c Data Integrity: https://docs.oracle.com/en/database/oracle/oracle-database/19/cncpt/data-integrity.html
- Oracle 19c Data Concurrency and Consistency: https://docs.oracle.com/en/database/oracle/oracle-database/19/cncpt/data-concurrency-and-consistency.html

샘플 검산 기록: Python 단순 산술 assert로 §8의 9개 상태의 총보유, 가용, 구획 한도 및 최종 주문합계를 확인했다. 데이터베이스나 엔진을 실행한 결과가 아니다.
