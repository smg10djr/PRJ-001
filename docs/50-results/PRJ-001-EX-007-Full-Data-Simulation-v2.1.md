---
project: PRJ-001
id: PRJ-001-EX-007
version: "2.1"
status: study-answer
engine: A8-v2.4
---

# EX-007 V2.1 반입~반출 전체 데이터 정답 및 변경 이력 — A8 V2.4

기준: [[PRJ-001-Integrated-ERD-v2.1]], [[ADR-INV-002-A8-v2.4]], [[PRJ-001-EX-007-Change-Log-v2.1]]. 기존 20단계와 동일한 시나리오. 반입 V1.2 및 A8은 채택 기준, 반출 V1.4와 공통 작업은 제안 적용. 최근 질의에서 검수 FK 및 인수 전 실물이동 제거는 승인되지 않았으므로 유지한다.

표는 학습용 핵심 컬럼의 데이터이며 운영 INSERT문이 아니다. 기호 ID, 가상 업무일자, 시각·해시·사용자 마스터 등 비수량 속성 일부 생략. 상태코드·이벤트 유형의 세부 표준은 후보. CMD는 엔진 처리 요청만 기록한다. 기존 E01~E07은 유지하고 E08(예약), E09(할당), E10(보류), E11(해제)을 추가한다. ID는 발생 순서가 아니며 업무 단계로 정렬한다. 모든 확보 이력은 EVENT_ID 필수, SEQ_NO는 이벤트 내 순번이다. 보류는 전량 해제만 지원하며 기존 등록/해제 명령 FK는 호환용으로 유지한다. WORK_EVENT의 HOLD_ID/HOLD_QTY_DELTA는 보류·해제에서만 사용한다. 명령 결과는 실제 마지막에 UPDATE하고 커밋한다. 아래 변경 행은 동일 커밋의 논리 결과이며 실제 DML 순서가 아니다. 미인수, 미사용검수, 가용, 출고누계는 계산값이다. 기록하지 않은 행은 이전 단계와 동일하다.

## 1. 단계별 전체 수량 정답

S1=입고장, S2=보관장, S3=출고장. C0=미할당, C1=보관장 할당, C2=피킹. 모든 수량은 EA.

### 보유·확보·가용

| 단계 | 업무 | 미인수 | S1 보유 | S2 보유 | S3 보유 | 총보유 | C0 | C1 | C2 | 보류 | 가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 초기 데이터 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 1 | 반입예정 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 2 | 상품도착 100 | 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 3 | 반입검수 합격90 / 불합격10 | 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 4 | 반입확정 90 | 10 | 90 | 0 | 0 | 90 | 0 | 0 | 0 | 0 | 0 |
| 5 | 미인수 불량 10 반송 | 0 | 90 | 0 | 0 | 90 | 0 | 0 | 0 | 0 | 0 |
| 6 | 적치지시 90 | 0 | 90 | 0 | 0 | 90 | 0 | 0 | 0 | 0 | 0 |
| 7 | 1차 적치 60 | 0 | 30 | 60 | 0 | 90 | 0 | 0 | 0 | 0 | 60 |
| 8 | 2차 적치 30 | 0 | 0 | 90 | 0 | 90 | 0 | 0 | 0 | 0 | 90 |
| 9 | 반출지시 80 | 0 | 0 | 90 | 0 | 90 | 0 | 0 | 0 | 0 | 90 |
| 10 | 재고예약 80 | 0 | 0 | 90 | 0 | 90 | 80 | 0 | 0 | 0 | 10 |
| 11 | 재고할당 80 | 0 | 0 | 90 | 0 | 90 | 0 | 80 | 0 | 0 | 10 |
| 12 | 피킹지시 80 | 0 | 0 | 90 | 0 | 90 | 0 | 80 | 0 | 0 | 10 |
| 13 | 1차 피킹 50 | 0 | 0 | 40 | 50 | 90 | 0 | 30 | 50 | 0 | 10 |
| 14 | 반출검수 50 합격 | 0 | 0 | 40 | 50 | 90 | 0 | 30 | 50 | 0 | 10 |
| 15 | 1차 반출확정 30 | 0 | 0 | 40 | 20 | 60 | 0 | 30 | 20 | 0 | 10 |
| 16 | 자유재고 5 보류 | 0 | 0 | 40 | 20 | 60 | 0 | 30 | 20 | 5 | 5 |
| 17 | 2차 피킹 30 | 0 | 0 | 10 | 50 | 60 | 0 | 0 | 50 | 5 | 5 |
| 18 | 추가 반출검수 30 합격 | 0 | 0 | 10 | 50 | 60 | 0 | 0 | 50 | 5 | 5 |
| 19 | 2차 반출확정 50 | 0 | 0 | 10 | 0 | 10 | 0 | 0 | 0 | 5 | 5 |
| 20 | 보류 5 해제 | 0 | 0 | 10 | 0 | 10 | 0 | 0 | 0 | 0 | 10 |

### 할당·검수·작업 진행

| 단계 | S1 할당 | S2 할당 | S3 할당 | 제어행 미할당 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 2 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 3 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 4 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 5 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 6 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 7 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 60 | 0 |
| 8 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 0 |
| 9 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 0 |
| 10 | 0 | 0 | 0 | 80 | 0 | 0 | 0 | 90 | 0 |
| 11 | 0 | 80 | 0 | 0 | 0 | 0 | 0 | 90 | 0 |
| 12 | 0 | 80 | 0 | 0 | 0 | 0 | 0 | 90 | 0 |
| 13 | 0 | 30 | 50 | 0 | 0 | 0 | 0 | 90 | 50 |
| 14 | 0 | 30 | 50 | 0 | 50 | 0 | 0 | 90 | 50 |
| 15 | 0 | 30 | 20 | 0 | 20 | 0 | 30 | 90 | 50 |
| 16 | 0 | 30 | 20 | 0 | 20 | 0 | 30 | 90 | 50 |
| 17 | 0 | 0 | 50 | 0 | 20 | 0 | 30 | 90 | 80 |
| 18 | 0 | 0 | 50 | 0 | 20 | 30 | 30 | 90 | 80 |
| 19 | 0 | 0 | 0 | 0 | 0 | 0 | 80 | 90 | 80 |
| 20 | 0 | 0 | 0 | 0 | 0 | 0 | 80 | 90 | 80 |

## 2. 업무별 INSERT / UPDATE 정답

### STEP 00. 초기 데이터

기준정보와 재고구획 3행, 가용제어행을 미리 생성한다. 입고장과 출고대기장은 신규 할당 불가.

**PARTY — INSERT (3행)**

| PARTY_ID | PARTY_CODE | NAME |
| --- | --- | --- |
| O1 | O1 | A사(화주) |
| V1 | V1 | 공급업체 |
| B1 | B1 | 고객 B |

**PRODUCT — INSERT (1행)**

| PRODUCT_ID | PRODUCT_CODE | BASE_UOM | NAME |
| --- | --- | --- | --- |
| P1 | NB01 | EA | 노트북 |

**WAREHOUSE — INSERT (1행)**

| WAREHOUSE_ID | WAREHOUSE_CODE |
| --- | --- |
| W1 | W1 |

**LOCATION — INSERT (3행)**

| LOCATION_ID | WAREHOUSE_ID | LOCATION_TYPE | ALLOCATABLE |
| --- | --- | --- | --- |
| RCV | W1 | RECEIVING | N |
| A01 | W1 | STORAGE | Y |
| STG | W1 | STAGING | N |

**LOT — INSERT (1행)**

| LOT_ID | PRODUCT_ID | LOT_NO |
| --- | --- | --- |
| L1 | P1 | LOT001 |

**STOCK_AVAIL_CTRL — INSERT (1행)**

| WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | UNALLOC_RESERVED_QTY |
| --- | --- | --- | --- |
| W1 | O1 | P1 | 0 |

**STOCK_SLICE — INSERT (3행)**

| SLICE_ID | WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | LOCATION_ID | LOT_ID | STOCK_STATUS | ON_HAND_QTY | ALLOCATED_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| S1 | W1 | O1 | P1 | RCV | L1 | AVAILABLE | 0 | 0 |
| S2 | W1 | O1 | P1 | A01 | L1 | AVAILABLE | 0 | 0 |
| S3 | W1 | O1 | P1 | STG | L1 | AVAILABLE | 0 | 0 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 0 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |



### STEP 01. 반입예정 100

계획만 등록한다. 확정재고·실물 불변.

**INBOUND_ORDER — INSERT (1행)**

| INBOUND_ID | WAREHOUSE_ID | OWNER_ID | SOURCE_PARTY_ID | DOC_NO | INBOUND_TYPE |
| --- | --- | --- | --- | --- | --- |
| IB1 | W1 | O1 | V1 | IB1 | PURCHASE |

**INBOUND_LINE — INSERT (1행)**

| INBOUND_LINE_ID | INBOUND_ID | LINE_NO | PRODUCT_ID | PLAN_BASE_QTY |
| --- | --- | --- | --- | --- |
| IL1 | IB1 | 1 | P1 | 100 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 0 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |



### STEP 02. 상품도착 100

미인수 실물만 100 증가. 확정재고는 0.

**ARRIVAL — INSERT (1행)**

| ARRIVAL_ID | WAREHOUSE_ID | DOCK_LOCATION_ID |
| --- | --- | --- |
| AR1 | W1 | RCV |

**ARRIVAL_LINE — INSERT (1행)**

| ARRIVAL_LINE_ID | ARRIVAL_ID | INBOUND_LINE_ID | LINE_NO | OWNER_ID | ACTUAL_PRODUCT_ID | LOT_ID | ARRIVED_BASE_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AL1 | AR1 | IL1 | 1 | O1 | P1 | L1 | 100 |

**CUSTODY_MOVEMENT — INSERT (1행)**

| CUSTODY_MOVE_ID | ARRIVAL_LINE_ID | FROM_LOCATION_ID | TO_LOCATION_ID | MOVE_TYPE | QTY | RECEIPT_LINE_ID |
| --- | --- | --- | --- | --- | --- | --- |
| M1 | AL1 | NULL | RCV | ARRIVAL | 100 | NULL |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 0 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |



### STEP 03. 반입검수 합격90 / 불합격10

판정만 기록. 위치·보유수량 불변.

**INSPECTION — INSERT (1행)**

| INSPECTION_ID | ARRIVAL_LINE_ID | PORTION_NO | REVISION_NO | PASS_QTY | FAIL_QTY | STATUS |
| --- | --- | --- | --- | --- | --- | --- |
| I1 | AL1 | 1 | 1 | 90 | 10 | ACTIVE |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 0 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |



### STEP 04. 반입확정 90

인수전환 -90과 원장 +90을 동일 커밋. 미인수 10, 확정 90.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD04 | WMS | EX007-04 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E01 | CMD04 | RECEIPT | NULL | WMS | E01 | 2026-12-15 | NULL | NULL | NULL |

**STOCK_LEDGER — INSERT (1행)**

| EVENT_ID | LEG_NO | SLICE_ID | COMMITMENT_ID | QTY_DELTA |
| --- | --- | --- | --- | --- |
| E01 | 1 | S1 | NULL | 90 |

**RECEIPT — INSERT (1행)**

| RECEIPT_ID | OWNER_ID | WAREHOUSE_ID | STATUS |
| --- | --- | --- | --- |
| RC1 | O1 | W1 | CONFIRMED |

**RECEIPT_LINE — INSERT (1행)**

| RECEIPT_LINE_ID | RECEIPT_ID | LINE_NO | ARRIVAL_LINE_ID | INSPECTION_ID | SLICE_ID | EVENT_ID | CONFIRMED_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| RL1 | RC1 | 1 | AL1 | I1 | S1 | E01 | 90 |

**CUSTODY_MOVEMENT — INSERT (1행)**

| CUSTODY_MOVE_ID | ARRIVAL_LINE_ID | FROM_LOCATION_ID | TO_LOCATION_ID | MOVE_TYPE | QTY | RECEIPT_LINE_ID |
| --- | --- | --- | --- | --- | --- | --- |
| M2 | AL1 | RCV | NULL | ACCEPT | 90 | RL1 |

**STOCK_SLICE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| S1 | ON_HAND_QTY | 0 | 90 |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD04 | RESULT_DATA | NULL | RC1/E01 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 90 | 0 |
| S2 | 0 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 10 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 0 |



### STEP 05. 미인수 불량 10 반송

확정재고 차감 없음. 미인수 0.

**CUSTODY_MOVEMENT — INSERT (1행)**

| CUSTODY_MOVE_ID | ARRIVAL_LINE_ID | FROM_LOCATION_ID | TO_LOCATION_ID | MOVE_TYPE | QTY | RECEIPT_LINE_ID |
| --- | --- | --- | --- | --- | --- | --- |
| M3 | AL1 | RCV | NULL | RETURN | 10 | NULL |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 90 | 0 |
| S2 | 0 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 0 |



### STEP 06. 적치지시 90

작업지시만 등록. 현재고 불변.

**WAREHOUSE_TASK — INSERT (1행)**

| TASK_ID | TASK_NO | TASK_TYPE | WAREHOUSE_ID | OWNER_ID | ASSIGNED_USER_ID | STATUS |
| --- | --- | --- | --- | --- | --- | --- |
| TP1 | TP1 | PUTAWAY | W1 | O1 | U1 | READY |

**WAREHOUSE_TASK_LINE — INSERT (1행)**

| TASK_LINE_ID | TASK_ID | LINE_NO | PRODUCT_ID | FROM_SLICE_ID | TO_LOCATION_ID | RECEIPT_LINE_ID | COMMITMENT_ID | REQUEST_QTY | COMPLETED_QTY | CANCELLED_QTY | STATUS |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| TL1 | TP1 | 1 | P1 | S1 | A01 | RL1 | NULL | 90 | 0 | 0 | READY |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 90 | 0 |
| S2 | 0 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 0 |



### STEP 07. 1차 적치 60

출발 감소, 도착 증가. 작업완료 60.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD07 | WMS | EX007-07 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E02 | CMD07 | PUTAWAY | TL1 | WMS | E02 | 2026-12-15 | NULL | NULL | NULL |

**STOCK_LEDGER — INSERT (2행)**

| EVENT_ID | LEG_NO | SLICE_ID | COMMITMENT_ID | QTY_DELTA |
| --- | --- | --- | --- | --- |
| E02 | 1 | S1 | NULL | -60 |
| E02 | 2 | S2 | NULL | 60 |

**STOCK_SLICE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| S1 | ON_HAND_QTY | 90 | 30 |
| S2 | ON_HAND_QTY | 0 | 60 |

**WAREHOUSE_TASK_LINE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| TL1 | COMPLETED_QTY | 0 | 60 |
| TL1 | STATUS | READY | IN_PROGRESS |

**WAREHOUSE_TASK — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| TP1 | STATUS | READY | IN_PROGRESS |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD07 | RESULT_DATA | NULL | E02 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 30 | 0 |
| S2 | 60 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 60 | 0 | 90 | 60 |



### STEP 08. 2차 적치 30

작업완료 90, 일반 보관장 90.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD08 | WMS | EX007-08 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E03 | CMD08 | PUTAWAY | TL1 | WMS | E03 | 2026-12-15 | NULL | NULL | NULL |

**STOCK_LEDGER — INSERT (2행)**

| EVENT_ID | LEG_NO | SLICE_ID | COMMITMENT_ID | QTY_DELTA |
| --- | --- | --- | --- | --- |
| E03 | 1 | S1 | NULL | -30 |
| E03 | 2 | S2 | NULL | 30 |

**STOCK_SLICE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| S1 | ON_HAND_QTY | 30 | 0 |
| S2 | ON_HAND_QTY | 60 | 90 |

**WAREHOUSE_TASK_LINE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| TL1 | COMPLETED_QTY | 60 | 90 |
| TL1 | STATUS | IN_PROGRESS | DONE |

**WAREHOUSE_TASK — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| TP1 | STATUS | IN_PROGRESS | DONE |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD08 | RESULT_DATA | NULL | E03 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 90 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 0 | 90 | 90 |



### STEP 09. 반출지시 80

지시만 등록하므로 가용재고 90 유지.

**OUTBOUND_ORDER — INSERT (1행)**

| OUTBOUND_ID | WAREHOUSE_ID | OWNER_ID | SHIP_TO_PARTY_ID | SOURCE_SYSTEM | EXT_ORDER_NO | SPLIT_NO | STATUS |
| --- | --- | --- | --- | --- | --- | --- | --- |
| OB1 | W1 | O1 | B1 | ERP | SO1 | 1 | REQUESTED |

**OUTBOUND_LINE — INSERT (1행)**

| OUTBOUND_LINE_ID | OUTBOUND_ID | LINE_NO | WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | REQUEST_QTY | CANCELLED_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| OL1 | OB1 | 1 | W1 | O1 | P1 | 80 | 0 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 90 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 0 | 90 | 90 |



### STEP 10. 재고예약 80

위치 미지정 예약. 가용 90-80=10.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD10 | WMS | EX007-10 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E08 | CMD10 | RESERVE | NULL | WMS | E08 | 2026-12-15 | NULL | NULL | NULL |

**STOCK_LEDGER — 생성 없음.** 보유수량은 변경되지 않는다. 

**STOCK_COMMITMENT — INSERT (1행)**

| COMMITMENT_ID | OUTBOUND_LINE_ID | WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | SLICE_ID | COMMITMENT_STAGE | OPEN_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| C0 | OL1 | W1 | O1 | P1 | NULL | UNALLOCATED | 80 |

**STOCK_COMMITMENT_TXN — INSERT (1행)**

| TXN_ID | EVENT_ID | SEQ_NO | COMMITMENT_ID | TXN_TYPE | QTY_DELTA |
| --- | --- | --- | --- | --- | --- |
| X01 | E08 | 1 | C0 | RESERVE | 80 |

**STOCK_AVAIL_CTRL — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| W1/O1/P1 | UNALLOC_RESERVED_QTY | 0 | 80 |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD10 | RESULT_DATA | NULL | C0/E08 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 90 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 80 | 0 | 0 | 80 | 0 | 0 | 0 | 0 | 0 | 90 | 0 | 90 | 10 |



### STEP 11. 재고할당 80

미할당 80을 구획 점유 80으로 전환. 가용 중복 차감 금지.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD11 | WMS | EX007-11 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E09 | CMD11 | ALLOCATE | NULL | WMS | E09 | 2026-12-15 | NULL | NULL | NULL |

**STOCK_LEDGER — 생성 없음.** 보유수량은 변경되지 않는다. 

**STOCK_COMMITMENT — INSERT (1행)**

| COMMITMENT_ID | OUTBOUND_LINE_ID | WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | SLICE_ID | COMMITMENT_STAGE | OPEN_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| C1 | OL1 | W1 | O1 | P1 | S2 | ALLOCATED | 80 |

**STOCK_COMMITMENT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| C0 | OPEN_QTY | 80 | 0 |

**STOCK_COMMITMENT_TXN — INSERT (2행)**

| TXN_ID | EVENT_ID | SEQ_NO | COMMITMENT_ID | TXN_TYPE | QTY_DELTA |
| --- | --- | --- | --- | --- | --- |
| X02 | E09 | 1 | C0 | ALLOCATE | -80 |
| X03 | E09 | 2 | C1 | ALLOCATE | 80 |

**STOCK_SLICE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| S2 | ALLOCATED_QTY | 0 | 80 |

**STOCK_AVAIL_CTRL — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| W1/O1/P1 | UNALLOC_RESERVED_QTY | 80 | 0 |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD11 | RESULT_DATA | NULL | C1/E09 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 90 | 80 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 80 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 0 | 90 | 10 |



### STEP 12. 피킹지시 80

작업지시만 등록. 확보수량 불변.

**WAREHOUSE_TASK — INSERT (1행)**

| TASK_ID | TASK_NO | TASK_TYPE | WAREHOUSE_ID | OWNER_ID | ASSIGNED_USER_ID | STATUS |
| --- | --- | --- | --- | --- | --- | --- |
| TK1 | TK1 | PICK | W1 | O1 | U1 | READY |

**WAREHOUSE_TASK_LINE — INSERT (1행)**

| TASK_LINE_ID | TASK_ID | LINE_NO | PRODUCT_ID | FROM_SLICE_ID | TO_LOCATION_ID | RECEIPT_LINE_ID | COMMITMENT_ID | REQUEST_QTY | COMPLETED_QTY | CANCELLED_QTY | STATUS |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| TL2 | TK1 | 1 | P1 | S2 | STG | NULL | C1 | 80 | 0 | 0 | READY |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 90 | 80 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 80 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 0 | 90 | 10 |



### STEP 13. 1차 피킹 50

물리수량과 주문 점유를 함께 이동. 전체 확보 80 유지.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD13 | WMS | EX007-13 | NULL |

**STOCK_COMMITMENT — INSERT (1행)**

| COMMITMENT_ID | OUTBOUND_LINE_ID | WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | SLICE_ID | COMMITMENT_STAGE | OPEN_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| C2 | OL1 | W1 | O1 | P1 | S3 | PICKED | 50 |

**STOCK_COMMITMENT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| C1 | OPEN_QTY | 80 | 30 |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E04 | CMD13 | PICK | TL2 | WMS | E04 | 2026-12-15 | NULL | NULL | NULL |

**STOCK_LEDGER — INSERT (2행)**

| EVENT_ID | LEG_NO | SLICE_ID | COMMITMENT_ID | QTY_DELTA |
| --- | --- | --- | --- | --- |
| E04 | 1 | S2 | C1 | -50 |
| E04 | 2 | S3 | C2 | 50 |

**STOCK_COMMITMENT_TXN — INSERT (2행)**

| TXN_ID | EVENT_ID | SEQ_NO | COMMITMENT_ID | TXN_TYPE | QTY_DELTA |
| --- | --- | --- | --- | --- | --- |
| X04 | E04 | 1 | C1 | PICK | -50 |
| X05 | E04 | 2 | C2 | PICK | 50 |

**STOCK_SLICE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| S2 | ON_HAND_QTY | 90 | 40 |
| S2 | ALLOCATED_QTY | 80 | 30 |
| S3 | ON_HAND_QTY | 0 | 50 |
| S3 | ALLOCATED_QTY | 0 | 50 |

**WAREHOUSE_TASK_LINE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| TL2 | COMPLETED_QTY | 0 | 50 |
| TL2 | STATUS | READY | IN_PROGRESS |

**WAREHOUSE_TASK — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| TK1 | STATUS | READY | IN_PROGRESS |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD13 | RESULT_DATA | NULL | E04 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 40 | 30 |
| S3 | 50 | 50 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 30 | 50 | 0 | 0 | 0 | 0 | 0 | 0 | 90 | 50 | 90 | 10 |



### STEP 14. 반출검수 50 합격

검수 결과만 기록. Q1 미사용 합격량 50.

**OUTBOUND_CHECK — INSERT (1행)**

| CHECK_ID | COMMITMENT_ID | PASS_QTY | FAIL_QTY | STATUS |
| --- | --- | --- | --- | --- |
| Q1 | C2 | 50 | 0 | ACTIVE |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 40 | 30 |
| S3 | 50 | 50 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 30 | 50 | 0 | 0 | 0 | 50 | 0 | 0 | 90 | 50 | 90 | 10 |



### STEP 15. 1차 반출확정 30

보유/점유/확보 각각 30 감소. 피킹완료 누계 50은 그대로.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD15 | WMS | EX007-15 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E05 | CMD15 | SHIP | NULL | WMS | E05 | 2026-12-15 | NULL | NULL | NULL |

**SHIPMENT — INSERT (1행)**

| SHIPMENT_ID | OUTBOUND_ID | EVENT_ID | SHIPMENT_NO | STATUS |
| --- | --- | --- | --- | --- |
| SH1 | OB1 | E05 | SH1 | CONFIRMED |

**SHIPMENT_LINE — INSERT (1행)**

| SHIPMENT_ID | SEQ_NO | OUTBOUND_ID | OUTBOUND_LINE_ID | COMMITMENT_ID | SLICE_ID | SHIP_QTY |
| --- | --- | --- | --- | --- | --- | --- |
| SH1 | 1 | OB1 | OL1 | C2 | S3 | 30 |

**SHIP_CHECK_USE — INSERT (1행)**

| SHIPMENT_ID | SEQ_NO | CHECK_ID | COMMITMENT_ID | USE_QTY |
| --- | --- | --- | --- | --- |
| SH1 | 1 | Q1 | C2 | 30 |

**STOCK_LEDGER — INSERT (1행)**

| EVENT_ID | LEG_NO | SLICE_ID | COMMITMENT_ID | QTY_DELTA |
| --- | --- | --- | --- | --- |
| E05 | 1 | S3 | C2 | -30 |

**STOCK_COMMITMENT_TXN — INSERT (1행)**

| TXN_ID | EVENT_ID | SEQ_NO | COMMITMENT_ID | TXN_TYPE | QTY_DELTA |
| --- | --- | --- | --- | --- | --- |
| X06 | E05 | 1 | C2 | SHIP | -30 |

**STOCK_SLICE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| S3 | ON_HAND_QTY | 50 | 20 |
| S3 | ALLOCATED_QTY | 50 | 20 |

**STOCK_COMMITMENT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| C2 | OPEN_QTY | 50 | 20 |

**OUTBOUND_ORDER — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| OB1 | STATUS | REQUESTED | PARTIALLY_SHIPPED |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD15 | RESULT_DATA | NULL | SH1/E05 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 40 | 30 |
| S3 | 20 | 20 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 30 | 20 | 0 | 0 | 0 | 20 | 0 | 30 | 90 | 50 | 60 | 10 |



### STEP 16. 자유재고 5 보류

보유와 할당 불변. 활성 보류 5, 가용 5.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD16 | WMS | EX007-16 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E10 | CMD16 | HOLD | NULL | WMS | E10 | 2026-12-15 | NULL | H1 | 5 |

**STOCK_LEDGER — 생성 없음.** 보유수량은 변경되지 않는다. 

**STOCK_HOLD — INSERT (1행)**

| HOLD_ID | SLICE_ID | HOLD_QTY | HOLD_REASON | COMMAND_ID | RELEASE_COMMAND_ID | RELEASED_AT |
| --- | --- | --- | --- | --- | --- | --- |
| H1 | S2 | 5 | RECALL_REVIEW | CMD16 | NULL | NULL |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD16 | RESULT_DATA | NULL | H1/E10 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 40 | 30 |
| S3 | 20 | 20 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 30 | 20 | 0 | 0 | 5 | 20 | 0 | 30 | 90 | 50 | 60 | 5 |



### STEP 17. 2차 피킹 30

피킹완료 누계 80. 피킹잔량 50. 보류 5 유지.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD17 | WMS | EX007-17 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E06 | CMD17 | PICK | TL2 | WMS | E06 | 2026-12-15 | NULL | NULL | NULL |

**STOCK_LEDGER — INSERT (2행)**

| EVENT_ID | LEG_NO | SLICE_ID | COMMITMENT_ID | QTY_DELTA |
| --- | --- | --- | --- | --- |
| E06 | 1 | S2 | C1 | -30 |
| E06 | 2 | S3 | C2 | 30 |

**STOCK_COMMITMENT_TXN — INSERT (2행)**

| TXN_ID | EVENT_ID | SEQ_NO | COMMITMENT_ID | TXN_TYPE | QTY_DELTA |
| --- | --- | --- | --- | --- | --- |
| X07 | E06 | 1 | C1 | PICK | -30 |
| X08 | E06 | 2 | C2 | PICK | 30 |

**STOCK_COMMITMENT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| C1 | OPEN_QTY | 30 | 0 |
| C2 | OPEN_QTY | 20 | 50 |

**STOCK_SLICE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| S2 | ON_HAND_QTY | 40 | 10 |
| S2 | ALLOCATED_QTY | 30 | 0 |
| S3 | ON_HAND_QTY | 20 | 50 |
| S3 | ALLOCATED_QTY | 20 | 50 |

**WAREHOUSE_TASK_LINE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| TL2 | COMPLETED_QTY | 50 | 80 |
| TL2 | STATUS | IN_PROGRESS | DONE |

**WAREHOUSE_TASK — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| TK1 | STATUS | IN_PROGRESS | DONE |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD17 | RESULT_DATA | NULL | E06 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 10 | 0 |
| S3 | 50 | 50 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 50 | 0 | 0 | 5 | 20 | 0 | 30 | 90 | 80 | 60 | 5 |



### STEP 18. 추가 반출검수 30 합격

기존 Q1의 미사용 20과 신규 Q2 30은 서로 다른 물량. 총 미사용 50.

**OUTBOUND_CHECK — INSERT (1행)**

| CHECK_ID | COMMITMENT_ID | PASS_QTY | FAIL_QTY | STATUS |
| --- | --- | --- | --- | --- |
| Q2 | C2 | 30 | 0 | ACTIVE |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 10 | 0 |
| S3 | 50 | 50 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 50 | 0 | 0 | 5 | 20 | 30 | 30 | 90 | 80 | 60 | 5 |



### STEP 19. 2차 반출확정 50

유효출고 누계 80, 확보 0. 보관장 10 중 5 보류.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD19 | WMS | EX007-19 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E07 | CMD19 | SHIP | NULL | WMS | E07 | 2026-12-15 | NULL | NULL | NULL |

**SHIPMENT — INSERT (1행)**

| SHIPMENT_ID | OUTBOUND_ID | EVENT_ID | SHIPMENT_NO | STATUS |
| --- | --- | --- | --- | --- |
| SH2 | OB1 | E07 | SH2 | CONFIRMED |

**SHIPMENT_LINE — INSERT (1행)**

| SHIPMENT_ID | SEQ_NO | OUTBOUND_ID | OUTBOUND_LINE_ID | COMMITMENT_ID | SLICE_ID | SHIP_QTY |
| --- | --- | --- | --- | --- | --- | --- |
| SH2 | 1 | OB1 | OL1 | C2 | S3 | 50 |

**SHIP_CHECK_USE — INSERT (2행)**

| SHIPMENT_ID | SEQ_NO | CHECK_ID | COMMITMENT_ID | USE_QTY |
| --- | --- | --- | --- | --- |
| SH2 | 1 | Q1 | C2 | 20 |
| SH2 | 1 | Q2 | C2 | 30 |

**STOCK_LEDGER — INSERT (1행)**

| EVENT_ID | LEG_NO | SLICE_ID | COMMITMENT_ID | QTY_DELTA |
| --- | --- | --- | --- | --- |
| E07 | 1 | S3 | C2 | -50 |

**STOCK_COMMITMENT_TXN — INSERT (1행)**

| TXN_ID | EVENT_ID | SEQ_NO | COMMITMENT_ID | TXN_TYPE | QTY_DELTA |
| --- | --- | --- | --- | --- | --- |
| X09 | E07 | 1 | C2 | SHIP | -50 |

**STOCK_SLICE — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| S3 | ON_HAND_QTY | 50 | 0 |
| S3 | ALLOCATED_QTY | 50 | 0 |

**STOCK_COMMITMENT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| C2 | OPEN_QTY | 50 | 0 |

**OUTBOUND_ORDER — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| OB1 | STATUS | PARTIALLY_SHIPPED | COMPLETED |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD19 | RESULT_DATA | NULL | SH2/E07 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 10 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 5 | 0 | 0 | 80 | 90 | 80 | 10 | 5 |



### STEP 20. 보류 5 해제

원래 HOLD_QTY 5는 보존하고 해제시각 기록. 활성 보류 0, 가용 10.

**COMMAND_RECEIPT — INSERT (1행)**

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD20 | WMS | EX007-20 | NULL |

**WORK_EVENT — INSERT (1행)**

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E11 | CMD20 | RELEASE_HOLD | NULL | WMS | E11 | 2026-12-15 | NULL | H1 | -5 |

**STOCK_LEDGER — 생성 없음.** 보유수량은 변경되지 않는다. 

**STOCK_HOLD — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| H1 | RELEASE_COMMAND_ID | NULL | CMD20 |
| H1 | RELEASED_AT | NULL | 2026-12-15 16:20:00 |

**COMMAND_RECEIPT — UPDATE (변경 컬럼)**

| 행 키 | 컬럼 | 변경 전 | 변경 후 |
| --- | --- | --- | --- |
| CMD20 | RESULT_DATA | NULL | H1 RELEASED/E11 |

**단계 종료 후 현재고 / 확보 / 기타 계산값**

| 구획 | 보유 | 할당 |
| --- | --- | --- |
| S1 | 0 | 0 |
| S2 | 10 | 0 |
| S3 | 0 | 0 |

| C0 미할당 | C1 할당 | C2 피킹 | 제어행 미할당 | 미인수 | 활성 보류 | Q1 미사용 | Q2 미사용 | 출고누계 | 적치완료 | 피킹완료 | 총보유 | 신규가용 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 80 | 90 | 80 | 10 | 10 |



## 3. 최종 테이블별 전체 데이터 (29개)

아래는 20단계 종료 직후의 전체 행이다. 0 수량 확보행과 구획, 해제된 보류도 추적을 위해 보존한다.

### 01. PARTY (3행)

| PARTY_ID | PARTY_CODE | NAME |
| --- | --- | --- |
| O1 | O1 | A사(화주) |
| V1 | V1 | 공급업체 |
| B1 | B1 | 고객 B |

### 02. PRODUCT (1행)

| PRODUCT_ID | PRODUCT_CODE | BASE_UOM | NAME |
| --- | --- | --- | --- |
| P1 | NB01 | EA | 노트북 |

### 03. WAREHOUSE (1행)

| WAREHOUSE_ID | WAREHOUSE_CODE |
| --- | --- |
| W1 | W1 |

### 04. LOCATION (3행)

| LOCATION_ID | WAREHOUSE_ID | LOCATION_TYPE | ALLOCATABLE |
| --- | --- | --- | --- |
| RCV | W1 | RECEIVING | N |
| A01 | W1 | STORAGE | Y |
| STG | W1 | STAGING | N |

### 05. LOT (1행)

| LOT_ID | PRODUCT_ID | LOT_NO |
| --- | --- | --- |
| L1 | P1 | LOT001 |

### 06. STOCK_AVAIL_CTRL (1행)

| WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | UNALLOC_RESERVED_QTY |
| --- | --- | --- | --- |
| W1 | O1 | P1 | 0 |

### 07. STOCK_SLICE (3행)

| SLICE_ID | WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | LOCATION_ID | LOT_ID | STOCK_STATUS | ON_HAND_QTY | ALLOCATED_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| S1 | W1 | O1 | P1 | RCV | L1 | AVAILABLE | 0 | 0 |
| S2 | W1 | O1 | P1 | A01 | L1 | AVAILABLE | 10 | 0 |
| S3 | W1 | O1 | P1 | STG | L1 | AVAILABLE | 0 | 0 |

### 08. STOCK_COMMITMENT (3행)

| COMMITMENT_ID | OUTBOUND_LINE_ID | WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | SLICE_ID | COMMITMENT_STAGE | OPEN_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| C0 | OL1 | W1 | O1 | P1 | NULL | UNALLOCATED | 0 |
| C1 | OL1 | W1 | O1 | P1 | S2 | ALLOCATED | 0 |
| C2 | OL1 | W1 | O1 | P1 | S3 | PICKED | 0 |

### 09. STOCK_HOLD (1행)

| HOLD_ID | SLICE_ID | HOLD_QTY | HOLD_REASON | COMMAND_ID | RELEASE_COMMAND_ID | RELEASED_AT |
| --- | --- | --- | --- | --- | --- | --- |
| H1 | S2 | 5 | RECALL_REVIEW | CMD16 | CMD20 | 2026-12-15 16:20:00 |

### 10. SHIPMENT_LINE (2행)

| SHIPMENT_ID | SEQ_NO | OUTBOUND_ID | OUTBOUND_LINE_ID | COMMITMENT_ID | SLICE_ID | SHIP_QTY |
| --- | --- | --- | --- | --- | --- | --- |
| SH1 | 1 | OB1 | OL1 | C2 | S3 | 30 |
| SH2 | 1 | OB1 | OL1 | C2 | S3 | 50 |

### 11. RECEIPT_LINE (1행)

| RECEIPT_LINE_ID | RECEIPT_ID | LINE_NO | ARRIVAL_LINE_ID | INSPECTION_ID | SLICE_ID | EVENT_ID | CONFIRMED_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| RL1 | RC1 | 1 | AL1 | I1 | S1 | E01 | 90 |

### 12. CUSTODY_MOVEMENT (3행)

| CUSTODY_MOVE_ID | ARRIVAL_LINE_ID | FROM_LOCATION_ID | TO_LOCATION_ID | MOVE_TYPE | QTY | RECEIPT_LINE_ID |
| --- | --- | --- | --- | --- | --- | --- |
| M1 | AL1 | NULL | RCV | ARRIVAL | 100 | NULL |
| M2 | AL1 | RCV | NULL | ACCEPT | 90 | RL1 |
| M3 | AL1 | RCV | NULL | RETURN | 10 | NULL |

### 13. ARRIVAL_LINE (1행)

| ARRIVAL_LINE_ID | ARRIVAL_ID | INBOUND_LINE_ID | LINE_NO | OWNER_ID | ACTUAL_PRODUCT_ID | LOT_ID | ARRIVED_BASE_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AL1 | AR1 | IL1 | 1 | O1 | P1 | L1 | 100 |

### 14. STOCK_LEDGER (11행)

| EVENT_ID | LEG_NO | SLICE_ID | COMMITMENT_ID | QTY_DELTA |
| --- | --- | --- | --- | --- |
| E01 | 1 | S1 | NULL | 90 |
| E02 | 1 | S1 | NULL | -60 |
| E02 | 2 | S2 | NULL | 60 |
| E03 | 1 | S1 | NULL | -30 |
| E03 | 2 | S2 | NULL | 30 |
| E04 | 1 | S2 | C1 | -50 |
| E04 | 2 | S3 | C2 | 50 |
| E05 | 1 | S3 | C2 | -30 |
| E06 | 1 | S2 | C1 | -30 |
| E06 | 2 | S3 | C2 | 30 |
| E07 | 1 | S3 | C2 | -50 |

### 15. STOCK_COMMITMENT_TXN (9행)

| TXN_ID | EVENT_ID | SEQ_NO | COMMITMENT_ID | TXN_TYPE | QTY_DELTA |
| --- | --- | --- | --- | --- | --- |
| X01 | E08 | 1 | C0 | RESERVE | 80 |
| X02 | E09 | 1 | C0 | ALLOCATE | -80 |
| X03 | E09 | 2 | C1 | ALLOCATE | 80 |
| X04 | E04 | 1 | C1 | PICK | -50 |
| X05 | E04 | 2 | C2 | PICK | 50 |
| X06 | E05 | 1 | C2 | SHIP | -30 |
| X07 | E06 | 1 | C1 | PICK | -30 |
| X08 | E06 | 2 | C2 | PICK | 30 |
| X09 | E07 | 1 | C2 | SHIP | -50 |

### 16. OUTBOUND_LINE (1행)

| OUTBOUND_LINE_ID | OUTBOUND_ID | LINE_NO | WAREHOUSE_ID | OWNER_ID | PRODUCT_ID | REQUEST_QTY | CANCELLED_QTY |
| --- | --- | --- | --- | --- | --- | --- | --- |
| OL1 | OB1 | 1 | W1 | O1 | P1 | 80 | 0 |

### 17. OUTBOUND_CHECK (2행)

| CHECK_ID | COMMITMENT_ID | PASS_QTY | FAIL_QTY | STATUS |
| --- | --- | --- | --- | --- |
| Q1 | C2 | 50 | 0 | ACTIVE |
| Q2 | C2 | 30 | 0 | ACTIVE |

### 18. SHIP_CHECK_USE (3행)

| SHIPMENT_ID | SEQ_NO | CHECK_ID | COMMITMENT_ID | USE_QTY |
| --- | --- | --- | --- | --- |
| SH1 | 1 | Q1 | C2 | 30 |
| SH2 | 1 | Q1 | C2 | 20 |
| SH2 | 1 | Q2 | C2 | 30 |

### 19. WORK_EVENT (11행)

| EVENT_ID | COMMAND_ID | EVENT_TYPE | TASK_LINE_ID | SOURCE_SYSTEM | SOURCE_KEY | EFFECTIVE_DATE | ORIGINAL_EVENT_ID | HOLD_ID | HOLD_QTY_DELTA |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| E01 | CMD04 | RECEIPT | NULL | WMS | E01 | 2026-12-15 | NULL | NULL | NULL |
| E02 | CMD07 | PUTAWAY | TL1 | WMS | E02 | 2026-12-15 | NULL | NULL | NULL |
| E03 | CMD08 | PUTAWAY | TL1 | WMS | E03 | 2026-12-15 | NULL | NULL | NULL |
| E08 | CMD10 | RESERVE | NULL | WMS | E08 | 2026-12-15 | NULL | NULL | NULL |
| E09 | CMD11 | ALLOCATE | NULL | WMS | E09 | 2026-12-15 | NULL | NULL | NULL |
| E04 | CMD13 | PICK | TL2 | WMS | E04 | 2026-12-15 | NULL | NULL | NULL |
| E05 | CMD15 | SHIP | NULL | WMS | E05 | 2026-12-15 | NULL | NULL | NULL |
| E10 | CMD16 | HOLD | NULL | WMS | E10 | 2026-12-15 | NULL | H1 | 5 |
| E06 | CMD17 | PICK | TL2 | WMS | E06 | 2026-12-15 | NULL | NULL | NULL |
| E07 | CMD19 | SHIP | NULL | WMS | E07 | 2026-12-15 | NULL | NULL | NULL |
| E11 | CMD20 | RELEASE_HOLD | NULL | WMS | E11 | 2026-12-15 | NULL | H1 | -5 |

### 20. WAREHOUSE_TASK_LINE (2행)

| TASK_LINE_ID | TASK_ID | LINE_NO | PRODUCT_ID | FROM_SLICE_ID | TO_LOCATION_ID | RECEIPT_LINE_ID | COMMITMENT_ID | REQUEST_QTY | COMPLETED_QTY | CANCELLED_QTY | STATUS |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| TL1 | TP1 | 1 | P1 | S1 | A01 | RL1 | NULL | 90 | 90 | 0 | DONE |
| TL2 | TK1 | 1 | P1 | S2 | STG | NULL | C1 | 80 | 80 | 0 | DONE |

### 21. INBOUND_ORDER (1행)

| INBOUND_ID | WAREHOUSE_ID | OWNER_ID | SOURCE_PARTY_ID | DOC_NO | INBOUND_TYPE |
| --- | --- | --- | --- | --- | --- |
| IB1 | W1 | O1 | V1 | IB1 | PURCHASE |

### 22. INBOUND_LINE (1행)

| INBOUND_LINE_ID | INBOUND_ID | LINE_NO | PRODUCT_ID | PLAN_BASE_QTY |
| --- | --- | --- | --- | --- |
| IL1 | IB1 | 1 | P1 | 100 |

### 23. ARRIVAL (1행)

| ARRIVAL_ID | WAREHOUSE_ID | DOCK_LOCATION_ID |
| --- | --- | --- |
| AR1 | W1 | RCV |

### 24. INSPECTION (1행)

| INSPECTION_ID | ARRIVAL_LINE_ID | PORTION_NO | REVISION_NO | PASS_QTY | FAIL_QTY | STATUS |
| --- | --- | --- | --- | --- | --- | --- |
| I1 | AL1 | 1 | 1 | 90 | 10 | ACTIVE |

### 25. COMMAND_RECEIPT (11행)

| COMMAND_ID | SOURCE_SYSTEM | REQUEST_KEY | RESULT_DATA |
| --- | --- | --- | --- |
| CMD04 | WMS | EX007-04 | RC1/E01 |
| CMD07 | WMS | EX007-07 | E02 |
| CMD08 | WMS | EX007-08 | E03 |
| CMD10 | WMS | EX007-10 | C0/E08 |
| CMD11 | WMS | EX007-11 | C1/E09 |
| CMD13 | WMS | EX007-13 | E04 |
| CMD15 | WMS | EX007-15 | SH1/E05 |
| CMD16 | WMS | EX007-16 | H1/E10 |
| CMD17 | WMS | EX007-17 | E06 |
| CMD19 | WMS | EX007-19 | SH2/E07 |
| CMD20 | WMS | EX007-20 | H1 RELEASED/E11 |

### 26. RECEIPT (1행)

| RECEIPT_ID | OWNER_ID | WAREHOUSE_ID | STATUS |
| --- | --- | --- | --- |
| RC1 | O1 | W1 | CONFIRMED |

### 27. WAREHOUSE_TASK (2행)

| TASK_ID | TASK_NO | TASK_TYPE | WAREHOUSE_ID | OWNER_ID | ASSIGNED_USER_ID | STATUS |
| --- | --- | --- | --- | --- | --- | --- |
| TP1 | TP1 | PUTAWAY | W1 | O1 | U1 | DONE |
| TK1 | TK1 | PICK | W1 | O1 | U1 | DONE |

### 28. OUTBOUND_ORDER (1행)

| OUTBOUND_ID | WAREHOUSE_ID | OWNER_ID | SHIP_TO_PARTY_ID | SOURCE_SYSTEM | EXT_ORDER_NO | SPLIT_NO | STATUS |
| --- | --- | --- | --- | --- | --- | --- | --- |
| OB1 | W1 | O1 | B1 | ERP | SO1 | 1 | COMPLETED |

### 29. SHIPMENT (2행)

| SHIPMENT_ID | OUTBOUND_ID | EVENT_ID | SHIPMENT_NO | STATUS |
| --- | --- | --- | --- | --- |
| SH1 | OB1 | E05 | SH1 | CONFIRMED |
| SH2 | OB1 | E07 | SH2 | CONFIRMED |

## 4. 최종 검산

- 도착 100 = 확정 90 + 미인수 반송 10 + 미인수 0.

- 현재고 10 = 원장 +90 -30 -50. 적치·피킹의 두 leg 합계는 각각 0.

- 확보잔량 C0/C1/C2 = 0/0/0 = 해당 확보 이력 누계.

- 지시 80 = 출고 80 + 취소 0 + 미처리 0.

- 검수 Q1 50 = SH1 30 + SH2 20; Q2 30 = SH2 30.

- 최종 가용 10 = 보관장 10 - 할당 0 - 활성 보류 0 - 미할당 0.

- 이벤트 11행(수불 7, 비수불 4), 수불원장 11행, 확보 이력 9행, 명령 11행. 전체 84행(기존 80행 + 이벤트 4행). 보류 E10 +5/E11 -5 = 0.

- 검증 결과는 [[PRJ-001-A8-v2.4-Check]] 참조. Oracle 19c DDL/SQL 실제 실행, 동시성, 물리 FK 및 성능은 검증하지 않았다.

- 기존 승인 설계 또는 로컬 옵시디언은 변경하지 않았다.
