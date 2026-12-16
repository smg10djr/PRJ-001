---
project: PRJ-001
status: draft
baseline: A7-v2.6 / ERD-v2.3
decision: ADR-DEV-003
---
# 승인 정책에 따른 A7 설계 영향

[승인 원본](../30-decisions/ADR-DEV-003-WMS-Policies.md) · [기존 ERD](PRJ-001-Integrated-ERD-v2.3.md) · [재고 엔진](PRJ-001-Inventory-Engine-v2.6.md) · [예외 시험](../40-tasks/PRJ-001-EX-008.md)

아래 관계도는 기존 논리 모델 중 이번 결정과 관련된 부분만 표시한다. 실행본 비교 기준은 fab902f다. 신규 테이블 및 물리 키를 확정하지 않는다.

## POL-06 · POL-08 · 전표와 트랜잭션

```mermaid
erDiagram
    RECEIPT ||--o{ RECEIPT_LINE : "인수 명세"
    WORK_EVENT o|--o| RECEIPT_LINE : "확정 반영"
    COMMAND_RECEIPT ||--o{ WORK_EVENT : "명령 실행"
    WORK_EVENT ||--o{ STOCK_LEDGER : "수량 증감"
```

기존 논리 관계는 1:N을 허용한다. 현재 create_receipt는 상세 번호 1로 한 건을 생성한다. 다건 확정에서는 헤더를 한 번 생성하고 상세 번호를 전표 안에서 유일하게 부여해야 한다. 모든 상세의 검수 잔여량과 인수 가능량을 잠금 후 다시 확인한다. 같은 검수에 여러 상세가 연결되면 요청량을 합산해 검사한다.

전표 안의 두 번째 상세가 실패하면 첫 번째 상세의 사건·원장·잔액·요청 성공 기록까지 원복한다. 현재 Executor.batch는 항목별 커밋 후 첫 오류에서 중단하므로 전표별 계속 처리와 실패 결과 집계가 추가로 필요하다. 전표별 재전송 키는 유지한다.

## POL-01~05 · 예약, 부족, 복귀와 보류

```mermaid
erDiagram
    LOT o|--o{ OUTBOUND_LINE : "지정 조건"
    OUTBOUND_LINE ||--o{ STOCK_COMMITMENT : "확보"
    LOT o|--o{ STOCK_SLICE : "실재고 LOT"
    STOCK_SLICE o|--o{ STOCK_COMMITMENT : "할당 구획"
    STOCK_SLICE ||--o{ STOCK_HOLD : "부분 보류"
    STOCK_COMMITMENT o|--o{ WAREHOUSE_TASK_LINE : "피킹 근거"
```

- POL-01과 POL-02. ERD의 REQUIRED_LOT_ID는 SQLite 실행 DDL과 지시 입력에 없다. 지정 조건은 지시 상세에서 보존한다. 구획이 정해지기 전에도 동일 LOT 선예약 잔량과 전체 상품 가용을 함께 판정해야 한다. 일반 할당이 지정 예약분을 잠식하지 않도록 시험한다.
- POL-03. 잔여 작업 취소와 주문 감량은 별개다. 피킹 70개, 부족 10개이면 이미 피킹한 70개는 유지한다. 의심 수량을 가용에서 제외하고 잔여 10개의 해제·재할당·담당자 대기 위치를 추적한다. 재할당으로 기존 주문량을 늘리지 않는다.
- POL-04. 예약 해제는 확보만 감소한다. 할당을 미할당으로 되돌리면 확보 합은 불변이다. 실물 복귀는 출고대기 구획 감소와 보관구획 증가를 한 거래에서 처리한다. 취소한 검수량은 다시 반출에 쓸 수 없다.
- POL-05. 비가용 상태 구획은 가용 계산에서 제외한다. 적격 구획은 보유량에서 할당과 활성 보류를 차감하고 상품 미할당 예약은 한 번만 차감한다.

## POL-07 · POL-09 · POL-10

|관심사|현행과 차이|설계 제안|
|---|---|---|
|마감|재고 명령은 BE_PERIOD를 검사하지만 전표 경로에 미인수 반송·반출검수 누락이 있다.|신규 변경 전에 귀속 업무일과 상태를 공통 검사한다. 이미 성공한 동일 요청은 재반영하지 않는다.|
|대사|누적 원장 합산과 거래 검증이 결합돼 있다.|독립 대사의 검출력을 먼저 입증한다. 불일치만으로 어느 쪽이 틀렸는지 단정하지 않는다.|
|엔진|여러 Action이 실행기 내부 상태를 공유한다.|입력·출력 계약과 전표 단위 트랜잭션을 명시하고 승인된 Action만 호출한다.|

SQLite에서 기능·실패 원복을 검증하고 PostgreSQL 전환 후 동일 상품 경쟁, 마감 대기와 교착을 별도 세션에서 검증한다.
