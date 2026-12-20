# WMS 통합 ERD · 21021bd

[단계별 실데이터 추적](../50-results/PRJ-001-EX-007-Row-Trace.md) · [통합 논리 모델 V2.5](PRJ-001-Integrated-ERD-v2.5.md) · [SQLite DDL](../../app/prj001/db)

2026-12-18 기준 A7 V2.6 공통 엔진을 포함한 논리 모델 32개에 SQLite 예외·제어 5개를 더한 구현 단면이다. PostgreSQL은 번호 발급에 시퀀스를 쓴다. SQLite 내부 객체와 뷰는 표 수에서 제외했다. 아래 그림은 조회 경로를 요약하며 뒤의 영역별 그림과 FK 목록은 실제 SQLite 선언에서 추출했다.

```mermaid
flowchart TD
  A[반입예정] --> B[도착상세]
  B --> C[검수]
  B --> D[인수 전 이동]
  C --> E[반입확정상세]
  E --> F[WORK_EVENT]
  G[COMMAND_RECEIPT] --> F
  H[물류작업상세] --> F
  I[STOCK_HOLD] --> F
  F --> J[STOCK_LEDGER]
  J --> K[STOCK_SLICE]
  J --> L[STOCK_COMMITMENT]
  M[반출지시상세] --> L
  L --> N[반출검수]
  N --> O[검수 사용]
  P[출하상세] --> O
  K -. 창고·화주·상품 .-> Q[STOCK_AVAIL_CTRL]
```

**읽는 법** · 아래 ERD에서 왼쪽은 부모, 오른쪽은 자식이다. 부모 쪽 원은 선택 참조다. 자식의 최대 건수는 일반적인 참조 방향으로 표시한다. 유일 제약과 복합키는 바로 아래 표를 우선한다. 한 테이블이 다른 영역에 다시 등장하면 같은 테이블이다. 열 뒤 별표는 필수 열, PK는 키 순서대로 표시한다.

## 기준정보

```mermaid
erDiagram
  WAREHOUSE ||--o{ LOCATION : "warehouse_id"
  PRODUCT ||--o{ LOT : "product_id"
```

| 테이블 | PK | 일반 열 및 FK | 전체 행 UNIQUE |
|---|---|---|---|
| PARTY | party_id | party_code, name | — |
| PRODUCT | product_id | product_code, base_uom, name | — |
| WAREHOUSE | warehouse_id | warehouse_code | — |
| LOCATION | location_id | warehouse_id＊, location_type＊, allocatable | location_id, warehouse_id |
| LOT | lot_id | product_id＊, lot_no | lot_id, product_id |


| 참조 열 | 부모 키 |
|---|---|
| LOCATION.warehouse_id | WAREHOUSE.warehouse_id |
| LOT.product_id | PRODUCT.product_id |

## 반입

```mermaid
erDiagram
  PARTY |o--o{ INBOUND_ORDER : "source_party_id"
  PARTY ||--o{ INBOUND_ORDER : "owner_id"
  WAREHOUSE ||--o{ INBOUND_ORDER : "warehouse_id"
  PRODUCT ||--o{ INBOUND_LINE : "product_id"
  INBOUND_ORDER ||--o{ INBOUND_LINE : "inbound_id"
  LOCATION ||--o{ ARRIVAL : "dock_location_id, warehouse_id"
  WAREHOUSE ||--o{ ARRIVAL : "warehouse_id"
  LOT |o--o{ ARRIVAL_LINE : "lot_id, actual_product_id"
  INBOUND_LINE |o--o{ ARRIVAL_LINE : "inbound_line_id"
  PRODUCT |o--o{ ARRIVAL_LINE : "actual_product_id"
  PARTY ||--o{ ARRIVAL_LINE : "owner_id"
  ARRIVAL ||--o{ ARRIVAL_LINE : "arrival_id"
  ARRIVAL_LINE ||--o{ INSPECTION : "arrival_line_id"
  WAREHOUSE ||--o{ RECEIPT : "warehouse_id"
  PARTY ||--o{ RECEIPT : "owner_id"
  INSPECTION |o--o{ RECEIPT_LINE : "inspection_id, arrival_line_id"
  ARRIVAL_LINE ||--o{ RECEIPT_LINE : "arrival_line_id"
  WORK_EVENT ||--o| RECEIPT_LINE : "event_id"
  STOCK_SLICE ||--o{ RECEIPT_LINE : "slice_id"
  RECEIPT ||--o{ RECEIPT_LINE : "receipt_id"
  LOCATION |o--o{ CUSTODY_MOVEMENT : "to_location_id"
  LOCATION |o--o{ CUSTODY_MOVEMENT : "from_location_id"
  RECEIPT_LINE |o--o{ CUSTODY_MOVEMENT : "receipt_line_id, arrival_line_id"
  ARRIVAL_LINE ||--o{ CUSTODY_MOVEMENT : "arrival_line_id"
```

| 테이블 | PK | 일반 열 및 FK | 전체 행 UNIQUE |
|---|---|---|---|
| INBOUND_ORDER | inbound_id | warehouse_id＊, owner_id＊, doc_no＊, source_party_id, inbound_type＊ | warehouse_id, owner_id, doc_no |
| INBOUND_LINE | inbound_line_id | inbound_id＊, line_no＊, product_id＊, plan_base_qty＊, revision_no＊ | inbound_id, line_no |
| ARRIVAL | arrival_id | warehouse_id＊, dock_location_id＊, arrived_at＊, doc_no＊ | warehouse_id, doc_no |
| ARRIVAL_LINE | arrival_line_id | arrival_id＊, owner_id＊, actual_product_id, lot_id, inbound_line_id, line_no＊, arrived_base_qty＊ | arrival_id, line_no |
| INSPECTION | inspection_id | arrival_line_id＊, pass_qty＊, fail_qty＊, status＊, portion_no＊, revision_no＊ | 표현식(DDL 참조), 표현식(DDL 참조) / arrival_line_id, portion_no, revision_no / inspection_id, arrival_line_id |
| RECEIPT | receipt_id | confirmed_at＊, owner_id＊, warehouse_id＊, status＊ | — |
| RECEIPT_LINE | receipt_line_id | receipt_id＊, line_no＊, arrival_line_id＊, inspection_id, slice_id＊, event_id＊, confirmed_qty＊ | receipt_line_id, arrival_line_id / receipt_id, line_no / event_id |
| CUSTODY_MOVEMENT | custody_move_id | arrival_line_id＊, from_location_id, to_location_id, move_type＊, qty＊, receipt_line_id | — |


| 참조 열 | 부모 키 |
|---|---|
| INBOUND_ORDER.source_party_id | PARTY.party_id |
| INBOUND_ORDER.owner_id | PARTY.party_id |
| INBOUND_ORDER.warehouse_id | WAREHOUSE.warehouse_id |
| INBOUND_LINE.product_id | PRODUCT.product_id |
| INBOUND_LINE.inbound_id | INBOUND_ORDER.inbound_id |
| ARRIVAL.dock_location_id,warehouse_id | LOCATION.location_id,warehouse_id |
| ARRIVAL.warehouse_id | WAREHOUSE.warehouse_id |
| ARRIVAL_LINE.lot_id,actual_product_id | LOT.lot_id,product_id |
| ARRIVAL_LINE.inbound_line_id | INBOUND_LINE.inbound_line_id |
| ARRIVAL_LINE.actual_product_id | PRODUCT.product_id |
| ARRIVAL_LINE.owner_id | PARTY.party_id |
| ARRIVAL_LINE.arrival_id | ARRIVAL.arrival_id |
| INSPECTION.arrival_line_id | ARRIVAL_LINE.arrival_line_id |
| RECEIPT.warehouse_id | WAREHOUSE.warehouse_id |
| RECEIPT.owner_id | PARTY.party_id |
| RECEIPT_LINE.inspection_id,arrival_line_id | INSPECTION.inspection_id,arrival_line_id |
| RECEIPT_LINE.arrival_line_id | ARRIVAL_LINE.arrival_line_id |
| RECEIPT_LINE.event_id | WORK_EVENT.event_id |
| RECEIPT_LINE.slice_id | STOCK_SLICE.slice_id |
| RECEIPT_LINE.receipt_id | RECEIPT.receipt_id |
| CUSTODY_MOVEMENT.to_location_id | LOCATION.location_id |
| CUSTODY_MOVEMENT.from_location_id | LOCATION.location_id |
| CUSTODY_MOVEMENT.receipt_line_id,arrival_line_id | RECEIPT_LINE.receipt_line_id,arrival_line_id |
| CUSTODY_MOVEMENT.arrival_line_id | ARRIVAL_LINE.arrival_line_id |

## 물류작업

```mermaid
erDiagram
  PARTY ||--o{ WAREHOUSE_TASK : "owner_id"
  WAREHOUSE ||--o{ WAREHOUSE_TASK : "warehouse_id"
  STOCK_COMMITMENT |o--o{ WAREHOUSE_TASK_LINE : "commitment_id"
  RECEIPT_LINE |o--o{ WAREHOUSE_TASK_LINE : "receipt_line_id"
  LOCATION ||--o{ WAREHOUSE_TASK_LINE : "to_location_id"
  STOCK_SLICE ||--o{ WAREHOUSE_TASK_LINE : "from_slice_id"
  WAREHOUSE_TASK ||--o{ WAREHOUSE_TASK_LINE : "task_id"
```

| 테이블 | PK | 일반 열 및 FK | 전체 행 UNIQUE |
|---|---|---|---|
| WAREHOUSE_TASK | task_id | task_type＊, status＊, warehouse_id＊, owner_id＊, task_no＊, assigned_user_id＊ | warehouse_id, owner_id, task_no |
| WAREHOUSE_TASK_LINE | task_line_id | task_id＊, line_no＊, from_slice_id＊, to_location_id＊, receipt_line_id, commitment_id, request_qty＊, completed_qty＊, cancelled_qty＊, status＊ | task_id, line_no |


| 참조 열 | 부모 키 |
|---|---|
| WAREHOUSE_TASK.owner_id | PARTY.party_id |
| WAREHOUSE_TASK.warehouse_id | WAREHOUSE.warehouse_id |
| WAREHOUSE_TASK_LINE.commitment_id | STOCK_COMMITMENT.commitment_id |
| WAREHOUSE_TASK_LINE.receipt_line_id | RECEIPT_LINE.receipt_line_id |
| WAREHOUSE_TASK_LINE.to_location_id | LOCATION.location_id |
| WAREHOUSE_TASK_LINE.from_slice_id | STOCK_SLICE.slice_id |
| WAREHOUSE_TASK_LINE.task_id | WAREHOUSE_TASK.task_id |

## 반출

```mermaid
erDiagram
  PARTY ||--o{ OUTBOUND_ORDER : "ship_to_party_id"
  PARTY ||--o{ OUTBOUND_ORDER : "owner_id"
  WAREHOUSE ||--o{ OUTBOUND_ORDER : "warehouse_id"
  STOCK_AVAIL_CTRL ||--o{ OUTBOUND_LINE : "warehouse_id, owner_id, product_id"
  OUTBOUND_ORDER |o--o{ OUTBOUND_LINE : "outbound_id, warehouse_id, owner_id"
  STOCK_COMMITMENT ||--o{ OUTBOUND_CHECK : "commitment_id"
  WORK_EVENT ||--o| SHIPMENT : "event_id"
  OUTBOUND_ORDER ||--o{ SHIPMENT : "outbound_id"
  STOCK_COMMITMENT ||--o{ SHIPMENT_LINE : "commitment_id, outbound_line_id, slice_id"
  OUTBOUND_LINE ||--o{ SHIPMENT_LINE : "outbound_line_id, outbound_id"
  SHIPMENT ||--o{ SHIPMENT_LINE : "shipment_id, outbound_id"
  OUTBOUND_CHECK ||--o{ SHIP_CHECK_USE : "check_id, commitment_id"
  SHIPMENT_LINE ||--o{ SHIP_CHECK_USE : "shipment_id, seq_no, commitment_id"
```

| 테이블 | PK | 일반 열 및 FK | 전체 행 UNIQUE |
|---|---|---|---|
| OUTBOUND_ORDER | outbound_id | warehouse_id＊, owner_id＊, ship_to_party_id＊, ext_order_no＊, source_system＊, split_no＊, status＊ | warehouse_id, owner_id, source_system, ext_order_no, split_no / outbound_id, warehouse_id, owner_id |
| OUTBOUND_LINE | outbound_line_id | outbound_id, line_no, warehouse_id＊, owner_id＊, product_id＊, request_qty＊, issued_qty＊, cancelled_qty＊ | outbound_line_id, warehouse_id, owner_id, product_id / outbound_line_id, outbound_id / outbound_id, line_no |
| OUTBOUND_CHECK | check_id | commitment_id＊, pass_qty＊, fail_qty＊, status＊ | check_id, commitment_id |
| SHIPMENT | shipment_id | confirmed_at＊, outbound_id＊, event_id＊, shipment_no＊, status＊ | shipment_id, outbound_id / shipment_no / event_id |
| SHIPMENT_LINE | shipment_id, seq_no | outbound_id＊, outbound_line_id＊, commitment_id＊, slice_id＊, ship_qty＊ | shipment_id, seq_no, commitment_id |
| SHIP_CHECK_USE | shipment_id, seq_no, check_id | commitment_id＊, use_qty＊ | — |


| 참조 열 | 부모 키 |
|---|---|
| OUTBOUND_ORDER.ship_to_party_id | PARTY.party_id |
| OUTBOUND_ORDER.owner_id | PARTY.party_id |
| OUTBOUND_ORDER.warehouse_id | WAREHOUSE.warehouse_id |
| OUTBOUND_LINE.warehouse_id,owner_id,product_id | STOCK_AVAIL_CTRL.warehouse_id,owner_id,product_id |
| OUTBOUND_LINE.outbound_id,warehouse_id,owner_id | OUTBOUND_ORDER.outbound_id,warehouse_id,owner_id |
| OUTBOUND_CHECK.commitment_id | STOCK_COMMITMENT.commitment_id |
| SHIPMENT.event_id | WORK_EVENT.event_id |
| SHIPMENT.outbound_id | OUTBOUND_ORDER.outbound_id |
| SHIPMENT_LINE.commitment_id,outbound_line_id,slice_id | STOCK_COMMITMENT.commitment_id,outbound_line_id,slice_id |
| SHIPMENT_LINE.outbound_line_id,outbound_id | OUTBOUND_LINE.outbound_line_id,outbound_id |
| SHIPMENT_LINE.shipment_id,outbound_id | SHIPMENT.shipment_id,outbound_id |
| SHIP_CHECK_USE.check_id,commitment_id | OUTBOUND_CHECK.check_id,commitment_id |
| SHIP_CHECK_USE.shipment_id,seq_no,commitment_id | SHIPMENT_LINE.shipment_id,seq_no,commitment_id |

## 재고 엔진 A7

```mermaid
erDiagram
  WAREHOUSE_TASK_LINE |o--o{ WORK_EVENT : "task_line_id"
  STOCK_HOLD |o--o{ WORK_EVENT : "hold_id"
  WORK_EVENT |o--o{ WORK_EVENT : "original_event_id"
  COMMAND_RECEIPT ||--o{ WORK_EVENT : "command_id"
  STOCK_COMMITMENT |o--o{ STOCK_LEDGER : "commitment_id, slice_id"
  STOCK_COMMITMENT |o--o{ STOCK_LEDGER : "commitment_id"
  STOCK_SLICE |o--o{ STOCK_LEDGER : "slice_id"
  WORK_EVENT ||--o{ STOCK_LEDGER : "event_id"
  LOT |o--o{ STOCK_SLICE : "lot_id, product_id"
  LOCATION ||--o{ STOCK_SLICE : "location_id, warehouse_id"
  STOCK_AVAIL_CTRL ||--o{ STOCK_SLICE : "warehouse_id, owner_id, product_id"
  STOCK_AVAIL_CTRL ||--o{ STOCK_COMMITMENT : "warehouse_id, owner_id, product_id"
  STOCK_SLICE |o--o{ STOCK_COMMITMENT : "slice_id, warehouse_id, owner_id, product_id"
  OUTBOUND_LINE ||--o{ STOCK_COMMITMENT : "outbound_line_id, warehouse_id, owner_id, product_id"
  PRODUCT ||--o{ STOCK_AVAIL_CTRL : "product_id"
  PARTY ||--o{ STOCK_AVAIL_CTRL : "owner_id"
  WAREHOUSE ||--o{ STOCK_AVAIL_CTRL : "warehouse_id"
  STOCK_SLICE ||--o{ STOCK_HOLD : "slice_id"
```

| 테이블 | PK | 일반 열 및 FK | 전체 행 UNIQUE |
|---|---|---|---|
| COMMAND_RECEIPT | command_id | source_system＊, request_key＊, payload_hash＊, result_data, created_at＊ | source_system, request_key |
| WORK_EVENT | event_id | command_id＊, source_key＊, payload_hash＊, event_type＊, effective_date＊, posted_at＊, original_event_id, hold_id, hold_qty_delta, task_line_id | 표현식(DDL 참조), 표현식(DDL 참조) / source_key |
| STOCK_LEDGER | event_id, leg_no | slice_id, commitment_id, on_hand_delta＊, commitment_delta＊, reason_code, commitment_recorded_at | — |
| STOCK_SLICE | slice_id | warehouse_id＊, owner_id＊, product_id＊, location_id＊, lot_id, stock_status＊, on_hand_qty＊, allocated_qty＊, created_at＊, updated_at＊ | slice_id, warehouse_id, owner_id, product_id / warehouse_id, owner_id, product_id, location_id, lot_id, stock_status |
| STOCK_COMMITMENT | commitment_id | outbound_line_id＊, warehouse_id＊, owner_id＊, product_id＊, slice_id, commitment_stage＊, open_qty＊ | commitment_id, slice_id / outbound_line_id, slice_id / commitment_id, outbound_line_id, slice_id |
| STOCK_AVAIL_CTRL | warehouse_id, owner_id, product_id | unalloc_reserved_qty＊ | — |
| STOCK_HOLD | hold_id | slice_id＊, hold_qty＊, hold_reason＊, released_at | — |


| 참조 열 | 부모 키 |
|---|---|
| WORK_EVENT.task_line_id | WAREHOUSE_TASK_LINE.task_line_id |
| WORK_EVENT.hold_id | STOCK_HOLD.hold_id |
| WORK_EVENT.original_event_id | WORK_EVENT.event_id |
| WORK_EVENT.command_id | COMMAND_RECEIPT.command_id |
| STOCK_LEDGER.commitment_id,slice_id | STOCK_COMMITMENT.commitment_id,slice_id |
| STOCK_LEDGER.commitment_id | STOCK_COMMITMENT.commitment_id |
| STOCK_LEDGER.slice_id | STOCK_SLICE.slice_id |
| STOCK_LEDGER.event_id | WORK_EVENT.event_id |
| STOCK_SLICE.lot_id,product_id | LOT.lot_id,product_id |
| STOCK_SLICE.location_id,warehouse_id | LOCATION.location_id,warehouse_id |
| STOCK_SLICE.warehouse_id,owner_id,product_id | STOCK_AVAIL_CTRL.warehouse_id,owner_id,product_id |
| STOCK_COMMITMENT.warehouse_id,owner_id,product_id | STOCK_AVAIL_CTRL.warehouse_id,owner_id,product_id |
| STOCK_COMMITMENT.slice_id,warehouse_id,owner_id,product_id | STOCK_SLICE.slice_id,warehouse_id,owner_id,product_id |
| STOCK_COMMITMENT.outbound_line_id,warehouse_id,owner_id,product_id | OUTBOUND_LINE.outbound_line_id,warehouse_id,owner_id,product_id |
| STOCK_AVAIL_CTRL.product_id | PRODUCT.product_id |
| STOCK_AVAIL_CTRL.owner_id | PARTY.party_id |
| STOCK_AVAIL_CTRL.warehouse_id | WAREHOUSE.warehouse_id |
| STOCK_HOLD.slice_id | STOCK_SLICE.slice_id |

## 증빙·권한

```mermaid
erDiagram
  OUTBOUND_CHECK |o--o{ COUNT_EVIDENCE : "check_id, commitment_id"
  STOCK_COMMITMENT |o--o{ COUNT_EVIDENCE : "commitment_id, outbound_line_id, slice_id"
  LOT |o--o{ COUNT_EVIDENCE : "lot_id, product_id"
  LOCATION ||--o{ COUNT_EVIDENCE : "location_id, warehouse_id"
  STOCK_SLICE ||--o{ COUNT_EVIDENCE : "slice_id, warehouse_id, owner_id, product_id"
  SCOPE_GRANT |o--o{ COUNT_EVIDENCE : "approved_grant_id, approved_by, warehouse_id, owner_id"
  WORK_EVENT |o--o| COUNT_EVIDENCE : "consumed_event_id"
  WORK_EVENT ||--o{ COUNT_EVIDENCE : "ledger_mark"
  STOCK_HOLD |o--o{ COUNT_EVIDENCE : "hold_id"
  WMS_USER |o--o{ SCOPE_GRANT : "revoked_by"
  WMS_USER ||--o{ SCOPE_GRANT : "granted_by"
  PARTY ||--o{ SCOPE_GRANT : "owner_id"
  WAREHOUSE ||--o{ SCOPE_GRANT : "warehouse_id"
  WMS_USER ||--o{ SCOPE_GRANT : "user_id"
  SCOPE_GRANT |o--o{ AUTH_AUDIT : "grant_id, checked_user_id, warehouse_id, owner_id"
  BE_DOC_REQUEST |o--o{ AUTH_AUDIT : "doc_request_id"
  COMMAND_RECEIPT |o--o{ AUTH_AUDIT : "command_id"
  COUNT_EVIDENCE |o--o{ AUTH_AUDIT : "evidence_id"
  PARTY |o--o{ AUTH_AUDIT : "owner_id"
  WAREHOUSE |o--o{ AUTH_AUDIT : "warehouse_id"
  WMS_USER |o--o{ AUTH_AUDIT : "checked_user_id"
  WMS_USER |o--o{ AUTH_AUDIT : "actor_id"
```

| 테이블 | PK | 일반 열 및 FK | 전체 행 UNIQUE |
|---|---|---|---|
| COUNT_EVIDENCE | evidence_id | issuer＊, source_ref＊, evidence_type＊, purpose_code＊, warehouse_id＊, owner_id＊, product_id＊, lot_id, location_id＊, slice_id＊, hold_id, outbound_line_id, commitment_id, check_id, ledger_mark＊, book_milli＊, counted_milli＊, approved_loss_milli, counted_by＊, counted_at＊, status＊, approved_by, approved_grant_id, approved_at, consumed_event_id, consumed_at | issuer, source_ref / consumed_event_id |
| WMS_USER | user_id | issuer＊, subject＊, status＊, created_at＊, disabled_at | issuer, subject |
| SCOPE_GRANT | grant_id | user_id＊, warehouse_id＊, owner_id＊, role_code＊, valid_from＊, granted_by＊, revoked_at, revoked_by | grant_id, user_id, warehouse_id, owner_id |
| AUTH_AUDIT | audit_id | attempt_id＊, kind＊, actor_id, checked_user_id, action_code＊, warehouse_id, owner_id, grant_id, evidence_id, command_id, doc_request_id, decision＊, reason_code＊, policy_version＊, channel＊, agent_id, occurred_at＊ | — |


| 참조 열 | 부모 키 |
|---|---|
| COUNT_EVIDENCE.check_id,commitment_id | OUTBOUND_CHECK.check_id,commitment_id |
| COUNT_EVIDENCE.commitment_id,outbound_line_id,slice_id | STOCK_COMMITMENT.commitment_id,outbound_line_id,slice_id |
| COUNT_EVIDENCE.lot_id,product_id | LOT.lot_id,product_id |
| COUNT_EVIDENCE.location_id,warehouse_id | LOCATION.location_id,warehouse_id |
| COUNT_EVIDENCE.slice_id,warehouse_id,owner_id,product_id | STOCK_SLICE.slice_id,warehouse_id,owner_id,product_id |
| COUNT_EVIDENCE.approved_grant_id,approved_by,warehouse_id,owner_id | SCOPE_GRANT.grant_id,user_id,warehouse_id,owner_id |
| COUNT_EVIDENCE.consumed_event_id | WORK_EVENT.event_id |
| COUNT_EVIDENCE.ledger_mark | WORK_EVENT.event_id |
| COUNT_EVIDENCE.hold_id | STOCK_HOLD.hold_id |
| SCOPE_GRANT.revoked_by | WMS_USER.user_id |
| SCOPE_GRANT.granted_by | WMS_USER.user_id |
| SCOPE_GRANT.owner_id | PARTY.party_id |
| SCOPE_GRANT.warehouse_id | WAREHOUSE.warehouse_id |
| SCOPE_GRANT.user_id | WMS_USER.user_id |
| AUTH_AUDIT.grant_id,checked_user_id,warehouse_id,owner_id | SCOPE_GRANT.grant_id,user_id,warehouse_id,owner_id |
| AUTH_AUDIT.doc_request_id | BE_DOC_REQUEST.request_id |
| AUTH_AUDIT.command_id | COMMAND_RECEIPT.command_id |
| AUTH_AUDIT.evidence_id | COUNT_EVIDENCE.evidence_id |
| AUTH_AUDIT.owner_id | PARTY.party_id |
| AUTH_AUDIT.warehouse_id | WAREHOUSE.warehouse_id |
| AUTH_AUDIT.checked_user_id | WMS_USER.user_id |
| AUTH_AUDIT.actor_id | WMS_USER.user_id |

## 예외·제어

```mermaid
erDiagram
  STOCK_SLICE |o--o{ SHORTAGE_ENTRY : "slice_id"
  STOCK_HOLD |o--o{ SHORTAGE_ENTRY : "hold_id"
  OUTBOUND_LINE ||--o{ SHORTAGE_ENTRY : "outbound_line_id"
  WORK_EVENT ||--o{ SHORTAGE_ENTRY : "event_id"
  WORK_EVENT ||--o{ SHORTAGE_ENTRY : "case_id"
  OUTBOUND_CHECK ||--o{ CHECK_ACTION : "check_id"
  WORK_EVENT ||--o{ CHECK_ACTION : "event_id"
```

| 테이블 | PK | 일반 열 및 FK | 전체 행 UNIQUE |
|---|---|---|---|
| SHORTAGE_ENTRY | case_id, event_id | outbound_line_id＊, hold_id, slice_id, action＊, qty＊, reallocated_qty＊, assignee_id | — |
| CHECK_ACTION | event_id, check_id | action＊, qty＊, evidence_id, manager_id | — |
| BE_DOC_REQUEST | request_id | source_system＊, request_key＊, payload_hash＊, result_data | source_system, request_key |
| BE_PERIOD | business_day | status＊ | — |
| LAB_SEQ | id | — | — |


| 참조 열 | 부모 키 |
|---|---|
| SHORTAGE_ENTRY.slice_id | STOCK_SLICE.slice_id |
| SHORTAGE_ENTRY.hold_id | STOCK_HOLD.hold_id |
| SHORTAGE_ENTRY.outbound_line_id | OUTBOUND_LINE.outbound_line_id |
| SHORTAGE_ENTRY.event_id | WORK_EVENT.event_id |
| SHORTAGE_ENTRY.case_id | WORK_EVENT.event_id |
| CHECK_ACTION.check_id | OUTBOUND_CHECK.check_id |
| CHECK_ACTION.event_id | WORK_EVENT.event_id |

부분 유일 인덱스 등 조건부 제약은 [인덱스 결정](../30-decisions/ADR-DEV-004-SQLite-Indexes.md)과 원본 DDL을 참조한다.
