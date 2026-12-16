---
project: PRJ-001
id: PRJ-001-INV-002
version: '2.5'
status: revised-design-pending-physical-validation
implementation_status: pending-oracle-validation
engine: A8
stack: [Oracle 19c, Rails 8]
---
# 공통 재고관리 엔진 A8 V2.5 — 사건 중심 모델

기준: [[ADR-DB-001-A8]], [[ADR-INV-002-A8-v2.4]], [[ADR-INV-002-A8-v2.5]], [[PRJ-001-Inventory-Engine-Simplification-v2.3]], [[PRJ-001-DB-001-Oracle-Physical-Model-v1.0]]. V2.3 비교본과 DB-001 실험 결과는 변경 이력으로 보존한다. 이 문서는 신규 설계 기준이며 운영 DB 검증 완료를 뜻하지 않는다.

## 1. 관리 범위와 책임
확정 재고의 보유량, 구획, 확보 권리 또는 사용 제한을 변경하는 모든 성공 사건을 WORK_EVENT에 기록한다. 반입예정, 도착, 인수 전 실물이동, 검사 판정, 작업지시 자체, 마스터 변경은 확정 재고 상태가 변하지 않는 한 범위 밖이다. 검수 불합격으로 재고상태가 바뀌면 별도 상태전환 사건을 생성한다. 재고 엔진 외부 업무 전표는 독립 유지한다.

| 엔터티 | PK | 한 행의 의미 | 핵심 속성·제약 |
|---|---|---|---|
| COMMAND_RECEIPT | COMMAND_ID | 멱등 요청 | SOURCE_SYSTEM+REQUEST_KEY UK, PAYLOAD_HASH, RESULT_DATA, CREATED_AT |
| WORK_EVENT | EVENT_ID | 확정된 재고 상태 변경 사건 | COMMAND_ID 필수, EVENT_TYPE, SOURCE_KEY 전역 UK, 사건 PAYLOAD_HASH, EFFECTIVE_DATE, POSTED_AT, ORIGINAL_EVENT_ID?, TASK_LINE_ID?, HOLD_ID?, HOLD_QTY_DELTA? |
| STOCK_LEDGER | EVENT_ID+LEG_NO | 구획의 보유 증감 | SLICE_ID 필수, COMMITMENT_ID?, QTY_DELTA 비영 |
| STOCK_SLICE | SLICE_ID | 식별 조건 및 현재고 | K, LOCATION_ID, LOT_ID?, STOCK_STATUS, ON_HAND_QTY, ALLOCATED_QTY, CREATED_AT, UPDATED_AT |
| STOCK_COMMITMENT | COMMITMENT_ID | 주문상세·구획별 확보잔량 | OUTBOUND_LINE_ID, K, SLICE_ID?, COMMITMENT_STAGE, OPEN_QTY |
| STOCK_COMMITMENT_TXN | TXN_ID | 사건별 확보 증감 | EVENT_ID 필수, SEQ_NO, COMMITMENT_ID 필수, QTY_DELTA, REASON_CODE?, CREATED_AT; UK(EVENT_ID,SEQ_NO) |
| STOCK_AVAIL_CTRL | WAREHOUSE_ID+OWNER_ID+PRODUCT_ID | 가용 통제행 K | UNALLOC_RESERVED_QTY |
| STOCK_HOLD | HOLD_ID | 한 구획의 보류 및 해제 상태 | SLICE_ID, HOLD_QTY, HOLD_REASON, RELEASED_AT? |

K=(WAREHOUSE_ID,OWNER_ID,PRODUCT_ID). 물리 테이블 8개 유지. V_STOCK_LEDGER는 물리 원장과 이벤트의 조회 계약이지 원장 대체가 아니다. V_STOCK_BALANCE는 현재고 조회 계약이다.

## 2. ERD
```mermaid
erDiagram
    COMMAND_RECEIPT ||..o{ WORK_EVENT : 요청실행
    WORK_EVENT ||--o{ STOCK_LEDGER : 보유증감
    WORK_EVENT ||..o{ STOCK_COMMITMENT_TXN : 확보증감
    STOCK_HOLD o|..o{ WORK_EVENT : 보류해제
    STOCK_SLICE ||..o{ STOCK_LEDGER : 구획
    STOCK_COMMITMENT o|..o{ STOCK_LEDGER : 주문귀속
    STOCK_COMMITMENT ||..o{ STOCK_COMMITMENT_TXN : 변경이력
    STOCK_SLICE o|..o{ STOCK_COMMITMENT : 점유
    STOCK_SLICE ||..o{ STOCK_HOLD : 제한
    STOCK_AVAIL_CTRL ||..o{ STOCK_SLICE : 관리범위
    STOCK_AVAIL_CTRL ||..o{ STOCK_COMMITMENT : 관리범위
    WORK_EVENT o|..o{ WORK_EVENT : 원사건
```
![[PRJ-001-A8-v2.5-ERD.svg]]
WORK_EVENT → 원장은 0..N; 수불 사건에 한해서 1..N을 강제한다. 확보이력은 사건을 반드시 참조한다. 보류 한 건은 초기 전량해제 정책상 HOLD 1건과 RELEASE_HOLD 최대 1건을 가진다. 명령은 여러 사건을 묶을 수 있다.

## 3. 사건별 상세 발생 규약
| 유형 | 물리 원장 | 확보 이력 | 보류 증감 |
|---|---|---|---|
| RECEIPT | + | 없음 | 없음 |
| PUTAWAY, MOVE | -/+ | 일반 자유재고는 없음 | 없음 |
| RESERVE, UNRESERVE | 없음 | +/- | 없음 |
| ALLOCATE, DEALLOCATE | 없음 | 단계 간 -/+ | 없음 |
| PICK | -/+ | 출발/도착 -/+ | 없음 |
| SHIP | - | - | 없음 |
| HOLD, RELEASE_HOLD | 없음 | 자유재고 기준 없음 | + / - |
| RETURN_TO_STOCK, ADJUST_IN, ADJUST_OUT, REVERSE | 실제 구획 증감 | 필요시 | 별도 정정 정책 필요 |

수불이 없는 사건에 0수량 원장행을 생성하지 않는다. 예약→할당은 보유량과 전체 확보량이 불변이다. 할당된 재고 보류는 할당 해제 등 추가 사건과 함께 원자적으로 처리하는 후속 설계 대상이다. 서로 다른 상품의 수량을 합산해 이동 균형을 판단하지 않는다.

## 4. 보류 이력 및 확보 이력 규칙
- STOCK_COMMITMENT_TXN의 COMMAND_ID를 제거하는 설계로 통일한다. 기존 SEQ_NO 이름은 유지하되 이벤트 내부 순번으로 변경한다. 명령은 WORK_EVENT.COMMAND_ID에서 조회한다.
- 보류는 WORK_EVENT.HOLD_ID 및 HOLD_QTY_DELTA로 기록한다. HOLD는 양수, RELEASE_HOLD는 음수, 나머지 사건은 두 속성 NULL. 같은 보류의 생성/해제는 각 최대 1건. HOLD_QTY는 최초 수량을 보존하고 RELEASED_AT NULL이면 활성이다. 전량 해제 시 delta=-HOLD_QTY. 부분 해제·재보류는 후속 정책이며 새 보류는 새 HOLD_ID.
- STOCK_HOLD.COMMAND_ID 및 RELEASE_COMMAND_ID를 제거한다. HOLD/RELEASE_HOLD 사건에서 명령을 조회한다. RELEASED_AT은 활성 보류 조회용 캐시로 유지하며 해제 사건 POSTED_AT과 동일한 값을 한 트랜잭션에서 기록한다. HOLD_QTY는 최초 보류량이자 활성량 조회용 스냅샷이다.
- WORK_EVENT.SOURCE_SYSTEM 제거: 명령의 원천 시스템을 조인한다. SOURCE_KEY는 원천 사건의 전역 고유 정규 키(예: WMS:E01)로 변경, UK(SOURCE_KEY). 원천 시스템명에 콜론을 허용하지 않는 인코딩 규약을 적용하고 원천 사건 ID는 재시도 시 불변이어야 한다. 중계 사건의 독립 출처는 정규 키에 보존하며 요청 발신자와 혼동하지 않는다. 사건 PAYLOAD_HASH는 명령 해시와 다른 사건 자체의 정규화 내용 해시로 정의한다.
- STOCK_COMMITMENT_TXN.TXN_TYPE 제거: 공통 사건 EVENT_TYPE을 조인하고 세부 증감 방향은 QTY_DELTA 및 확보 단계로 구분한다. 하나의 사건에 독립적인 다른 유형의 확보 변경을 혼합하지 않는다.
- WORK_EVENT 및 이력은 확정 후 불변. 단순 삭제·수정 금지. 보류의 정정·역분개, 마감 후 정정 등은 별도 설계.

## 5. 불변식
1. 기초+수불 합=구획 보유량. 보유/할당>=0, 할당<=보유.
2. 구획별 ALLOCATED/PICKED 확보합=구획 ALLOCATED_QTY. 미할당만 구획 NULL. 구획 식별조건 및 확보 귀속 불변, 0행 보존. UK는 STOCK_SLICE(K,LOCATION_ID,LOT_ID,STOCK_STATUS), STOCK_COMMITMENT(OUTBOUND_LINE_ID,SLICE_ID).
3. 확보이력 증감합=각 확보 OPEN_QTY. K별 미할당합=제어행 UNALLOC_RESERVED_QTY.
4. 보류 이벤트 합=활성 보류량. 활성 보류+할당<=보유. 보류 수량은 확보와 중복하지 않는다.
5. 신규 가용=할당가능 위치 AVAILABLE 구획의 (보유-할당-활성보류) 합 - K 미할당 예약. 원값 음수는 경고·신규 확보 차단.
6. 주문의 유효 출고+취소+확보잔량<=지시량. 검수 사용량은 유효 합격량 이내. 기존 반입·반출 복합 FK 유지.
7. 성공한 엔진 명령에는 1개 이상 사건(무변경 성공 명령은 예외로 명시)과 결과가 함께 존재한다. 동일 요청 키+해시 재시도는 기존 결과 반환, 해시 불일치는 거절. 사건의 전역 SOURCE_KEY UK로 서로 다른 요청키에서 유입된 동일 사건의 재반영도 차단한다. 충돌 시 기존 사건 해시 비교 및 명령 전체 롤백/기존 결과 처리 규약은 DB-002에서 확정한다.

## 6. 트랜잭션 및 Oracle 물리 모델
명령 확보 → 마감 통제(도입 시) → K 정렬 잠금 → 업무 전표 → 구획 정렬 잠금 → 확보 → 작업·검수·보류 → 사건/원장/이력 및 상태 변경 → 명령 결과 갱신 → COMMIT. 보류 생성은 HOLD FK 때문에 보류 행 생성 뒤 사건 삽입. 하나라도 실패하면 동일 트랜잭션 ROLLBACK. 유일키 충돌과 동시성은 DB-002에서 실측한다. 사건별 자식행 개수는 단순 FK/CHECK로 강제할 수 없어 서비스 종료 전 검증 및 대사 필요.

DB-001 A8 DDL의 V2.5 신규 빈 스키마용 개정 초안은 `db002/A8-v2.5/01_schema.sql`. TASK_LINE_ID는 기존 DB-001 엔진 실습에는 공통작업 테스트 대역이 없어 제외되며 통합 모델의 FK 후보는 유지한다. 기존 업무 DB에 바로 적용하는 마이그레이션이 아니다. 기존 비수불 이력이 있다면 원 명령과 원본 증빙으로 사건을 백필하고 중복·누락 대사 후 EVENT_ID NOT NULL/UK를 적용해야 한다. 보류·해제 사건은 각각 원 명령·시각·수량에 근거하여 백필한다. V2.4→V2.5 전환 시 SOURCE_KEY 정규화/충돌 검증, 제거 컬럼과 관계의 일치 검증 및 데이터 보존 후 전환한다. 운영 이력 증빙이 없다면 임의 생성하지 않는다.

## 7. 예제 및 다음 단계
[[PRJ-001-EX-007-Full-Data-Simulation-v2.2]]의 E08 예약, E09 할당, E10 보류, E11 해제 추가. 기존 E01~E07 유지. 20단계 수량은 동일, 중복 컬럼 5개 제거, 사건 11행, 원장 11행, 확보이력 9행, 보류 1행, 명령 11행. 전체 ERD는 [[PRJ-001-Integrated-ERD-v2.2]]. 검증: [[PRJ-001-A8-v2.5-Check]].

Oracle 19c·Rails 8 실행 미검증. 500만 구획, 일 수불 100만 행의 이벤트 추가 INSERT·인덱스 비용 실측 필요. 반출 V1.4, 공통 작업, 취소/복귀, 실사, 마감은 기존 승인 경계를 유지한다.
