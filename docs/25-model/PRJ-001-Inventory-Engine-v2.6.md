---
project: PRJ-001
engine: A7
version: '2.6'
status: design-revised-pending-oracle-validation
stack: [Oracle 19c, Rails 8]
---
# A7 V2.6 — 통합 재고변경원장

> **2026-12-17 물리 설계 보완** · [ADR-DEV-004](../30-decisions/ADR-DEV-004-SQLite-Indexes.md)에 따라 LOT 없는 재고구획과 미할당 확보에 부분 유일 인덱스, 활성 보류에 조회 인덱스를 적용한다. ERD의 관계와 키 컬럼은 유지한다. 트리거 28개는 기각했다. DB 기준은 [SQLite → PostgreSQL](../30-decisions/ADR-DEV-002-SQLite-PostgreSQL.md)이다.

기준: 기존 A8 V2.5 설계서, 통합 ERD V2.2, EX-007 V2.2, Oracle DB-002 신규 스키마 DDL. 사용자가 요청한 STOCK_LEDGER + STOCK_COMMITMENT_TXN 통합을 신규 설계 기준으로 반영한다. 기존 A8의 사건 헤더:원장 상세 구조와 ERP 확장 가능성은 유지한다. 추가 엔터티 통합은 별도 제안이다.

![[PRJ-001-A7-v2.6-ERD.svg]]

## 1. 7개 엔터티
| 엔터티 | PK | 역할 |
|---|---|---|
| COMMAND_RECEIPT | COMMAND_ID | 요청 단위 멱등성, 결과 |
| WORK_EVENT | EVENT_ID | 확정된 사건, 원천 사건 유일키, 보류 증감 |
| STOCK_LEDGER | EVENT_ID, LEG_NO | 보유·확보 증감 원장 |
| STOCK_SLICE | SLICE_ID | 구획별 보유·할당 현재량 |
| STOCK_COMMITMENT | COMMITMENT_ID | 주문·구획별 확보 현재량 |
| STOCK_AVAIL_CTRL | K | 미할당 예약 및 잠금 |
| STOCK_HOLD | HOLD_ID | 활성 보류 및 최초 보류량 |

K=(WAREHOUSE_ID, OWNER_ID, PRODUCT_ID). 기존 V2.5의 5개 제거 컬럼 및 의도적 복합 FK, 현재량 캐시, 전역 사건키, 전량 해제 정책 유지. 신규 물리 원장은 0..N, 보유/확보 증감 사건은 필수 1..N. 보류/해제는 기존대로 사건 속성만 기록한다. 통합 ERD [[PRJ-001-Integrated-ERD-v2.3]].

## 2. 통합 원장 Grain
한 업무 사건에서 한 구획 및/또는 한 주문 확보를 대상으로 발생한 부호 있는 변경 한 행. 서로 다른 구획·주문·LOT의 증감을 한 행으로 합치지 않는다. 하나의 사건이 여러 주문·상품·구획을 변경하면 여러 행. 보유와 확보의 증감은 별개 수량이며 항상 같지는 않다. 피킹/출고 정상 사례에서는 동일 수량을 함께 변경한다.

| 컬럼 | 타입 후보 | 의미 |
|---|---|---|
| EVENT_ID | NUMBER(19) NOT NULL | PK 구성, 사건 FK |
| LEG_NO | NUMBER(10) NOT NULL | PK 구성, 사건 안의 순번 |
| SLICE_ID | NUMBER(19) NULL 허용 | 구획 FK. 미할당 예약에서만 NULL 가능 |
| COMMITMENT_ID | NUMBER(19) NULL 허용 | 확보 FK. 확보 증감에서 필수 |
| ON_HAND_DELTA | NUMBER(18,3) NOT NULL DEFAULT 0 | 보유 증감 |
| COMMITMENT_DELTA | NUMBER(18,3) NOT NULL DEFAULT 0 | 확보 증감 |
| REASON_CODE | VARCHAR2(40) NULL 허용 | 기존 확보 이력 사유 보존 |
| COMMITMENT_RECORDED_AT | TIMESTAMP(6) 조건 필수 | 기존 확보 이력 CREATED_AT 보존; 신규 기록은 확보 증감 시 설정 |

기존 확보이력 TXN_ID/SEQ_NO는 새 (EVENT_ID,LEG_NO)로 대체. 이미 외부 참조가 있다면 구→신 식별자 대응표를 보존하고 API/참조 FK 전환 전 확인. 마이그레이션 시 레거시 행 사유·시각이 다르거나 대응이 모호하면 별도 행으로 보존한다. 같은 순번 또는 같은 수량만으로 자동 병합하지 않는다. EX-007은 각 사건·확보·구획에 유일한 대응이 증명되므로 6쌍을 병합했다. 실제 운영 자료의 일치 및 정보 보존은 별도 검사.

## 3. 발생 규약
| 업무 | 보유 증감 | 확보 증감 | 원장 예시 |
|---|---|---|---|
| RECEIPT | + | 0 | S1, NULL, +90, 0 |
| PUTAWAY/MOVE (자유재고) | -/+ | 0 | S1 -60/0, S2 +60/0 |
| RESERVE | 0 | + | NULL, C0, 0, +80 |
| UNRESERVE | 0 | - | NULL, C0, 0, -80 |
| ALLOCATE | 0 | -/+ | NULL C0 0/-80, S2 C1 0/+80 |
| DEALLOCATE | 0 | -/+ | S2 C1 0/-80, NULL C0 0/+80 (미할당으로 복귀하는 경우) |
| PICK | -/+ | -/+ | S2 C1 -50/-50, S3 C2 +50/+50 |
| SHIP | - | - | S3 C2 -30/-30 |
| HOLD/RELEASE_HOLD | 없음 | 없음 | 원장 없음, WORK_EVENT 보류 증감 |
| ADJUST_IN/OUT (자유재고) | +/- | 0 | 실제 수량차 |
| RETURN_TO_STOCK/REVERSE | 실제 변경 | 필요시 | 기존 후속 정책 보존 |

보유·확보가 모두 0인 행 금지. 확보 FK가 있는 원장의 구획은 확보 구획과 NULL까지 일치해야 한다. Oracle 복합 FK는 NULL 성분이 있으면 참조 검사를 건너뛸 수 있으므로 COMMITMENT_ID 단독 FK도 필요하고 NULL-safe 검증을 잠금 아래 수행한다. 양수·음수의 업무 유형별 허용 조건 및 K/상품/LOT/주문/작업 근거 일치는 서비스에서 강제한다. FK/CHECK만으로 다행 합계의 무결성까지 보장할 수 없다.

## 4. 현재량 및 가용 불변식
- STOCK_SLICE.ON_HAND_QTY = 기초 + 해당 SLICE_ID의 ON_HAND_DELTA 합. 원장 보유 조회는 0 제외.
- STOCK_COMMITMENT.OPEN_QTY = 기초 + 해당 COMMITMENT_ID의 COMMITMENT_DELTA 합. 잔량 0행 유지, 구획/단계 불변.
- STOCK_SLICE.ALLOCATED_QTY = 그 구획의 ALLOCATED/PICKED 확보 잔량합. STOCK_AVAIL_CTRL.UNALLOC_RESERVED_QTY = K 미할당 확보 합.
- 0<=할당, 활성 보류, 보유; 할당+활성보류<=보유. 신규 가용=적격 STORAGE/AVAILABLE 구획 자유량 합-K 미할당. 음수 원값은 부족 경고, 새 예약 차단.
- 주문 유효 출고+취소+열린 확보<=지시량. 검수 사용량과 인수 전 실물 및 작업수량 기존 제약 유지. 이동 균형은 동일 K·LOT·상태 등 허용 식별 범위별 검증하며 피킹은 동일 주문 기준도 확인.

## 5. 공통 Action 처리
`APPLY_STOCK_CHANGE`는 엔진의 내부 기본 연산. 사용자가 직접 임의의 delta를 입력해서 원장을 쓰지 않는다. 업무 Action(예: PICK)이 잠금 아래 검증 후 출발/도착 확보와 원장행을 생성하고 내부 연산 호출. 원장행은 사건별 확정 후 불변. 각 PK별 delta를 합산해 동일 구획과 확보 행을 필요한 만큼만 갱신. 순서: 명령 확보→마감 통제(후속)→K 정렬 잠금→업무 전표→구획 정렬→확보→작업/검수/보류→이벤트·원장/캐시/업무상태→결과→커밋. 실패 시 전부 롤백. 일괄 집계 갱신은 잠금과 검증을 생략할 근거가 아니다. 신규 구획·확보 충돌은 UK 및 정해진 재시도 규약 적용. 기존 1:N 명령/사건 관계 유지.

## 6. 조회 및 물리 모델
`V_STOCK_LEDGER`는 ON_HAND_DELTA<>0을 기존 QTY_DELTA로 투영. `V_STOCK_COMMITMENT_TXN`은 COMMITMENT_DELTA<>0을 QTY_DELTA로 투영. 조회 전용; 이전 TXN_ID 및 SEQ_NO 인터페이스와 동일한 계약이라고 간주하지 않는다. 신규 스키마 초안 `db003/A7-v2.6/01_schema.sql` 및 `02_event_checks.sql`. 7 엔진 테이블 + 외부 테스트 대역 6개. 공통작업 FK는 기존 테스트 대역에 없어 제외. 실제 Oracle DDL 컴파일 및 인덱스·파티션·성능·동시성 검증 전. 운영 DB용 DROP/ALTER 스크립트 아님.

## 7. 검증 및 승인 범위
[[PRJ-001-EX-007-Full-Data-Simulation-v2.3]]: 기존 20단계, 11개 사건, 원장 14행(보유 투영 11, 확보 투영 9, 동시변경 6), 28개 테이블 최종 78행, 보유/가용 10. [[PRJ-001-A7-v2.6-Check]]. 추가 통합 후보는 [[PRJ-001-DM-005-Minimal-Entity-Review-v1.0]]. 반입 V1.2 유지, 반출 V1.4 및 공통작업 제안 유지. 취소/부족/복귀, 역분개, 마감, ERP 회계는 미확정.
