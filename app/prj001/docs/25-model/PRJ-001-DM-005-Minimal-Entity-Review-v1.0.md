---
project: PRJ-001
id: PRJ-001-DM-005
status: review-proposal
---
# 최소 엔터티 설계 — 추가 통합 검토

검토 근거: A8 V2.5 엔진, 통합 ERD V2.2, EX-007 V2.2, 반출 V1.4 제안, DB-002 스키마. 통합 원장만 반영한 A7 V2.6(28개)이 새 기준. 아래 후보는 현재 업무 범위에서 정보 보존과 제약의 재현 가능성을 평가한 것이며 물리 모델에 아직 미반영한다.

## 1. 후보 평가
| 대상 | 판단 | 감소 | 전제/이유 |
|---|---|---:|---|
| STOCK_LEDGER + STOCK_COMMITMENT_TXN | 적용 | 1 | 보유·확보 별도 delta 유지, 출처 및 이력 보존 |
| WAREHOUSE_TASK + WAREHOUSE_TASK_LINE | 추천, 승인 대기 | 1 | 독립 작업 1행, 작업묶음 단위 지시/승인/배정이 필수 아님 |
| SHIPMENT_LINE → 출고 원장 VIEW | 추천 검증 대상 | 1 | 확정 시에만 상세 생성, 출고원장과 1:1, 전표 순번 고정 |
| SHIP_CHECK_USE → 원장 CHECK_ID | 조건부 | 1 | 검사별로 출고 leg 분할 허용. 검수-출고 이력 보존 가능, WMS 전용 참조가 공통 원장에 들어감 |
| STOCK_HOLD → WORK_EVENT + STOCK_SLICE | 조건부 | 1 | 초기 전량 해제 규칙, 독립 보류 워크플로 없음 |
| COMMAND_RECEIPT + WORK_EVENT | 보류 | 1 | 명령:사건 1:1 제한 필요 또는 복잡한 자기참조. 다중 사건 및 멱등성 보호 |
| STOCK_COMMITMENT + OUTBOUND_LINE | 유지 | 0 | 다구획·LOT·피킹 귀속, 행 단위 잔량/잠금 필요 |
| STOCK_AVAIL_CTRL | 유지 | 0 | K 공통 잠금과 미할당량, 신규 구획 동시 생성 포함 |
| STOCK_SLICE | 유지 | 0 | 고빈도 현재고 및 할당 원자 갱신 |
| RECEIPT_LINE → 원장 | 보류 | 1 | 도착·검수·인수 근거, 미인수 원장 연결을 공통 원장에 옮겨야 함 |
| CUSTODY_MOVEMENT | 보류 | 1 | 인수 전 위치 이동 및 반송 근거를 잃지 않으려면 별도 관리 또는 의미 변경 필요 |
| INSPECTION / OUTBOUND_CHECK | 유지 | 0 | 검수 자체의 판정·재검 및 시점은 출고/입고 사건과 다름 |
| 반입/반출 전표 헤더 및 상세 | 유지 | 0 | 다품목, 분할, 예정과 실적, 승인·외부 문서 단위가 서로 다름 |

## 2. 작업 헤더/상세 통합 (27개 모델)
현재 EX-007에서 TP1/TL1, TK1/TL2가 각각 1:1. 단일 작업 행은 TASK_ID, TASK_TYPE, ASSIGNED_USER_ID, FROM_SLICE_ID, TO_LOCATION_ID, RECEIPT_LINE_ID?, COMMITMENT_ID?, REQUEST_QTY, COMPLETED_QTY, CANCELLED_QTY, STATUS, 작업시각. 센터/화주는 불변 FROM_SLICE에서 조회하되 도착 센터 일치 검증. 업무 번호가 작업 묶음 전표번호라면 유지/별도 설계 필요. 기존 TASK_ID와 TASK_LINE_ID→신규 TASK_ID 대응 보존. WORK_EVENT.TASK_LINE_ID→TASK_ID. 같은 작업을 50,30으로 분할 실행해도 1 작업 행 + 2 사건. 헤더 집계 상태 UPDATE를 없앤다. 동일 확보에 대한 열린 작업 잔량 합<=피킹가능 확보 잔량, 적치 원천 한도, 반환 귀속 규칙은 유지. 여러 상세가 있는 헤더의 통합은 묶음 승인·공통 상태·작업 배정 이력을 잃을 수 있어 일반적인 무손실 변환은 아니다. 화면에서 묶어서 보는 기능과 묶음 승인 업무는 구별한다.

## 3. 반출확정상세 VIEW화 (26개 모델)
V1.4 SHIPMENT_LINE은 SHIPMENT_ID, SEQ_NO, OUTBOUND_ID, OUTBOUND_LINE_ID, COMMITMENT_ID, SLICE_ID, SHIP_QTY. 확정 후 변경 금지. 같은 확정의 WORK_EVENT(SHIP) 및 원장 음수 leg에 동일 COMMITMENT_ID/SLICE_ID와 수량 존재. 지시상세는 COMMITMENT에서 조회 가능. 실제 SHIPMENT_LINE과 출고원장의 1:1은 모든 데이터에서 확인해야 한다. 출고예정/작성 중 상세가 필요하면 기존 테이블 유지. 한 상세가 여러 원장 leg가 될 경우 그룹 식별자가 필요하다.

기존 EX-007:
| SHIPMENT_ID | 기존 SEQ_NO | EVENT_ID | LEG_NO | COMMITMENT_ID | SLICE_ID | SHIP_QTY |
|---|---:|---|---:|---|---|---:|
| SH1 | 1 | E05 | 1 | C2 | S3 | 30 |
| SH2 | 1 | E07 | 1 | C2 | S3 | 50 |

`V_SHIPMENT_LINE`은 SHIPMENT.EVENT_ID→WORK_EVENT(SHIP)→STOCK_LEDGER(ON_HAND_DELTA<0)→STOCK_COMMITMENT→OUTBOUND_LINE. 출고수량=-ON_HAND_DELTA. 출고 leg 순번을 명세 순번으로 고정하고 별도 업무 명세가 없는 경우만 적용. 기존 `SHIP_CHECK_USE` FK를 (EVENT_ID,LEG_NO,COMMITMENT_ID)→원장 참조 UK, (CHECK_ID,COMMITMENT_ID)→검수 참조 UK로 전환. SHIPMENT 헤더와 leg의 주문 일치, 사건이 SHIP이고 실제 확정 전표 존재, 확보 단계 PICKED, 검수 유효량 및 사용량은 서비스/대사로 강제. 기존 SHIPMENT_LINE이 제공하던 지시 일치 복합 FK는 그대로 재사용할 수 없어 대체 통제 필수. 물리 상세가 외부 회계/ERP 명세키로 사용되면 식별자/스냅샷·단가 등의 독립 필드 필요 여부 확인. 취소/역분개는 기존 양수 보상 사건으로 기록, 원본 명세는 보존하며 유효량 조회는 별도 정의. A7 기준 피킹 DML에는 영향 없고 출고에만 영향.

## 4. SHIP_CHECK_USE 추가 제거 (25개 후보, 보류)
출고 leg에 CHECK_ID를 추가하고 합격분별 출고 leg를 나누면 검수 사용 근거가 유지된다. SH2 E07은 기존 -50 1행 + 검수사용 2행 대신 Q1 -20/Q2 -30 두 행. SH1 E05는 Q1 -30 한 행. 각 leg의 보유/확보 delta를 동일하게 하고 CHECK_ID가 있는 leg만 SHIP으로 제한. 동일 구획·확보의 delta는 합산해 현재량은 1번 갱신. 검수 합격 사용량은 원장 집계로 복원. 확인해야 할 것은 여러 검수 차수의 귀속, 취소·정정 시 사용 취소, 독립 출고명세 순번, 검수면제, ERP 범용 원장에 WMS 속성 추가의 비용. 단순히 검수 합격 누계만 사용하는 방식은 물량별 판정 근거를 잃으므로 동등하지 않다. `SHIP_CHECK_USE` 제거가 반드시 유리하지는 않다. 단계 19 원장 1→2, 사용 이력 2→0, 출고상세 VIEW와 함께라면 명세 1→0. 총 2행 감소. 이는 별도 후보이며 원장 V2.6에는 CHECK_ID를 넣지 않는다.

## 5. STOCK_HOLD 사건화 (25개 후보, §2+§3+본 절 적용 시; §4까지 적용 시 24개)
현재 HOLD 생성/해제 WORK_EVENT가 이미 보류량 증감을 기록한다. 보류 한 건=HOLD EVENT_ID, 해제 사건 ORIGINAL_EVENT_ID→HOLD, HOLD_SLICE_ID 및 HOLD_REASON를 사건에 보존하고 HOLD_QTY_DELTA 유지. 한 보류의 전량 해제는 최대 1회(조건부 유일 인덱스), 동일 구획, 해제 delta=-원 보류량, 동일 K/구획 잠금 하에서 검증. STOCK_SLICE.HELD_QTY 캐시로 실시간 가용 계산, 기존 독립 HOLD 상태/ID는 VIEW에서 생성·해제 사건 조인으로 복원. 원본 사건 불변, 보류 재발행은 새 이벤트. ORIGINAL_EVENT_ID의 기존 REVERSE 전용 CHECK를 바꿔야 하고 REVERSE와 해제의 의미 분리 필요. 보류 판정 승인/부분 해제/복수 사유 등의 요구가 추가되면 재검토. 독립 STOCK_HOLD INSERT/UPDATE가 STOCK_SLICE UPDATE로 바뀌므로 보류 처리 자체의 변경 행 수는 줄지 않고 피킹에도 영향 없다. 열 폭, 이력 조회/인덱스, 통제 비용 비교 필요. 따라서 후순위.

## 6. 명령/사건 유지 이유와 예약·할당 경로 단순화
한 명령에 여러 이벤트가 가능하므로 COMMAND_RECEIPT와 WORK_EVENT 유지. 하나의 다품목 사건은 이미 여러 원장행을 가질 수 있지만, 혼합 사건 유형(예: 예약해제 후 재할당 및 출고)까지 항상 동일 이벤트로 만들 수는 없다. 요청당 한 사건으로 업무 계약을 바꿀 때만 통합 검토. RESULT_DATA UPDATE 제거도 기존 응답 재현/멱등성·무변경 결과를 재설계하지 않고 적용하면 안 된다.

테이블보다 업무 단계가 더 중요한 경우도 있다. 주문 접수 즉시 구획 확정이 가능하면 RESERVE→ALLOCATE를 생략하고 DIRECT_ALLOCATE 사건으로 구획별 확보 증가 및 ALLOCATED_QTY 증가를 원자 반영할 수 있다. 전체 가용 검증(기존 미할당 보호), 주문 한도, LOT/FEFO 및 잠금 유지. 미할당 예약이 필요한 고객에는 기존 경로 유지. 작업지시 없는 즉시 피킹/적치는 담당/진행 관리 요구가 없을 때만 허용하고 작업 참조를 NULL로 두는 별도 시나리오. 계획을 실제 실행 이력으로 대체한다는 뜻은 아니다.

## 7. 권장 단계
A7 V2.6 28개(현 개정) → 단일 작업 27개 → 확정 상세 VIEW 26개. 보류 사건화 또는 검수 사용 원장화 각 1개 감소 후보, 둘 다 적용하면 24개. 후자들은 범용 ERP 원장, 이력·FK·승인 요구를 검증하고 결정. 26개 모델도 아직 제안. 28개는 기본 반입/반출 범위일 뿐 전체 ERP/WMS 최종 엔터티 수가 아니다. 실제 Oracle 동시성, 성능, 기존 승인 경계 유지. EX-007 단일 정상 사례에서 성립하는 것과 모든 업무에서 성립하는 것은 구별한다.
