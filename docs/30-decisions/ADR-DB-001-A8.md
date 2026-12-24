---
project: PRJ-001
id: ADR-DB-001-A8
status: accepted
version: "1.0"
decision_date: 2026-12-15
scope: inventory-engine-storage-architecture
selected_model: A8
stack: [Oracle 19c, Rails 8]
implementation_status: pending_verification
tags: [PRJ-001, ADR, WMS, inventory, A8]
---
# ADR-DB-001-A8 — 공통 재고 엔진 8개 테이블 채택

## 결정

2026-12-15 사용자 결정: A안(8개 물리 테이블)을 채택한다. ERP 연계 시 유연성을 중시한다.

근거 자료: [[PRJ-001-DB-001-Oracle-Physical-Model-v1.0]], [[PRJ-001-Inventory-Engine-Simplification-v2.3]], [[PRJ-001-DB-001-Check]]. 기존 비교 문서는 이 결정의 근거로 보존한다. B7은 비교·실험용이며 신규 운영 구현 대상이 아니다.

## 채택 범위

| 엔터티 | 한 행의 의미 | 식별자 |
|---|---|---|
| STOCK_SLICE | 한 재고구획의 식별정보 및 현재고 | SLICE_ID |
| WORK_EVENT | 반영된 재고변동 사건 한 건 | EVENT_ID |
| STOCK_LEDGER | 사건 내 한 구획의 부호 수량 증감 | EVENT_ID, LEG_NO |
| STOCK_COMMITMENT | 주문상세와 구획(미할당 시 NULL)별 확보잔량 | COMMITMENT_ID |
| STOCK_COMMITMENT_TXN | 확보 행의 수량 증감 이력 | TXN_ID |
| STOCK_AVAIL_CTRL | 센터·화주·상품 K 단위 가용 통제 및 미할당량 | WAREHOUSE_ID, OWNER_ID, PRODUCT_ID |
| STOCK_HOLD | 구획별 재고 사용제한 사실 | HOLD_ID |
| COMMAND_RECEIPT | 명령 접수, 멱등키 및 처리결과 | COMMAND_ID |

- STOCK_SLICE와 STOCK_BALANCE를 통합한다. V_STOCK_BALANCE는 조회 계약이다.
- RESERVATION과 ALLOCATION을 STOCK_COMMITMENT로 통합한다. UNALLOCATED, ALLOCATED, PICKED 단계별 잔량을 관리한다. 기존 할당의 의미(피킹 후에도 주문 귀속 유지)를 보존한다.
- WORK_EVENT와 STOCK_LEDGER는 분리한다. V_STOCK_LEDGER는 두 테이블의 조회 VIEW이며, 원장의 물리 저장을 대체하지 않는다.
- COMMAND_RECEIPT와 WORK_EVENT의 관계는 1:0..N이다. 실제 수량변동 사건은 하나 이상의 원장행을 가진다. 예약만 하는 명령은 원장행을 생성하지 않는다.

```mermaid
erDiagram
    STOCK_AVAIL_CTRL ||..o{ STOCK_SLICE : scope
    STOCK_AVAIL_CTRL ||..o{ STOCK_COMMITMENT : scope
    STOCK_SLICE o|..o{ STOCK_COMMITMENT : occupancy
    STOCK_SLICE ||..o{ STOCK_HOLD : restriction
    COMMAND_RECEIPT ||..o{ WORK_EVENT : execution
    WORK_EVENT ||--|{ STOCK_LEDGER : movements
    STOCK_SLICE ||..o{ STOCK_LEDGER : slice
    STOCK_COMMITMENT o|..o{ STOCK_LEDGER : attribution
    STOCK_COMMITMENT ||..o{ STOCK_COMMITMENT_TXN : history
    COMMAND_RECEIPT ||..o{ STOCK_COMMITMENT_TXN : command
    WORK_EVENT o|..o{ STOCK_COMMITMENT_TXN : event
```

## 선택 이유와 비용

A8은 한 사건에서 여러 구획·상품의 증감을 묶어 처리할 수 있다. SHIPMENT 헤더의 사건 연결을 보존하기 쉽고, 생산 원재료 소비·완제품 및 부산물 입고와 같은 ERP 확장 시 1:N 구조를 재사용할 수 있다. 단, 생산 LOT 계보, 원가 및 회계 모델은 별도 설계가 필요하다. 서로 다른 상품의 수량을 단순 합산해 보존 여부를 판정해서는 안 된다.

B7은 일반 이동에서 저장행이 적지만 단일 출발·도착 쌍을 넘어서는 사건의 분할·묶음과 확정전표 연결 변경이 필요하다. A8은 원장 INSERT 및 인덱스 유지 비용이 더 발생할 수 있으며 대용량 성능은 실측한다.

## 후속 반영 범위

- 통합 ERD-005의 엔진 모델을 A8 기준으로 파생 개정한다. 기존 31개 기본 범위에서 2개 물리 테이블 감소(29개 후보)이며, 취소·실사·마감 및 ERP 확장은 별도 산정한다.
- 반입 V1.2 승인 사실과 관계를 보존한다. RECEIPT_LINE.EVENT_ID 유지.
- 반출 V1.3의 SHIPMENT.EVENT_ID 관계를 유지하는 방향으로 상세 개정한다. OUTBOUND_CHECK, SHIPMENT_LINE, WAREHOUSE_TASK_LINE 및 원장의 할당 참조를 COMMITMENT_ID로 전환하는 방안을 검증한다. 기존 승인 문서를 자동 덮어쓰지 않는다.
- DB-001 패키지의 db001/A8/01_schema.sql을 물리 모델 검증 출발점으로 사용한다. 기준정보 및 OUTBOUND_LINE 테스트 대역 6개를 포함하므로 실습 스키마는 14개 물리 테이블이다.
- Rails 서비스는 A8 Posting 구현만 개발 대상으로 한다. 업무 서비스는 재고 엔진을 통해 변경하며 현재고를 직접 수정하지 않는다.

## 승인 경계 및 구현 전 검증

이번 승인은 A8 저장 아키텍처의 선택에 한정한다. 전체 운영 DDL·잠금순서·업무정책·성능을 승인한 것은 아니다. DB-001의 SQLite 호환 검증은 12단계 시나리오에 통과했으나 Oracle 19c 실행 검증은 남아 있다.

- [ ] Oracle 19c DDL 및 복합 UK/FK 검증 (NULL 포함)
- [ ] DB-002 과예약, 동일 구획 동시 생성, 멱등키 충돌, 롤백 및 잠금 순서 시험
- [ ] 원장과 현재고, 확보이력, 가용제어행 대사
- [ ] 부분 역분개 한도, 분할 출고 검수 소진, 피킹 취소 및 미복귀 귀속
- [ ] 500만 재고구획·일 수불 100만 행 부하 및 조회 성능 실측


2026-12-25 사용자 결정: 대용량 테스트는 지금 하지 않는다. 개발이 전부 완료되고 일반 테스트를 마친 뒤에 실시한다.
- [ ] Rails 8 Oracle 어댑터와 트랜잭션 검증

로컬 저장 권장 위치: `docs/30-decisions/ADR-DB-001-A8.md`. 파일명은 기존 ADR 번호와 충돌하지 않도록 이번에 제안한 이름이다.
