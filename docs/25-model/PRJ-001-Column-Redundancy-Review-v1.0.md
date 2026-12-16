---
project: PRJ-001
status: revised-design-pending-physical-validation
baseline: A8-v2.5 / ERD-v2.2
---
# 전체 29개 엔터티 컬럼 중복 검토

## 1. 검토 범위와 기준
현행 A8 V2.4, 통합 ERD V2.1(29개, 71개 역할 관계), EX-007 V2.1 데이터와 DB-002 A8 V2.4 실습 DDL을 직접 대조했다. 통합 ERD는 주요 컬럼 사전이며 전체 업무용 Oracle DDL은 아직 존재하지 않는다. 따라서 미정 속성 및 승인 외 영역(실사, 마감, ERP, 취소·복귀 등)까지 완전 정규화했다고 주장하지 않는다. 기존 반입 V1.2 승인 및 반출 V1.4/공통작업 제안 경계는 유지한다.

판정 기준: 결정자(FK 또는 부모의 식별자)를 따라 항상 동일한 값을 얻고 독립적인 의미·검증·조회 요구가 없다면 제거한다. 동일한 이름/값만으로 중복이라고 판정하지 않는다. 복합 FK에 쓰는 참조 일치 검증 컬럼, 조회·잠금용 집계 캐시, 실행 시점의 이력 스냅샷은 명시적인 유지 사유를 갖는다. 캐시는 원본과 같은 커밋으로 갱신하고 대사한다.

## 2. 삭제 확정안 — 5개 컬럼
| 번호 | 엔터티.컬럼 | 결정자 / 조회 경로 | 변경 및 조건 |
|---|---|---|---|
| D25-01 | WAREHOUSE_TASK_LINE.PRODUCT_ID | FROM_SLICE_ID → STOCK_SLICE.PRODUCT_ID | 출발 구획 필수 및 구획 식별 불변. 다른 상품 작업은 새 상세. 작업 생성 시 센터·화주·목적지·근거 일치 검증. |
| D25-02 | WORK_EVENT.SOURCE_SYSTEM | COMMAND_ID → COMMAND_RECEIPT.SOURCE_SYSTEM (요청 발신 시스템) | 기존 (SOURCE_SYSTEM,SOURCE_KEY) UK 대신 전역 정규 SOURCE_KEY UK. 원천 사건 출처가 요청 발신자와 다른 경우도 원천 사건키에 보존. |
| D25-03 | STOCK_HOLD.COMMAND_ID | HOLD_ID → WORK_EVENT(HOLD) → COMMAND_ID | 최초 보류 사건 한 건 필수. |
| D25-04 | STOCK_HOLD.RELEASE_COMMAND_ID | HOLD_ID → WORK_EVENT(RELEASE_HOLD) → COMMAND_ID | 전량해제 최대 한 건. RELEASED_AT은 활성 조회 캐시로 유지. |
| D25-05 | STOCK_COMMITMENT_TXN.TXN_TYPE | EVENT_ID → WORK_EVENT.EVENT_TYPE | 동일 사건 종류를 복제하지 않는다. 상세 증감 방향은 QTY_DELTA 부호와 확보 단계. 다른 독립 업무 유형은 별도 사건. |

관계 사전 71→68(상품→작업상세, 명령→보류 2개 삭제), 물리 테이블 29 및 엔진 8은 그대로. 기존 ERD 그림은 일부 대표 관계만 표시하므로 관계 사전이 기준이다.

### 원천 사건 식별자 변경
단순히 SOURCE_SYSTEM만 삭제하고 기존 SOURCE_KEY를 전역 UK로 만들면 서로 다른 시스템의 E01이 충돌한다. 기존 UK의 의미를 보존하기 위해 SOURCE_KEY를 `namespace:local_event_key`로 정규화한다. namespace에는 콜론을 허용하지 않으며 길이·대소문자·공백 규약을 고정한다. 원래 사건의 ID가 재전송 또는 새로운 요청키에서 변경되면 안 된다. 실습의 WMS:E01은 가상 식별자이며 운영에서는 재사용하지 않는 안정적인 원천 사건키를 사용한다. 발신 시스템은 COMMAND_RECEIPT, 원천 사건은 정규 키로 식별한다. 원천이 동일하다는 업무 전제에서는 단순 JOIN으로 조회할 수 있다. 원천 사건의 시스템 자체를 빈번히 검색하는 별도 요구가 생기면 정규화된 원천 시스템 FK나 인덱스 등은 별도 검토. 사건 해시는 명령 전체 해시와 다른 독립적 사건 내용 해시로 정의하며 동일 요청 해시의 복사본을 저장하지 않는다. 기존 시스템에 독립 사건 해시가 없다면 증빙 없는 백필 금지.

## 3. 29개 엔터티 전수 검토표
| 번호 | 엔터티 | 중복 후보 및 판정 | 근거 |
|---:|---|---|---|
|1|PARTY|코드/명칭 유지|식별자와 업무 표시값은 다른 의미.|
|2|PRODUCT|PRODUCT_CODE/BASE_UOM 유지|기준정보 원본. 거래 당시 UOM 및 환산수량은 별도 의미.|
|3|WAREHOUSE|센터 코드 유지|업무 식별값.|
|4|LOCATION|WAREHOUSE_ID 유지|위치 소속 센터 원본.|
|5|LOT|PRODUCT_ID 유지|LOT 소속 상품 원본.|
|6|INBOUND_ORDER|OWNER_ID/WAREHOUSE_ID/SOURCE_PARTY_ID 유지|계획의 책임 범위와 공급처 역할.|
|7|INBOUND_LINE|PRODUCT_ID/PLAN_QTY/UOM/PLAN_BASE_QTY 유지|상품별 계획 및 거래단위/기준단위. 환산값은 당시 증빙.|
|8|ARRIVAL|WAREHOUSE_ID/DOCK_LOCATION_ID 유지|도착 센터와 실제 하역장. 센터 일치 검증 필요.|
|9|ARRIVAL_LINE|INBOUND_LINE_ID/ACTUAL_PRODUCT_ID/OWNER_ID/LOT_ID 유지|예정은 선택, 오배송·무예정 실상품과 실제 화주 독립. LOT 선택.|
|10|INSPECTION|ARRIVAL_LINE_ID/PORTION_NO/REVISION_NO 유지|분할물량/재판정 구분. 합격/불합격은 독립 판정량.|
|11|RECEIPT|OWNER_ID/WAREHOUSE_ID 유지|승인 헤더의 묶음 범위; 여러 상세를 포함.|
|12|RECEIPT_LINE|ARRIVAL_LINE_ID/INSPECTION_ID/SLICE_ID/EVENT_ID 유지|검수 면제 시 검사 FK 없음. 출처와 판정 근거 분리. 구획은 인수 대상, 사건은 실제 반영 근거. 복합 FK 유지.|
|13|CUSTODY_MOVEMENT|ARRIVAL_LINE_ID/RECEIPT_LINE_ID 유지|인수전환 외 이동은 확정상세 없음. 두 경로 일치 검증.|
|14|OUTBOUND_ORDER|SOURCE_SYSTEM 유지|외부 주문 원천; 엔진 명령 발신자와 별도.|
|15|OUTBOUND_LINE|WAREHOUSE_ID/OWNER_ID 유지(의도적 중복), PRODUCT_ID 유지|헤더에서 센터·화주를 유도 가능하나 주문상세의 K 및 복합 FK 검증에 사용. 요청/취소 누계는 별개.|
|16|OUTBOUND_CHECK|COMMITMENT_ID/FAIL_EVENT_ID? 유지|검수 대상 확보와 불합격 상태전환 사건은 별개. 후자는 미확정 제안.|
|17|SHIPMENT|OUTBOUND_ID/EVENT_ID 유지|단일 지시 귀속과 재고 반영 사건은 별개. 직접 FK는 V1.4 제안.|
|18|SHIPMENT_LINE|OUTBOUND_ID/OUTBOUND_LINE_ID/SLICE_ID 유지(의도적 중복)|헤더·지시·확보·구획 경로의 복합 FK 일치 강제. 제거 시 서비스 검증으로 대체해야 하므로 이번에는 유지.|
|19|SHIP_CHECK_USE|COMMITMENT_ID 유지(의도적 중복)|검수와 확정상세의 같은 확보를 복합 FK로 강제. 사용량은 독립 분할 사실.|
|20|WAREHOUSE_TASK|WAREHOUSE_ID/OWNER_ID/TASK_TYPE 유지|배정 묶음 및 업무 유형. 여러 상세에 공통.|
|21|WAREHOUSE_TASK_LINE|PRODUCT_ID 삭제|출발 구획의 상품이 불변. 작업 요청·완료·취소와 작업 근거는 독립. 완료량은 원장 재계산 가능 캐시.|
|22|STOCK_AVAIL_CTRL|K/UNALLOC_RESERVED_QTY 유지|잠금 단위 및 미할당 예약량 캐시. 경쟁 요청 직렬화 및 집계 비용 절감.|
|23|STOCK_SLICE|WAREHOUSE_ID/PRODUCT_ID/OWNER_ID/LOT_ID 유지|센터는 위치, 상품은 LOT에서도 유도 가능하지만 LOT 선택·K FK·업무 UK·구획 잠금·조회에 사용. 보유/할당량은 집계 캐시.|
|24|STOCK_COMMITMENT|K/SLICE_ID/COMMITMENT_STAGE 유지|K는 주문에서 유도 가능하나 미할당에도 필수, 양쪽 K 복합 FK에 사용. 단계는 권리의 의미로 위치 분류와 구분. OPEN_QTY는 이력 캐시.|
|25|STOCK_HOLD|COMMAND_ID/RELEASE_COMMAND_ID 삭제, HOLD_QTY/RELEASED_AT 유지|사건으로 명령 조회. 최초량·해제시각은 활성 보류량 조회 캐시. 해제시각=해제 사건 POSTED_AT 규약.|
|26|COMMAND_RECEIPT|SOURCE_SYSTEM/REQUEST_KEY/PAYLOAD_HASH/RESULT_DATA 유지|요청 멱등성과 원 응답. RESULT_DATA는 원 응답 재현용 스냅샷, 업무 원본 아님.|
|27|WORK_EVENT|SOURCE_SYSTEM 삭제, SOURCE_KEY 전역 UK, PAYLOAD_HASH 유지|명령 발신자 중복 제거. 사건 독립 해시, 귀속일자/반영시각, 원사건, 작업 근거는 별개. HOLD_QTY_DELTA는 보류변경이력 원본.|
|28|STOCK_LEDGER|SLICE_ID/COMMITMENT_ID 유지|비주문 수불에는 확보 없음. 복합 FK로 구획 일치 검증. QTY_DELTA는 원장 사실.|
|29|STOCK_COMMITMENT_TXN|TXN_TYPE 삭제, CREATED_AT/REASON_CODE 유지|유형은 사건에서 조회, 상세 사유와 생성시각은 독립 기술 감사 후보. 이벤트 반영시각과 동일하게 정의할 경우 CREATED_AT도 후속 제거 가능.|

### 향후 추가 제거 후보
- OUTBOUND_LINE의 센터/화주, STOCK_COMMITMENT.K, SHIPMENT_LINE의 세 컬럼, SHIP_CHECK_USE.COMMITMENT_ID는 정규화 논리 모델만 보면 유도 가능하다. 그러나 현재 복합 FK의 일치 검증 및 Oracle 접근 경로를 대체하지 않고 삭제하면 잘못된 참조가 허용된다. 별도 논리/물리 분리 비교 및 실제 실행계획을 거쳐 결정한다.
- STOCK_SLICE의 보유·할당량, 확보잔량, 미할당 예약량, 작업완료량, 보류량/해제시각은 계산 가능해도 실시간 업무 및 잠금 성능을 위한 의도적 캐시다. 일 수불 100만 행 규모에서 원장 전량 집계를 매 요청마다 수행하는 방식으로 일괄 변경하지 않는다. 성능 우위는 미측정이다.
- 헤더·상세 상태, 거래수량/환산수량, 업무일자/처리시각은 동일 값일 수 있으나 의미가 독립적이다. 두 시각이 정말 같은 의미로만 사용되는 것이 확인되면 추가 삭제할 수 있다.

## 4. SQL 조회 계약
```sql
SELECT T.TASK_LINE_ID,S.PRODUCT_ID,T.REQUEST_QTY
FROM WAREHOUSE_TASK_LINE T JOIN STOCK_SLICE S ON S.SLICE_ID=T.FROM_SLICE_ID;

SELECT E.EVENT_ID,C.SOURCE_SYSTEM,E.SOURCE_KEY
FROM WORK_EVENT E JOIN COMMAND_RECEIPT C ON C.COMMAND_ID=E.COMMAND_ID;

SELECT T.TXN_ID,E.EVENT_TYPE,T.QTY_DELTA
FROM STOCK_COMMITMENT_TXN T JOIN WORK_EVENT E ON E.EVENT_ID=T.EVENT_ID;

SELECT H.HOLD_ID,E.EVENT_TYPE,E.COMMAND_ID,E.HOLD_QTY_DELTA
FROM STOCK_HOLD H JOIN WORK_EVENT E ON E.HOLD_ID=H.HOLD_ID
WHERE H.HOLD_ID=:HOLD_ID;
```
엔진 실습 DDL에 호환 조회 VIEW 3개를 추가했다. 작업상품 조회는 전체 업무 테이블 구현 시 위 SELECT 적용. 이 VIEW들은 삭제한 물리 컬럼을 재생성하지 않는다.

## 5. 운영 전환 및 검증
기존 파일과 데이터는 삭제하지 않았다. V2.5 DDL은 빈 실습 스키마용이며 운영 ALTER/DROP 스크립트가 아니다. 운영 전환 전 원천키 정규화·길이·중복 검사, 작업상품과 출발 구획 일치, 보류의 등록/해제 명령과 사건 일치, 상세 TXN_TYPE과 사건 유형 일치 또는 의미 보존 매핑을 검증한다. 불일치 발견 시 임의 덮어쓰기 없이 원본 증빙 조사. 원천 출처가 요청 발신 시스템과 다른 사례는 정규키에 독립 출처 보존. 기존 API와 쿼리는 VIEW 또는 조인으로 전환 후 이전 컬럼 제거. LOCK/UK 충돌/롤백/복합 FK 및 인덱스 검증은 실제 Oracle 19c에서 별도 실행.

[[PRJ-001-Inventory-Engine-v2.5]], [[PRJ-001-Integrated-ERD-v2.2]], [[PRJ-001-EX-007-Full-Data-Simulation-v2.2]], [[PRJ-001-A8-v2.5-Check]], [[ADR-INV-002-A8-v2.5]] 참조.
