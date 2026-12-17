---
project: PRJ-001
id: PRJ-001-SQLite-Schema-ERD
status: generated
source: app/prj001/db/*.sql
generator: tools/schema_erd.py
---
# PRJ-001 SQLite 스키마 ERD (자동 생성)

> 이 문서는 `python3 tools/schema_erd.py` 가 만든다. **직접 고치지 않는다.** DDL이 바뀌면 다시 실행하고, `--check` 로 문서와 DDL이 같은지 확인한다.
> 입력은 `app/wms/lib/wms/engine_schema.rb` 와 같은 순서의 DDL `01_schema.sql` → `02_lab.sql` → `03_masters.sql` → `07_documents.sql` → `10_shipping.sql` → `12_ex007.sql` → `15_count_evidence.sql` → `16_auth.sql` 이다. `03_seed`·`bridge` 등 단계 시험용 파일은 넣지 않는다.
> 관계선은 SQLite가 인식한 외래키 그대로다. `||` 는 필수, `|o` 는 NULL 허용 외래키, 라벨은 FK 컬럼이다. `UK` 는 단일 컬럼 유일 제약만 표시한다(복합 UK·부분 인덱스는 DDL 참고).
> 설계 기준 ERD는 [통합 ERD V2.4](PRJ-001-Integrated-ERD-v2.4.md), 엔진 구조 설명은 [재고 엔진 내부 구조도](PRJ-001-Engine-Structure.md) 를 본다.

테이블 37개 (엔진 테이블 7개 포함), 뷰 17개.

## 1. 엔진 핵심 (재고 원장·잔액·확보·보류)

```mermaid
erDiagram
    COMMAND_RECEIPT {
        int command_id PK
        text source_system
        text request_key
        text payload_hash
        text result_data "null"
        datetime created_at
    }
    WORK_EVENT {
        int event_id PK
        int command_id FK
        text source_key UK
        text payload_hash
        text event_type
        date effective_date
        datetime posted_at
        int original_event_id FK "null"
        int hold_id FK "null"
        decimal_18_3 hold_qty_delta "null"
        int task_line_id FK "null"
    }
    STOCK_LEDGER {
        int event_id PK, FK
        int leg_no PK
        int slice_id FK "null"
        int commitment_id FK "null"
        decimal_18_3 on_hand_delta
        decimal_18_3 commitment_delta
        text reason_code "null"
        datetime commitment_recorded_at "null"
    }
    STOCK_SLICE {
        int slice_id PK
        int warehouse_id FK
        int owner_id FK
        int product_id FK
        int location_id FK
        int lot_id FK "null"
        text stock_status
        decimal_18_3 on_hand_qty
        decimal_18_3 allocated_qty
        datetime created_at
        datetime updated_at
    }
    STOCK_COMMITMENT {
        int commitment_id PK
        int outbound_line_id FK
        int warehouse_id FK
        int owner_id FK
        int product_id FK
        int slice_id FK "null"
        text commitment_stage
        decimal_18_3 open_qty
    }
    STOCK_AVAIL_CTRL {
        int warehouse_id PK, FK
        int owner_id PK, FK
        int product_id PK, FK
        decimal_18_3 unalloc_reserved_qty
    }
    STOCK_HOLD {
        int hold_id PK
        int slice_id FK
        decimal_18_3 hold_qty
        text hold_reason
        datetime released_at "null"
    }
    BE_PERIOD {
        date business_day PK
        text status
    }
    STOCK_HOLD |o--o{ WORK_EVENT : "hold_id"
    WORK_EVENT |o--o{ WORK_EVENT : "original_event_id"
    COMMAND_RECEIPT ||--o{ WORK_EVENT : "command_id"
    STOCK_COMMITMENT |o--o{ STOCK_LEDGER : "commitment_id,slice_id"
    STOCK_COMMITMENT |o--o{ STOCK_LEDGER : "commitment_id"
    STOCK_SLICE |o--o{ STOCK_LEDGER : "slice_id"
    WORK_EVENT ||--o{ STOCK_LEDGER : "event_id"
    STOCK_AVAIL_CTRL ||--o{ STOCK_SLICE : "warehouse_id,owner_id,product_id"
    STOCK_AVAIL_CTRL ||--o{ STOCK_COMMITMENT : "warehouse_id,owner_id,product_id"
    STOCK_SLICE |o--o{ STOCK_COMMITMENT : "slice_id,warehouse_id,owner_id,product_id"
    STOCK_SLICE ||--o{ STOCK_HOLD : "slice_id"
```

## 2. 반입 (입고 예정 → 도착 → 검수 → 반입확정 → 적치)

```mermaid
erDiagram
    INBOUND_ORDER {
        int inbound_id PK
        int warehouse_id FK
        int owner_id FK
        text doc_no
        int source_party_id FK "null"
        text inbound_type
    }
    INBOUND_LINE {
        int inbound_line_id PK
        int inbound_id FK
        int line_no
        int product_id FK
        decimal_18_3 plan_base_qty
        int revision_no
    }
    ARRIVAL {
        int arrival_id PK
        int warehouse_id FK
        int dock_location_id FK
        datetime arrived_at
        text doc_no
    }
    ARRIVAL_LINE {
        int arrival_line_id PK
        int arrival_id FK
        int owner_id FK
        int actual_product_id FK "null"
        int lot_id FK "null"
        int inbound_line_id FK "null"
        int line_no
        decimal_18_3 arrived_base_qty
    }
    INSPECTION {
        int inspection_id PK
        int arrival_line_id FK
        decimal_18_3 pass_qty
        decimal_18_3 fail_qty
        text status
        int portion_no
        int revision_no
    }
    RECEIPT {
        datetime confirmed_at
        int receipt_id PK
        int owner_id FK
        int warehouse_id FK
        text status
    }
    RECEIPT_LINE {
        int receipt_line_id PK
        int receipt_id FK
        int line_no
        int arrival_line_id FK
        int inspection_id FK "null"
        int slice_id FK
        int event_id FK, UK
        decimal_18_3 confirmed_qty
    }
    CUSTODY_MOVEMENT {
        int custody_move_id PK
        int arrival_line_id FK
        int from_location_id FK "null"
        int to_location_id FK "null"
        text move_type
        decimal_18_3 qty
        int receipt_line_id FK "null"
    }
    WAREHOUSE_TASK {
        int task_id PK
        text task_type
        text status
        int warehouse_id FK
        int owner_id FK
        text task_no
        int assigned_user_id
    }
    WAREHOUSE_TASK_LINE {
        int task_line_id PK
        int task_id FK
        int line_no
        int from_slice_id FK
        int to_location_id FK
        int receipt_line_id FK "null"
        int commitment_id FK "null"
        decimal_18_3 request_qty
        decimal_18_3 completed_qty
        decimal_18_3 cancelled_qty
        text status
    }
    STOCK_SLICE {
        int slice_id PK
        int warehouse_id FK
        int owner_id FK
        int product_id FK
        int location_id FK
        int lot_id FK "null"
        text stock_status
        decimal_18_3 on_hand_qty
        decimal_18_3 allocated_qty
        datetime created_at
        datetime updated_at
    }
    INBOUND_ORDER ||--o{ INBOUND_LINE : "inbound_id"
    INBOUND_LINE |o--o{ ARRIVAL_LINE : "inbound_line_id"
    ARRIVAL ||--o{ ARRIVAL_LINE : "arrival_id"
    ARRIVAL_LINE ||--o{ INSPECTION : "arrival_line_id"
    INSPECTION |o--o{ RECEIPT_LINE : "inspection_id,arrival_line_id"
    ARRIVAL_LINE ||--o{ RECEIPT_LINE : "arrival_line_id"
    STOCK_SLICE ||--o{ RECEIPT_LINE : "slice_id"
    RECEIPT ||--o{ RECEIPT_LINE : "receipt_id"
    RECEIPT_LINE |o--o{ CUSTODY_MOVEMENT : "receipt_line_id,arrival_line_id"
    ARRIVAL_LINE ||--o{ CUSTODY_MOVEMENT : "arrival_line_id"
    RECEIPT_LINE |o--o{ WAREHOUSE_TASK_LINE : "receipt_line_id"
    STOCK_SLICE ||--o{ WAREHOUSE_TASK_LINE : "from_slice_id"
    WAREHOUSE_TASK ||--o{ WAREHOUSE_TASK_LINE : "task_id"
```

## 3. 반출 (출고 → 확보 → 피킹 → 검수 → 출하) · 부족·실사

```mermaid
erDiagram
    OUTBOUND_ORDER {
        int outbound_id PK
        int warehouse_id FK
        int owner_id FK
        int ship_to_party_id FK
        text ext_order_no
        text source_system
        int split_no
        text status
    }
    OUTBOUND_LINE {
        int outbound_id FK "null"
        int line_no "null"
        int outbound_line_id PK
        int warehouse_id FK
        int owner_id FK
        int product_id FK
        decimal_18_3 request_qty
        decimal_18_3 issued_qty
        decimal_18_3 cancelled_qty
    }
    STOCK_COMMITMENT {
        int commitment_id PK
        int outbound_line_id FK
        int warehouse_id FK
        int owner_id FK
        int product_id FK
        int slice_id FK "null"
        text commitment_stage
        decimal_18_3 open_qty
    }
    OUTBOUND_CHECK {
        int check_id PK
        int commitment_id FK
        decimal_18_3 pass_qty
        decimal_18_3 fail_qty
        text status
    }
    CHECK_ACTION {
        int event_id PK, FK
        int check_id PK, FK
        text action
        decimal_18_3 qty
        int evidence_id "null"
        int manager_id "null"
    }
    SHIPMENT {
        datetime confirmed_at
        int shipment_id PK
        int outbound_id FK
        int event_id FK, UK
        text shipment_no UK
        text status
    }
    SHIPMENT_LINE {
        int shipment_id PK, FK
        int seq_no PK
        int outbound_id FK
        int outbound_line_id FK
        int commitment_id FK
        int slice_id FK
        decimal_18_3 ship_qty
    }
    SHIP_CHECK_USE {
        int shipment_id PK, FK
        int seq_no PK, FK
        int check_id PK, FK
        int commitment_id FK
        decimal_18_3 use_qty
    }
    SHORTAGE_ENTRY {
        int case_id PK, FK
        int event_id PK, FK
        int outbound_line_id FK
        int hold_id FK "null"
        int slice_id FK "null"
        text action
        decimal_18_3 qty
        decimal_18_3 reallocated_qty
        int assignee_id "null"
    }
    COUNT_EVIDENCE {
        int evidence_id PK
        text issuer
        text source_ref
        text evidence_type
        text purpose_code
        int warehouse_id FK
        int owner_id FK
        int product_id FK
        int lot_id FK "null"
        int location_id FK
        int slice_id FK
        int hold_id FK "null"
        int outbound_line_id FK "null"
        int commitment_id FK "null"
        int check_id FK "null"
        int ledger_mark FK
        int book_milli
        int counted_milli
        int approved_loss_milli "null"
        int counted_by
        int counted_at
        text status
        int approved_by FK "null"
        int approved_grant_id FK "null"
        int approved_at "null"
        int consumed_event_id FK, UK "null"
        int consumed_at "null"
    }
    STOCK_HOLD {
        int hold_id PK
        int slice_id FK
        decimal_18_3 hold_qty
        text hold_reason
        datetime released_at "null"
    }
    STOCK_SLICE {
        int slice_id PK
        int warehouse_id FK
        int owner_id FK
        int product_id FK
        int location_id FK
        int lot_id FK "null"
        text stock_status
        decimal_18_3 on_hand_qty
        decimal_18_3 allocated_qty
        datetime created_at
        datetime updated_at
    }
    WORK_EVENT {
        int event_id PK
        int command_id FK
        text source_key UK
        text payload_hash
        text event_type
        date effective_date
        datetime posted_at
        int original_event_id FK "null"
        int hold_id FK "null"
        decimal_18_3 hold_qty_delta "null"
        int task_line_id FK "null"
    }
    OUTBOUND_ORDER |o--o{ OUTBOUND_LINE : "outbound_id,warehouse_id,owner_id"
    STOCK_SLICE |o--o{ STOCK_COMMITMENT : "slice_id,warehouse_id,owner_id,product_id"
    OUTBOUND_LINE ||--o{ STOCK_COMMITMENT : "outbound_line_id,warehouse_id,owner_id,product_id"
    STOCK_COMMITMENT ||--o{ OUTBOUND_CHECK : "commitment_id"
    OUTBOUND_CHECK ||--o{ CHECK_ACTION : "check_id"
    WORK_EVENT ||--o{ CHECK_ACTION : "event_id"
    WORK_EVENT ||--o{ SHIPMENT : "event_id"
    OUTBOUND_ORDER ||--o{ SHIPMENT : "outbound_id"
    STOCK_COMMITMENT ||--o{ SHIPMENT_LINE : "commitment_id,outbound_line_id,slice_id"
    OUTBOUND_LINE ||--o{ SHIPMENT_LINE : "outbound_line_id,outbound_id"
    SHIPMENT ||--o{ SHIPMENT_LINE : "shipment_id,outbound_id"
    OUTBOUND_CHECK ||--o{ SHIP_CHECK_USE : "check_id,commitment_id"
    SHIPMENT_LINE ||--o{ SHIP_CHECK_USE : "shipment_id,seq_no,commitment_id"
    STOCK_SLICE |o--o{ SHORTAGE_ENTRY : "slice_id"
    STOCK_HOLD |o--o{ SHORTAGE_ENTRY : "hold_id"
    OUTBOUND_LINE ||--o{ SHORTAGE_ENTRY : "outbound_line_id"
    WORK_EVENT ||--o{ SHORTAGE_ENTRY : "event_id"
    WORK_EVENT ||--o{ SHORTAGE_ENTRY : "case_id"
    OUTBOUND_CHECK |o--o{ COUNT_EVIDENCE : "check_id,commitment_id"
    STOCK_COMMITMENT |o--o{ COUNT_EVIDENCE : "commitment_id,outbound_line_id,slice_id"
    STOCK_SLICE ||--o{ COUNT_EVIDENCE : "slice_id,warehouse_id,owner_id,product_id"
    WORK_EVENT |o--o{ COUNT_EVIDENCE : "consumed_event_id"
    WORK_EVENT ||--o{ COUNT_EVIDENCE : "ledger_mark"
    STOCK_HOLD |o--o{ COUNT_EVIDENCE : "hold_id"
    STOCK_SLICE ||--o{ STOCK_HOLD : "slice_id"
    STOCK_HOLD |o--o{ WORK_EVENT : "hold_id"
    WORK_EVENT |o--o{ WORK_EVENT : "original_event_id"
```

## 4. 기준 정보·실습 보조

```mermaid
erDiagram
    AUTH_AUDIT {
        int audit_id PK
        text attempt_id
        text kind
        int actor_id FK "null"
        int checked_user_id FK "null"
        text action_code
        int warehouse_id FK "null"
        int owner_id FK "null"
        int grant_id FK "null"
        int evidence_id FK "null"
        int command_id FK "null"
        int doc_request_id FK "null"
        text decision
        text reason_code
        text policy_version
        text channel
        text agent_id "null"
        int occurred_at
    }
    BE_DOC_REQUEST {
        int request_id PK
        text source_system
        text request_key
        text payload_hash
        text result_data "null"
    }
    LAB_SEQ {
        int id PK
    }
    LOCATION {
        int location_id PK
        int warehouse_id FK
        text location_type
        text allocatable "null"
    }
    LOT {
        int lot_id PK
        int product_id FK
        text lot_no "null"
    }
    PARTY {
        int party_id PK
        text party_code "null"
        text name "null"
    }
    PRODUCT {
        int product_id PK
        text product_code "null"
        text base_uom "null"
        text name "null"
    }
    SCOPE_GRANT {
        int grant_id PK
        int user_id FK
        int warehouse_id FK
        int owner_id FK
        text role_code
        int valid_from
        int granted_by FK
        int revoked_at "null"
        int revoked_by FK "null"
    }
    WAREHOUSE {
        int warehouse_id PK
        text warehouse_code "null"
    }
    WMS_USER {
        int user_id PK
        text issuer
        text subject
        text status
        int created_at
        int disabled_at "null"
    }
    SCOPE_GRANT |o--o{ AUTH_AUDIT : "grant_id,checked_user_id,warehouse_id,owner_id"
    BE_DOC_REQUEST |o--o{ AUTH_AUDIT : "doc_request_id"
    PARTY |o--o{ AUTH_AUDIT : "owner_id"
    WAREHOUSE |o--o{ AUTH_AUDIT : "warehouse_id"
    WMS_USER |o--o{ AUTH_AUDIT : "checked_user_id"
    WMS_USER |o--o{ AUTH_AUDIT : "actor_id"
    WAREHOUSE ||--o{ LOCATION : "warehouse_id"
    PRODUCT ||--o{ LOT : "product_id"
    WMS_USER |o--o{ SCOPE_GRANT : "revoked_by"
    WMS_USER ||--o{ SCOPE_GRANT : "granted_by"
    PARTY ||--o{ SCOPE_GRANT : "owner_id"
    WAREHOUSE ||--o{ SCOPE_GRANT : "warehouse_id"
    WMS_USER ||--o{ SCOPE_GRANT : "user_id"
```

## 전체 테이블 목록

| 테이블 | 컬럼 수 | 외래키 대상 |
|---|---:|---|
| `arrival` | 5 | location, warehouse |
| `arrival_line` | 8 | arrival, inbound_line, lot, party, product |
| `auth_audit` | 18 | be_doc_request, command_receipt, count_evidence, party, scope_grant, warehouse, wms_user |
| `be_doc_request` | 5 | - |
| `be_period` | 2 | - |
| `check_action` | 6 | outbound_check, work_event |
| `command_receipt` (엔진) | 6 | - |
| `count_evidence` | 27 | location, lot, outbound_check, scope_grant, stock_commitment, stock_hold, stock_slice, work_event |
| `custody_movement` | 7 | arrival_line, location, receipt_line |
| `inbound_line` | 6 | inbound_order, product |
| `inbound_order` | 6 | party, warehouse |
| `inspection` | 7 | arrival_line |
| `lab_seq` | 1 | - |
| `location` | 4 | warehouse |
| `lot` | 3 | product |
| `outbound_check` | 5 | stock_commitment |
| `outbound_line` | 9 | outbound_order, stock_avail_ctrl |
| `outbound_order` | 8 | party, warehouse |
| `party` | 3 | - |
| `product` | 4 | - |
| `receipt` | 5 | party, warehouse |
| `receipt_line` | 8 | arrival_line, inspection, receipt, stock_slice, work_event |
| `scope_grant` | 9 | party, warehouse, wms_user |
| `ship_check_use` | 5 | outbound_check, shipment_line |
| `shipment` | 6 | outbound_order, work_event |
| `shipment_line` | 7 | outbound_line, shipment, stock_commitment |
| `shortage_entry` | 9 | outbound_line, stock_hold, stock_slice, work_event |
| `stock_avail_ctrl` (엔진) | 4 | party, product, warehouse |
| `stock_commitment` (엔진) | 8 | outbound_line, stock_avail_ctrl, stock_slice |
| `stock_hold` (엔진) | 5 | stock_slice |
| `stock_ledger` (엔진) | 8 | stock_commitment, stock_slice, work_event |
| `stock_slice` (엔진) | 11 | location, lot, stock_avail_ctrl |
| `warehouse` | 2 | - |
| `warehouse_task` | 7 | party, warehouse |
| `warehouse_task_line` | 11 | location, receipt_line, stock_commitment, stock_slice, warehouse_task |
| `wms_user` | 6 | - |
| `work_event` (엔진) | 11 | command_receipt, stock_hold, warehouse_task_line, work_event |

## 뷰

`v_auth_errors`, `v_availability`, `v_check_remaining`, `v_commitment_txn_detail`, `v_count_block`, `v_hold_sum`, `v_inbound_errors`, `v_invariant_errors`, `v_reassignment`, `v_restriction_errors`, `v_ship_errors`, `v_shortage_status`, `v_stock_balance`, `v_stock_commitment_txn`, `v_stock_hold_command`, `v_stock_ledger`, `v_work_event_source`
