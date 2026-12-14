# PRJ-001 ABC 물류센터 논리 ERD v0.1

범위: 인터뷰 001~008, BR-001~371. 60개 논리 엔터티, 8개 상세 ERD. 외부 재고대사(009)는 제외. 금액평가는 잠정 확장 모델. 물리 DDL은 아님.

## 사용 방법
diagrams.net에서 `.drawio` 파일을 열거나 Obsidian에서 이 Markdown 파일을 열어 Mermaid 다이어그램을 확인한다. 여러 페이지에 반복 표시된 엔터티는 같은 엔터티다. 표기 PK 기본키, FK 외래키, FK? 선택 FK, UK 유일키. 컬럼명은 설계용 영문 명칭이다. FK 선이 없는 페이지 간 관계는 FK 참조 목록에서 확인한다.

## 01 기준정보와 재고 식별
```mermaid
erDiagram
    PARTY {
        string party_id PK
        string party_code UK
        string party_name
        string active_yn
    }
    PARTY_ROLE {
        string party_id PK, FK
        string role_code PK
    }
    WAREHOUSE {
        string warehouse_id PK
        string warehouse_code UK
        string warehouse_name
        string active_yn
    }
    PRODUCT {
        string product_id PK
        string product_code UK
        string product_name
        string base_uom
        string active_yn
    }
    PRODUCT_POLICY {
        string policy_id PK
        string product_id FK
        datetime valid_from
        datetime valid_to
        string lot_required
        string serial_required
        string expiry_required
        string pick_policy
        string expiry_basis
    }
    CUSTOMER_PRODUCT_RULE {
        string rule_id PK
        string customer_id FK
        string product_id FK
        datetime valid_from
        datetime valid_to
        int min_remaining_days
        string delivery_basis
    }
    WAREHOUSE_PRODUCT {
        string warehouse_id PK, FK
        string product_id PK, FK
        datetime valid_from PK
        datetime valid_to
        string status
    }
    LOT {
        string lot_id PK
        string product_id FK
        string manufacturer_id FK
        string manufacturer_lot_no
        string internal_lot_no UK
        date manufactured_on
        date distribution_until
        date consume_until
    }
    SERIAL_UNIT {
        string serial_id PK
        string product_id FK
        string lot_id FK
        string manufacturer_id FK
        string serial_no
    }
    STOCK_IDENTITY {
        string identity_id PK
        string product_id FK
        string lot_id FK
        string serial_id FK
        string tracking_kind
    }
    STOCK_POSITION {
        string position_id PK
        string warehouse_id FK
        string dispatch_detail_id FK
        string position_type
        string position_code
        string active_yn
    }
    STOCK_POOL {
        string pool_id PK
        string warehouse_id FK
        string identity_id FK
    }
    RECEIPT_LAYER {
        string layer_id PK
        string identity_id FK
        string origin_event_id FK
        string origin_detail_id FK
        datetime received_at
        decimal origin_qty
    }
    PARTY ||--o{ PARTY_ROLE : party_id
    PRODUCT ||--o{ PRODUCT_POLICY : product_id
    PARTY ||--o{ CUSTOMER_PRODUCT_RULE : customer_id
    PRODUCT ||--o{ CUSTOMER_PRODUCT_RULE : product_id
    WAREHOUSE ||--o{ WAREHOUSE_PRODUCT : warehouse_id
    PRODUCT ||--o{ WAREHOUSE_PRODUCT : product_id
    PRODUCT ||--o{ LOT : product_id
    PARTY ||--o{ LOT : manufacturer_id
    PRODUCT ||--o{ SERIAL_UNIT : product_id
    LOT |o--o{ SERIAL_UNIT : lot_id
    PARTY ||--o{ SERIAL_UNIT : manufacturer_id
    PRODUCT ||--o{ STOCK_IDENTITY : product_id
    LOT |o--o{ STOCK_IDENTITY : lot_id
    SERIAL_UNIT |o--o{ STOCK_IDENTITY : serial_id
    WAREHOUSE |o--o{ STOCK_POSITION : warehouse_id
    WAREHOUSE ||--o{ STOCK_POOL : warehouse_id
    STOCK_IDENTITY ||--o{ STOCK_POOL : identity_id
    STOCK_IDENTITY ||--o{ RECEIPT_LAYER : identity_id
```

## 02 전표·입출고·이동
```mermaid
erDiagram
    PARTY {
        string party_id PK
        string party_code UK
        string party_name
        string active_yn
    }
    WAREHOUSE {
        string warehouse_id PK
        string warehouse_code UK
        string warehouse_name
        string active_yn
    }
    PRODUCT {
        string product_id PK
        string product_code UK
        string product_name
        string base_uom
        string active_yn
    }
    LOT {
        string lot_id PK
        string product_id FK
        string manufacturer_id FK
        string manufacturer_lot_no
        string internal_lot_no UK
        date manufactured_on
        date distribution_until
        date consume_until
    }
    SERIAL_UNIT {
        string serial_id PK
        string product_id FK
        string lot_id FK
        string manufacturer_id FK
        string serial_no
    }
    STOCK_POSITION {
        string position_id PK
        string warehouse_id FK
        string dispatch_detail_id FK
        string position_type
        string position_code
        string active_yn
    }
    STOCK_IDENTITY {
        string identity_id PK
        string product_id FK
        string lot_id FK
        string serial_id FK
        string tracking_kind
    }
    CUSTOMER_PRODUCT_RULE {
        string rule_id PK
        string customer_id FK
        string product_id FK
        datetime valid_from
        datetime valid_to
        int min_remaining_days
        string delivery_basis
    }
    DOC {
        string doc_id PK
        string doc_no UK
        string doc_type
        string party_id FK
        string source_wh_id FK
        string dest_wh_id FK
        datetime requested_at
        datetime planned_at
        string status
    }
    DOC_LINE {
        string line_id PK
        string doc_id FK
        int line_no
        string product_id FK
        decimal qty
        string requested_lot_id FK
        string requested_serial_id FK
        string customer_rule_id FK
        int min_remaining_days
        date promise_on
        string status
    }
    DOC_LINE_LINK {
        string link_id PK
        string from_line_id FK
        string to_line_id FK
        string link_type
        decimal linked_qty
    }
    DOC_ACTION {
        string action_id PK
        string doc_id FK
        string line_id FK
        string action_type
        string actor_id
        datetime action_at
        string reason
        string status_after
    }
    EXEC_DETAIL {
        string detail_id PK
        string line_id FK
        string identity_id FK
        string source_position_id FK
        string dest_position_id FK
        decimal observed_qty
        decimal accepted_qty
        decimal rejected_qty
        string quality_code
        datetime occurred_at
    }
    TRANSPORT_TRIP {
        string trip_id PK
        string dispatch_doc_id FK
        string carrier_id FK
        string vehicle_ref
        datetime departed_at
        datetime arrived_at
        string custody_status
    }
    TRANSFER_TRACE {
        string trace_id PK
        string dispatch_detail_id FK
        string receive_detail_id FK
        string trace_type
        decimal qty
    }
    WORK_EVENT {
        string event_id PK
        string line_id FK
        string detail_id FK
        string approval_id FK
        string event_type
        string event_key UK
        datetime occurred_at
        datetime confirmed_at
        datetime effective_at
        date original_business_date
        date posting_business_date
        datetime recorded_at
    }
    PRODUCT ||--o{ LOT : product_id
    PARTY ||--o{ LOT : manufacturer_id
    PRODUCT ||--o{ SERIAL_UNIT : product_id
    LOT |o--o{ SERIAL_UNIT : lot_id
    PARTY ||--o{ SERIAL_UNIT : manufacturer_id
    WAREHOUSE |o--o{ STOCK_POSITION : warehouse_id
    EXEC_DETAIL |o--o{ STOCK_POSITION : dispatch_detail_id
    PRODUCT ||--o{ STOCK_IDENTITY : product_id
    LOT |o--o{ STOCK_IDENTITY : lot_id
    SERIAL_UNIT |o--o{ STOCK_IDENTITY : serial_id
    PARTY ||--o{ CUSTOMER_PRODUCT_RULE : customer_id
    PRODUCT ||--o{ CUSTOMER_PRODUCT_RULE : product_id
    PARTY |o--o{ DOC : party_id
    WAREHOUSE |o--o{ DOC : source_wh_id
    WAREHOUSE |o--o{ DOC : dest_wh_id
    DOC ||--o{ DOC_LINE : doc_id
    PRODUCT ||--o{ DOC_LINE : product_id
    LOT |o--o{ DOC_LINE : requested_lot_id
    SERIAL_UNIT |o--o{ DOC_LINE : requested_serial_id
    CUSTOMER_PRODUCT_RULE |o--o{ DOC_LINE : customer_rule_id
    DOC_LINE ||--o{ DOC_LINE_LINK : from_line_id
    DOC_LINE ||--o{ DOC_LINE_LINK : to_line_id
    DOC ||--o{ DOC_ACTION : doc_id
    DOC_LINE |o--o{ DOC_ACTION : line_id
    DOC_LINE ||--o{ EXEC_DETAIL : line_id
    STOCK_IDENTITY ||--o{ EXEC_DETAIL : identity_id
    STOCK_POSITION |o--o{ EXEC_DETAIL : source_position_id
    STOCK_POSITION |o--o{ EXEC_DETAIL : dest_position_id
    DOC ||--o{ TRANSPORT_TRIP : dispatch_doc_id
    PARTY ||--o{ TRANSPORT_TRIP : carrier_id
    EXEC_DETAIL ||--o{ TRANSFER_TRACE : dispatch_detail_id
    EXEC_DETAIL ||--o{ TRANSFER_TRACE : receive_detail_id
    DOC_LINE ||--o{ WORK_EVENT : line_id
    EXEC_DETAIL |o--o{ WORK_EVENT : detail_id
```

## 03 핵심 재고·수불
```mermaid
erDiagram
    DOC_LINE {
        string line_id PK
        string doc_id FK
        int line_no
        string product_id FK
        decimal qty
        string requested_lot_id FK
        string requested_serial_id FK
        string customer_rule_id FK
        int min_remaining_days
        date promise_on
        string status
    }
    EXEC_DETAIL {
        string detail_id PK
        string line_id FK
        string identity_id FK
        string source_position_id FK
        string dest_position_id FK
        decimal observed_qty
        decimal accepted_qty
        decimal rejected_qty
        string quality_code
        datetime occurred_at
    }
    STOCK_IDENTITY {
        string identity_id PK
        string product_id FK
        string lot_id FK
        string serial_id FK
        string tracking_kind
    }
    STOCK_POSITION {
        string position_id PK
        string warehouse_id FK
        string dispatch_detail_id FK
        string position_type
        string position_code
        string active_yn
    }
    STOCK_POOL {
        string pool_id PK
        string warehouse_id FK
        string identity_id FK
    }
    RECEIPT_LAYER {
        string layer_id PK
        string identity_id FK
        string origin_event_id FK
        string origin_detail_id FK
        datetime received_at
        decimal origin_qty
    }
    RESTRICTION_SET {
        string set_id PK
        string set_signature UK
    }
    STOCK_SLICE {
        string slice_id PK
        string position_id FK
        string identity_id FK
        string layer_id FK
        string set_id FK
        string pool_id FK
        string quality_code
    }
    STOCK_BALANCE {
        string slice_id PK, FK
        decimal onhand_qty
        datetime last_posted_at
        int revision_no
    }
    WORK_EVENT {
        string event_id PK
        string line_id FK
        string detail_id FK
        string approval_id FK
        string event_type
        string event_key UK
        datetime occurred_at
        datetime confirmed_at
        datetime effective_at
        date original_business_date
        date posting_business_date
        datetime recorded_at
    }
    EVENT_LINK {
        string event_link_id PK
        string prior_event_id FK
        string new_event_id FK
        string relation_type
        string reason
    }
    EVENT_POSTING {
        string event_id PK, FK
        string status
        datetime applied_at
        int posting_seq
        datetime last_attempt_at
        string error_code
    }
    STOCK_LEDGER {
        string event_id PK, FK
        int leg_no PK
        string slice_id FK
        decimal signed_qty
        string movement_type
    }
    DOC_LINE ||--o{ EXEC_DETAIL : line_id
    STOCK_IDENTITY ||--o{ EXEC_DETAIL : identity_id
    STOCK_POSITION |o--o{ EXEC_DETAIL : source_position_id
    STOCK_POSITION |o--o{ EXEC_DETAIL : dest_position_id
    EXEC_DETAIL |o--o{ STOCK_POSITION : dispatch_detail_id
    STOCK_IDENTITY ||--o{ STOCK_POOL : identity_id
    STOCK_IDENTITY ||--o{ RECEIPT_LAYER : identity_id
    WORK_EVENT ||--o{ RECEIPT_LAYER : origin_event_id
    EXEC_DETAIL |o--o{ RECEIPT_LAYER : origin_detail_id
    STOCK_POSITION ||--o{ STOCK_SLICE : position_id
    STOCK_IDENTITY ||--o{ STOCK_SLICE : identity_id
    RECEIPT_LAYER |o--o{ STOCK_SLICE : layer_id
    RESTRICTION_SET ||--o{ STOCK_SLICE : set_id
    STOCK_POOL |o--o{ STOCK_SLICE : pool_id
    STOCK_SLICE ||--o| STOCK_BALANCE : slice_id
    DOC_LINE ||--o{ WORK_EVENT : line_id
    EXEC_DETAIL |o--o{ WORK_EVENT : detail_id
    WORK_EVENT ||--o{ EVENT_LINK : prior_event_id
    WORK_EVENT ||--o{ EVENT_LINK : new_event_id
    WORK_EVENT ||--o| EVENT_POSTING : event_id
    WORK_EVENT ||--o{ STOCK_LEDGER : event_id
    STOCK_SLICE ||--o{ STOCK_LEDGER : slice_id
```

## 04 예약과 할당
```mermaid
erDiagram
    DOC_LINE {
        string line_id PK
        string doc_id FK
        int line_no
        string product_id FK
        decimal qty
        string requested_lot_id FK
        string requested_serial_id FK
        string customer_rule_id FK
        int min_remaining_days
        date promise_on
        string status
    }
    STOCK_IDENTITY {
        string identity_id PK
        string product_id FK
        string lot_id FK
        string serial_id FK
        string tracking_kind
    }
    WAREHOUSE {
        string warehouse_id PK
        string warehouse_code UK
        string warehouse_name
        string active_yn
    }
    STOCK_POOL {
        string pool_id PK
        string warehouse_id FK
        string identity_id FK
    }
    STOCK_SLICE {
        string slice_id PK
        string position_id FK
        string identity_id FK
        string layer_id FK
        string set_id FK
        string pool_id FK
        string quality_code
    }
    STOCK_BALANCE {
        string slice_id PK, FK
        decimal onhand_qty
        datetime last_posted_at
        int revision_no
    }
    RESERVATION {
        string reservation_id PK
        string request_line_id FK
        string reservation_type
        datetime created_at
        string status
    }
    RESERVE_COVERAGE {
        string coverage_id PK
        string reservation_id FK
        string pool_id FK
    }
    RESERVATION_CHANGE {
        string change_id PK
        string change_key UK
        string coverage_id FK
        string event_id FK
        string change_type
        decimal signed_qty
        datetime effective_at
        datetime recorded_at
        string reason
    }
    ALLOCATION {
        string allocation_id PK
        string coverage_id FK
        string slice_id FK
        datetime created_at
        string status
    }
    ALLOCATION_CHANGE {
        string alloc_change_id PK
        string change_key UK
        string allocation_id FK
        string event_id FK
        string change_type
        decimal signed_qty
        datetime effective_at
        datetime recorded_at
        string reason
    }
    WORK_EVENT {
        string event_id PK
        string line_id FK
        string detail_id FK
        string approval_id FK
        string event_type
        string event_key UK
        datetime occurred_at
        datetime confirmed_at
        datetime effective_at
        date original_business_date
        date posting_business_date
        datetime recorded_at
    }
    WAREHOUSE ||--o{ STOCK_POOL : warehouse_id
    STOCK_IDENTITY ||--o{ STOCK_POOL : identity_id
    STOCK_IDENTITY ||--o{ STOCK_SLICE : identity_id
    STOCK_POOL |o--o{ STOCK_SLICE : pool_id
    STOCK_SLICE ||--o| STOCK_BALANCE : slice_id
    DOC_LINE ||--o{ RESERVATION : request_line_id
    RESERVATION ||--o{ RESERVE_COVERAGE : reservation_id
    STOCK_POOL ||--o{ RESERVE_COVERAGE : pool_id
    RESERVE_COVERAGE ||--o{ RESERVATION_CHANGE : coverage_id
    WORK_EVENT |o--o{ RESERVATION_CHANGE : event_id
    RESERVE_COVERAGE ||--o{ ALLOCATION : coverage_id
    STOCK_SLICE ||--o{ ALLOCATION : slice_id
    ALLOCATION ||--o{ ALLOCATION_CHANGE : allocation_id
    WORK_EVENT |o--o{ ALLOCATION_CHANGE : event_id
    DOC_LINE ||--o{ WORK_EVENT : line_id
```

## 05 실사·불일치·조정
```mermaid
erDiagram
    WAREHOUSE {
        string warehouse_id PK
        string warehouse_code UK
        string warehouse_name
        string active_yn
    }
    STOCK_POSITION {
        string position_id PK
        string warehouse_id FK
        string dispatch_detail_id FK
        string position_type
        string position_code
        string active_yn
    }
    STOCK_IDENTITY {
        string identity_id PK
        string product_id FK
        string lot_id FK
        string serial_id FK
        string tracking_kind
    }
    COUNT_SESSION {
        string count_id PK
        string warehouse_id FK
        string count_type
        string freeze_mode
        datetime planned_at
        datetime started_at
        datetime ended_at
        string status
    }
    COUNT_TARGET {
        string target_id PK
        string count_id FK
        string position_id FK
        string identity_id FK
        string quality_code
        string unknown_label
        datetime base_at
        decimal base_qty
        string status
    }
    COUNT_OBSERVATION {
        string observation_id PK
        string target_id FK
        int round_no
        string counter_id
        datetime counted_at
        decimal actual_qty
        decimal expected_qty
        datetime comparison_cutoff
        datetime recorded_at
    }
    COUNT_RESULT {
        string result_id PK
        string target_id FK
        string observation_id FK
        string confirmed_by
        datetime confirmed_at
        string reason
    }
    DISCREPANCY {
        string issue_id PK
        string issue_type
        datetime opened_at
        string status
        string root_cause
        string owner_id
        datetime closed_at
    }
    ISSUE_SOURCE {
        string issue_source_id PK
        string issue_id FK
        string line_id FK
        string detail_id FK
        string event_id FK
        string position_id FK
        string identity_id FK
        decimal expected_qty
        decimal observed_qty
    }
    ISSUE_OBSERVATION {
        string issue_id PK, FK
        string result_id PK, FK
    }
    ISSUE_ACTION {
        string issue_action_id PK
        string issue_id FK
        string line_id FK
        string event_id FK
        string action_type
        decimal action_qty
        datetime action_at
        string status
    }
    EXEC_DETAIL {
        string detail_id PK
        string line_id FK
        string identity_id FK
        string source_position_id FK
        string dest_position_id FK
        decimal observed_qty
        decimal accepted_qty
        decimal rejected_qty
        string quality_code
        datetime occurred_at
    }
    DOC {
        string doc_id PK
        string doc_no UK
        string doc_type
        string party_id FK
        string source_wh_id FK
        string dest_wh_id FK
        datetime requested_at
        datetime planned_at
        string status
    }
    DOC_LINE {
        string line_id PK
        string doc_id FK
        int line_no
        string product_id FK
        decimal qty
        string requested_lot_id FK
        string requested_serial_id FK
        string customer_rule_id FK
        int min_remaining_days
        date promise_on
        string status
    }
    DOC_ACTION {
        string action_id PK
        string doc_id FK
        string line_id FK
        string action_type
        string actor_id
        datetime action_at
        string reason
        string status_after
    }
    ADJ_DECISION {
        string approval_id PK
        string line_id FK
        string action_id FK
        string decision_type
        decimal approved_signed_qty
        datetime decided_at
    }
    WORK_EVENT {
        string event_id PK
        string line_id FK
        string detail_id FK
        string approval_id FK
        string event_type
        string event_key UK
        datetime occurred_at
        datetime confirmed_at
        datetime effective_at
        date original_business_date
        date posting_business_date
        datetime recorded_at
    }
    WAREHOUSE |o--o{ STOCK_POSITION : warehouse_id
    EXEC_DETAIL |o--o{ STOCK_POSITION : dispatch_detail_id
    WAREHOUSE ||--o{ COUNT_SESSION : warehouse_id
    COUNT_SESSION ||--o{ COUNT_TARGET : count_id
    STOCK_POSITION ||--o{ COUNT_TARGET : position_id
    STOCK_IDENTITY |o--o{ COUNT_TARGET : identity_id
    COUNT_TARGET ||--o{ COUNT_OBSERVATION : target_id
    COUNT_TARGET ||--o{ COUNT_RESULT : target_id
    COUNT_OBSERVATION ||--o{ COUNT_RESULT : observation_id
    DISCREPANCY ||--o{ ISSUE_SOURCE : issue_id
    DOC_LINE |o--o{ ISSUE_SOURCE : line_id
    EXEC_DETAIL |o--o{ ISSUE_SOURCE : detail_id
    WORK_EVENT |o--o{ ISSUE_SOURCE : event_id
    STOCK_POSITION |o--o{ ISSUE_SOURCE : position_id
    STOCK_IDENTITY |o--o{ ISSUE_SOURCE : identity_id
    DISCREPANCY ||--o{ ISSUE_OBSERVATION : issue_id
    COUNT_RESULT ||--o{ ISSUE_OBSERVATION : result_id
    DISCREPANCY ||--o{ ISSUE_ACTION : issue_id
    DOC_LINE |o--o{ ISSUE_ACTION : line_id
    WORK_EVENT |o--o{ ISSUE_ACTION : event_id
    DOC_LINE ||--o{ EXEC_DETAIL : line_id
    STOCK_IDENTITY ||--o{ EXEC_DETAIL : identity_id
    STOCK_POSITION |o--o{ EXEC_DETAIL : source_position_id
    STOCK_POSITION |o--o{ EXEC_DETAIL : dest_position_id
    WAREHOUSE |o--o{ DOC : source_wh_id
    WAREHOUSE |o--o{ DOC : dest_wh_id
    DOC ||--o{ DOC_LINE : doc_id
    DOC ||--o{ DOC_ACTION : doc_id
    DOC_LINE |o--o{ DOC_ACTION : line_id
    DOC_LINE ||--o{ ADJ_DECISION : line_id
    DOC_ACTION ||--o{ ADJ_DECISION : action_id
    DOC_LINE ||--o{ WORK_EVENT : line_id
    EXEC_DETAIL |o--o{ WORK_EVENT : detail_id
    ADJ_DECISION |o--o{ WORK_EVENT : approval_id
```

## 06 출고제한·리콜
```mermaid
erDiagram
    PARTY {
        string party_id PK
        string party_code UK
        string party_name
        string active_yn
    }
    PRODUCT {
        string product_id PK
        string product_code UK
        string product_name
        string base_uom
        string active_yn
    }
    LOT {
        string lot_id PK
        string product_id FK
        string manufacturer_id FK
        string manufacturer_lot_no
        string internal_lot_no UK
        date manufactured_on
        date distribution_until
        date consume_until
    }
    SERIAL_UNIT {
        string serial_id PK
        string product_id FK
        string lot_id FK
        string manufacturer_id FK
        string serial_no
    }
    STOCK_IDENTITY {
        string identity_id PK
        string product_id FK
        string lot_id FK
        string serial_id FK
        string tracking_kind
    }
    DOC_LINE {
        string line_id PK
        string doc_id FK
        int line_no
        string product_id FK
        decimal qty
        string requested_lot_id FK
        string requested_serial_id FK
        string customer_rule_id FK
        int min_remaining_days
        date promise_on
        string status
    }
    DISCREPANCY {
        string issue_id PK
        string issue_type
        datetime opened_at
        string status
        string root_cause
        string owner_id
        datetime closed_at
    }
    EXEC_DETAIL {
        string detail_id PK
        string line_id FK
        string identity_id FK
        string source_position_id FK
        string dest_position_id FK
        decimal observed_qty
        decimal accepted_qty
        decimal rejected_qty
        string quality_code
        datetime occurred_at
    }
    WORK_EVENT {
        string event_id PK
        string line_id FK
        string detail_id FK
        string approval_id FK
        string event_type
        string event_key UK
        datetime occurred_at
        datetime confirmed_at
        datetime effective_at
        date original_business_date
        date posting_business_date
        datetime recorded_at
    }
    RECALL_CASE {
        string recall_id PK
        string recall_no UK
        string manufacturer_id FK
        datetime issued_at
        string reason
        string status
        datetime closed_at
    }
    RECALL_TARGET {
        string recall_target_id PK
        string recall_id FK
        string product_id FK
        string lot_id FK
        string serial_id FK
        string target_scope
    }
    RECALL_EXPOSURE {
        string exposure_id PK
        string recall_target_id FK
        string ship_detail_id FK
        decimal target_qty
    }
    RECALL_RECOVERY {
        string recovery_id PK
        string exposure_id FK
        string return_detail_id FK
        decimal recovered_qty
    }
    RESTRICTION_CASE {
        string restriction_id PK
        string recall_id FK
        string issue_id FK
        string source_line_id FK
        string reason_code
        datetime valid_from
        datetime valid_to
        datetime recorded_at
    }
    RESTRICTION_ACTION {
        string restriction_action_id PK
        string restriction_id FK
        string event_id FK
        string action_type
        datetime effective_at
        datetime recorded_at
        string actor_id
        string reason
    }
    RESTRICTION_SET {
        string set_id PK
        string set_signature UK
    }
    RESTRICTION_MEMBER {
        string set_id PK, FK
        string restriction_id PK, FK
    }
    STOCK_SLICE {
        string slice_id PK
        string position_id FK
        string identity_id FK
        string layer_id FK
        string set_id FK
        string pool_id FK
        string quality_code
    }
    PRODUCT ||--o{ LOT : product_id
    PARTY ||--o{ LOT : manufacturer_id
    PRODUCT ||--o{ SERIAL_UNIT : product_id
    LOT |o--o{ SERIAL_UNIT : lot_id
    PARTY ||--o{ SERIAL_UNIT : manufacturer_id
    PRODUCT ||--o{ STOCK_IDENTITY : product_id
    LOT |o--o{ STOCK_IDENTITY : lot_id
    SERIAL_UNIT |o--o{ STOCK_IDENTITY : serial_id
    PRODUCT ||--o{ DOC_LINE : product_id
    LOT |o--o{ DOC_LINE : requested_lot_id
    SERIAL_UNIT |o--o{ DOC_LINE : requested_serial_id
    DOC_LINE ||--o{ EXEC_DETAIL : line_id
    STOCK_IDENTITY ||--o{ EXEC_DETAIL : identity_id
    DOC_LINE ||--o{ WORK_EVENT : line_id
    EXEC_DETAIL |o--o{ WORK_EVENT : detail_id
    PARTY ||--o{ RECALL_CASE : manufacturer_id
    RECALL_CASE ||--o{ RECALL_TARGET : recall_id
    PRODUCT ||--o{ RECALL_TARGET : product_id
    LOT |o--o{ RECALL_TARGET : lot_id
    SERIAL_UNIT |o--o{ RECALL_TARGET : serial_id
    RECALL_TARGET ||--o{ RECALL_EXPOSURE : recall_target_id
    EXEC_DETAIL ||--o{ RECALL_EXPOSURE : ship_detail_id
    RECALL_EXPOSURE ||--o{ RECALL_RECOVERY : exposure_id
    EXEC_DETAIL ||--o{ RECALL_RECOVERY : return_detail_id
    RECALL_CASE |o--o{ RESTRICTION_CASE : recall_id
    DISCREPANCY |o--o{ RESTRICTION_CASE : issue_id
    DOC_LINE |o--o{ RESTRICTION_CASE : source_line_id
    RESTRICTION_CASE ||--o{ RESTRICTION_ACTION : restriction_id
    WORK_EVENT |o--o{ RESTRICTION_ACTION : event_id
    RESTRICTION_SET ||--o{ RESTRICTION_MEMBER : set_id
    RESTRICTION_CASE ||--o{ RESTRICTION_MEMBER : restriction_id
    STOCK_IDENTITY ||--o{ STOCK_SLICE : identity_id
    RESTRICTION_SET ||--o{ STOCK_SLICE : set_id
```

## 07 일재고·마감·이월
```mermaid
erDiagram
    WAREHOUSE {
        string warehouse_id PK
        string warehouse_code UK
        string warehouse_name
        string active_yn
    }
    STOCK_SLICE {
        string slice_id PK
        string position_id FK
        string identity_id FK
        string layer_id FK
        string set_id FK
        string pool_id FK
        string quality_code
    }
    STOCK_LEDGER {
        string event_id PK, FK
        int leg_no PK
        string slice_id FK
        decimal signed_qty
        string movement_type
    }
    PROCESS_SCOPE {
        string run_scope_id PK
        string run_id FK
        string warehouse_id FK
        string scope_type
        datetime started_at
        datetime ended_at
        string status
        int success_count
        int fail_count
    }
    DAILY_STOCK {
        string daily_id PK
        string slice_id FK
        string run_scope_id FK
        date business_date
        datetime knowledge_cutoff
        decimal opening_qty
        decimal increase_qty
        decimal decrease_qty
        decimal closing_qty
        string status
    }
    CLOSE_PERIOD {
        string period_id PK
        string warehouse_id FK
        string scope_type
        string period_type
        date start_date
        date end_date
        string status
    }
    CLOSE_VERSION {
        string version_id PK
        string period_id FK
        string run_scope_id FK
        int version_no
        datetime knowledge_cutoff
        datetime generated_at
        datetime approved_at
        string approved_by
        string status
    }
    CLOSE_BALANCE {
        string version_id PK, FK
        string slice_id PK, FK
        decimal opening_qty
        decimal increase_qty
        decimal decrease_qty
        decimal closing_qty
    }
    CLOSE_DEPENDENCY {
        string version_id PK, FK
        string depends_on_version_id PK, FK
        string dependency_type PK
    }
    CLOSE_ACTION {
        string close_action_id PK
        string period_id FK
        string version_id FK
        string action_type
        string actor_id
        datetime action_at
        string reason
        string decision_status
    }
    STOCK_SLICE ||--o{ STOCK_LEDGER : slice_id
    WAREHOUSE |o--o{ PROCESS_SCOPE : warehouse_id
    STOCK_SLICE ||--o{ DAILY_STOCK : slice_id
    PROCESS_SCOPE ||--o{ DAILY_STOCK : run_scope_id
    WAREHOUSE |o--o{ CLOSE_PERIOD : warehouse_id
    CLOSE_PERIOD ||--o{ CLOSE_VERSION : period_id
    PROCESS_SCOPE |o--o{ CLOSE_VERSION : run_scope_id
    CLOSE_VERSION ||--o{ CLOSE_BALANCE : version_id
    STOCK_SLICE ||--o{ CLOSE_BALANCE : slice_id
    CLOSE_VERSION ||--o{ CLOSE_DEPENDENCY : version_id
    CLOSE_VERSION ||--o{ CLOSE_DEPENDENCY : depends_on_version_id
    CLOSE_PERIOD ||--o{ CLOSE_ACTION : period_id
    CLOSE_VERSION |o--o{ CLOSE_ACTION : version_id
```

## 08 실행관리·금액평가
```mermaid
erDiagram
    WAREHOUSE {
        string warehouse_id PK
        string warehouse_code UK
        string warehouse_name
        string active_yn
    }
    DOC_LINE {
        string line_id PK
        string doc_id FK
        int line_no
        string product_id FK
        decimal qty
        string requested_lot_id FK
        string requested_serial_id FK
        string customer_rule_id FK
        int min_remaining_days
        date promise_on
        string status
    }
    WORK_EVENT {
        string event_id PK
        string line_id FK
        string detail_id FK
        string approval_id FK
        string event_type
        string event_key UK
        datetime occurred_at
        datetime confirmed_at
        datetime effective_at
        date original_business_date
        date posting_business_date
        datetime recorded_at
    }
    PRODUCT {
        string product_id PK
        string product_code UK
        string product_name
        string base_uom
        string active_yn
    }
    CLOSE_VERSION {
        string version_id PK
        string period_id FK
        string run_scope_id FK
        int version_no
        datetime knowledge_cutoff
        datetime generated_at
        datetime approved_at
        string approved_by
        string status
    }
    PROCESS_RUN {
        string run_id PK
        string run_type
        date business_date
        datetime started_at
        datetime ended_at
        string status
        datetime cutoff_at
    }
    PROCESS_SCOPE {
        string run_scope_id PK
        string run_id FK
        string warehouse_id FK
        string scope_type
        datetime started_at
        datetime ended_at
        string status
        int success_count
        int fail_count
    }
    PROCESS_ERROR {
        string error_id PK
        string run_scope_id FK
        string event_id FK
        string error_code
        string error_text
        datetime occurred_at
        datetime resolved_at
    }
    COST_EVENT {
        string cost_event_id PK
        string line_id FK
        string event_id FK
        string cost_type
        decimal amount
        string currency
        date posting_date
        datetime recorded_at
    }
    VALUATION_RUN {
        string valuation_id PK
        string version_id FK
        string run_scope_id FK
        string method
        string currency
        string valuation_version
        string status
        datetime approved_at
    }
    VALUATION_DETAIL {
        string valuation_id PK, FK
        string product_id PK, FK
        string valuation_group PK
        decimal closing_qty
        decimal inventory_cost
        decimal write_down
        decimal carrying_amount
    }
    PRODUCT ||--o{ DOC_LINE : product_id
    DOC_LINE ||--o{ WORK_EVENT : line_id
    PROCESS_SCOPE |o--o{ CLOSE_VERSION : run_scope_id
    PROCESS_RUN ||--o{ PROCESS_SCOPE : run_id
    WAREHOUSE |o--o{ PROCESS_SCOPE : warehouse_id
    PROCESS_SCOPE ||--o{ PROCESS_ERROR : run_scope_id
    WORK_EVENT |o--o{ PROCESS_ERROR : event_id
    DOC_LINE ||--o{ COST_EVENT : line_id
    WORK_EVENT |o--o{ COST_EVENT : event_id
    CLOSE_VERSION ||--o{ VALUATION_RUN : version_id
    PROCESS_SCOPE |o--o{ VALUATION_RUN : run_scope_id
    VALUATION_RUN ||--o{ VALUATION_DETAIL : valuation_id
    PRODUCT ||--o{ VALUATION_DETAIL : product_id
```

## 전체 엔터티 및 FK 사전

| 엔터티 | 한 건의 업무적 의미 | FK 참조 |
|---|---|---|
| `PARTY` | 거래처 | — |
| `PARTY_ROLE` | 거래처 역할 | `party_id` → `PARTY` |
| `WAREHOUSE` | 물류센터 | — |
| `PRODUCT` | 상품 | — |
| `PRODUCT_POLICY` | 상품 관리정책 이력 | `product_id` → `PRODUCT` |
| `CUSTOMER_PRODUCT_RULE` | 고객별 출고조건 이력 | `customer_id` → `PARTY`; `product_id` → `PRODUCT` |
| `WAREHOUSE_PRODUCT` | 센터 취급상품 | `warehouse_id` → `WAREHOUSE`; `product_id` → `PRODUCT` |
| `LOT` | 제조 LOT | `product_id` → `PRODUCT`; `manufacturer_id` → `PARTY` |
| `SERIAL_UNIT` | 개별 제품 | `product_id` → `PRODUCT`; `lot_id` → `LOT` (선택); `manufacturer_id` → `PARTY` |
| `STOCK_IDENTITY` | 재고 식별대상 | `product_id` → `PRODUCT`; `lot_id` → `LOT` (선택); `serial_id` → `SERIAL_UNIT` (선택) |
| `STOCK_POSITION` | 재고 위치 | `warehouse_id` → `WAREHOUSE` (선택); `dispatch_detail_id` → `EXEC_DETAIL` (선택) |
| `DOC` | 업무전표 | `party_id` → `PARTY` (선택); `source_wh_id` → `WAREHOUSE` (선택); `dest_wh_id` → `WAREHOUSE` (선택) |
| `DOC_LINE` | 업무전표 상품행 | `doc_id` → `DOC`; `product_id` → `PRODUCT`; `requested_lot_id` → `LOT` (선택); `requested_serial_id` → `SERIAL_UNIT` (선택); `customer_rule_id` → `CUSTOMER_PRODUCT_RULE` (선택) |
| `DOC_LINE_LINK` | 업무행 연계 | `from_line_id` → `DOC_LINE`; `to_line_id` → `DOC_LINE` |
| `DOC_ACTION` | 전표 처리·승인 이력 | `doc_id` → `DOC`; `line_id` → `DOC_LINE` (선택) |
| `EXEC_DETAIL` | 실제 작업 상세 | `line_id` → `DOC_LINE`; `identity_id` → `STOCK_IDENTITY`; `source_position_id` → `STOCK_POSITION` (선택); `dest_position_id` → `STOCK_POSITION` (선택) |
| `TRANSPORT_TRIP` | 운송 회차 | `dispatch_doc_id` → `DOC`; `carrier_id` → `PARTY` |
| `TRANSFER_TRACE` | 출발·인수 추적 | `dispatch_detail_id` → `EXEC_DETAIL`; `receive_detail_id` → `EXEC_DETAIL` |
| `RECEIPT_LAYER` | 반입 출처·FIFO 층 | `identity_id` → `STOCK_IDENTITY`; `origin_event_id` → `WORK_EVENT`; `origin_detail_id` → `EXEC_DETAIL` (선택) |
| `STOCK_POOL` | 센터·상품 식별별 예약풀 | `warehouse_id` → `WAREHOUSE`; `identity_id` → `STOCK_IDENTITY` |
| `RESTRICTION_CASE` | 출고제한 근거 | `recall_id` → `RECALL_CASE` (선택); `issue_id` → `DISCREPANCY` (선택); `source_line_id` → `DOC_LINE` (선택) |
| `RESTRICTION_ACTION` | 출고제한 적용·해제 이력 | `restriction_id` → `RESTRICTION_CASE`; `event_id` → `WORK_EVENT` (선택) |
| `RESTRICTION_SET` | 제한 사유 집합 | — |
| `RESTRICTION_MEMBER` | 제한 집합 구성 | `set_id` → `RESTRICTION_SET`; `restriction_id` → `RESTRICTION_CASE` |
| `STOCK_SLICE` | 재고 세부 관리대상 | `position_id` → `STOCK_POSITION`; `identity_id` → `STOCK_IDENTITY`; `layer_id` → `RECEIPT_LAYER` (선택); `set_id` → `RESTRICTION_SET`; `pool_id` → `STOCK_POOL` (선택) |
| `STOCK_BALANCE` | 현재 보유재고 | `slice_id` → `STOCK_SLICE` |
| `WORK_EVENT` | 확정 재고업무 사실 | `line_id` → `DOC_LINE`; `detail_id` → `EXEC_DETAIL` (선택); `approval_id` → `ADJ_DECISION` (선택) |
| `EVENT_LINK` | 정정·상쇄 업무 연결 | `prior_event_id` → `WORK_EVENT`; `new_event_id` → `WORK_EVENT` |
| `EVENT_POSTING` | 재고 반영상태 | `event_id` → `WORK_EVENT` |
| `STOCK_LEDGER` | 재고수불원장 | `event_id` → `WORK_EVENT`; `slice_id` → `STOCK_SLICE` |
| `RESERVATION` | 재고예약 | `request_line_id` → `DOC_LINE` |
| `RESERVE_COVERAGE` | 예약 수량의 재고풀 확보 | `reservation_id` → `RESERVATION`; `pool_id` → `STOCK_POOL` |
| `RESERVATION_CHANGE` | 예약변동 이력 | `coverage_id` → `RESERVE_COVERAGE`; `event_id` → `WORK_EVENT` (선택) |
| `ALLOCATION` | 실제 보관위치 할당 | `coverage_id` → `RESERVE_COVERAGE`; `slice_id` → `STOCK_SLICE` |
| `ALLOCATION_CHANGE` | 할당·피킹 변동 | `allocation_id` → `ALLOCATION`; `event_id` → `WORK_EVENT` (선택) |
| `COUNT_SESSION` | 실사계획 및 실행 | `warehouse_id` → `WAREHOUSE` |
| `COUNT_TARGET` | 실사 대상 및 기준 | `count_id` → `COUNT_SESSION`; `position_id` → `STOCK_POSITION`; `identity_id` → `STOCK_IDENTITY` (선택) |
| `COUNT_OBSERVATION` | 실사 회차별 관측 | `target_id` → `COUNT_TARGET` |
| `COUNT_RESULT` | 실사 최종 확정 | `target_id` → `COUNT_TARGET`; `observation_id` → `COUNT_OBSERVATION` |
| `DISCREPANCY` | 재고 불일치 사건 | — |
| `ISSUE_SOURCE` | 불일치 원천 업무 근거 | `issue_id` → `DISCREPANCY`; `line_id` → `DOC_LINE` (선택); `detail_id` → `EXEC_DETAIL` (선택); `event_id` → `WORK_EVENT` (선택); `position_id` → `STOCK_POSITION` (선택); `identity_id` → `STOCK_IDENTITY` (선택) |
| `ISSUE_OBSERVATION` | 불일치와 실사 근거 | `issue_id` → `DISCREPANCY`; `result_id` → `COUNT_RESULT` |
| `ISSUE_ACTION` | 불일치 조치 | `issue_id` → `DISCREPANCY`; `line_id` → `DOC_LINE` (선택); `event_id` → `WORK_EVENT` (선택) |
| `ADJ_DECISION` | 조정 상품행 승인 | `line_id` → `DOC_LINE`; `action_id` → `DOC_ACTION` |
| `RECALL_CASE` | 리콜 지시·관리 | `manufacturer_id` → `PARTY` |
| `RECALL_TARGET` | 리콜 대상 식별 | `recall_id` → `RECALL_CASE`; `product_id` → `PRODUCT`; `lot_id` → `LOT` (선택); `serial_id` → `SERIAL_UNIT` (선택) |
| `RECALL_EXPOSURE` | 판매분 회수 대상 | `recall_target_id` → `RECALL_TARGET`; `ship_detail_id` → `EXEC_DETAIL` |
| `RECALL_RECOVERY` | 리콜 회수확정 근거 | `exposure_id` → `RECALL_EXPOSURE`; `return_detail_id` → `EXEC_DETAIL` |
| `PROCESS_RUN` | 배치·검증 실행 | — |
| `PROCESS_SCOPE` | 실행 관리범위 | `run_id` → `PROCESS_RUN`; `warehouse_id` → `WAREHOUSE` (선택) |
| `PROCESS_ERROR` | 처리 오류 | `run_scope_id` → `PROCESS_SCOPE`; `event_id` → `WORK_EVENT` (선택) |
| `DAILY_STOCK` | 일별 재고 집계본 | `slice_id` → `STOCK_SLICE`; `run_scope_id` → `PROCESS_SCOPE` |
| `CLOSE_PERIOD` | 마감 관리기간·범위 | `warehouse_id` → `WAREHOUSE` (선택) |
| `CLOSE_VERSION` | 마감 확정·검토본 | `period_id` → `CLOSE_PERIOD`; `run_scope_id` → `PROCESS_SCOPE` (선택) |
| `CLOSE_BALANCE` | 마감 재고 상세 | `version_id` → `CLOSE_VERSION`; `slice_id` → `STOCK_SLICE` |
| `CLOSE_DEPENDENCY` | 마감본 간 연결 | `version_id` → `CLOSE_VERSION`; `depends_on_version_id` → `CLOSE_VERSION` |
| `CLOSE_ACTION` | 마감 신청·취소·승인 이력 | `period_id` → `CLOSE_PERIOD`; `version_id` → `CLOSE_VERSION` (선택) |
| `COST_EVENT` | 원가 발생·정정 근거 | `line_id` → `DOC_LINE`; `event_id` → `WORK_EVENT` (선택) |
| `VALUATION_RUN` | 재고금액 평가 실행 | `version_id` → `CLOSE_VERSION`; `run_scope_id` → `PROCESS_SCOPE` (선택) |
| `VALUATION_DETAIL` | 평가 결과 상세 | `valuation_id` → `VALUATION_RUN`; `product_id` → `PRODUCT` |

## 주요 업무 무결성 및 설계 결정

1. 재고 식별대상(STOCK_IDENTITY)은 상품·LOT·Serial의 관리정책별 식별 조합이다. 일반 상품은 상품만, LOT 상품은 상품+검증된 LOT, 개별관리 상품은 상품+검증된 Serial(필요시 LOT)이다. 제조번호/Serial의 정확한 유일성 범위는 TBD-017 검증 전 임의로 확정하지 않는다. 제품·LOT·Serial의 상호 소속이 일치해야 한다. 상품 정책 이력 및 CUSTOMER_PRODUCT_RULE은 동일 업무 범위 내 적용기간 중복 금지. 고객 출고조건은 요청 시 합의된 기준과 적용 규칙을 기록한다.
2. STOCK_POSITION은 실제 장소, 센터 내부 작업 중 위치, 센터 간 운송 위치를 구분한다. 전자는 센터 소속 필수, 센터 간 이동 중 위치는 센터 미귀속이고 출발 EXEC_DETAIL 연결 필수(출발분당 하나). 운송 중과 도착 인수대기는 작업상태로 구분한다. 내부 이동 중은 센터 보유재고에 포함한다. 센터 위치 코드의 유일성은 센터 범위 내 적용.
3. STOCK_SLICE는 동일 위치·재고식별·반입출처·품질·제한집합에 속한 재고 구획이다. 같은 조합은 논리적으로 유일(선택항목의 NULL도 같은 값으로 간주). STOCK_BALANCE는 구획당 현재 수량 1건. LOT/Serial 관리와 별개로 FIFO 추적이 필요한 경우 RECEIPT_LAYER를 유지한다. 이 층의 최초 수불 출처는 불변, 이동·품질변경 때 유지한다. 이동/반품 시 FIFO 기준은 TBD-020. 단일 Serial의 회사 전체 양수 보유수량은 최대 1. 재고구획 정의와 제한집합 구성은 불변으로 유지하며, 일부 제한은 수량을 분할하여 새로운 구획으로 이동한다.
4. RESTRICTION_SET_MEMBER는 제한 사유 집합의 중복 없는 구성이고, 빈 집합도 유효하다. 여러 사유가 같은 구획에 걸려 있어도 보유재고를 한 번만 제외한다. 제한 발생/해제·기한 경과는 실제 효력시점과 기록시점을 구분하며 예약/반출 직전에도 확인한다. 제한 사유의 적용·해제·정정은 RESTRICTION_ACTION에서 업무 효력시간과 기록시간을 보존하며 관련 WORK_EVENT를 추적한다. 활성 기간 변경의 과거 상태는 이력으로 재구성한다. 출고 제한과 품질은 독립이다.
5. DOC 및 DOC_LINE은 공통 전표 형식(슈퍼타입)이다. DOC_TYPE에 따라 반입예정/도착/검수/반입확정/반출요청/반출확정/이동요청/이동출발/이동인수/반송/반품/취소/조정/초기재고/상태전환 등 업무를 구분한다. DOC_LINE_LINK는 요청-실행, 취소, 정정 등 관계와 수량을 추적한다. 유형별 필수항목·허용 연결 방향·수량 제한을 검증해야 하며 단순 코드값만으로 충분하지 않다. line_no는 doc_id 내 유일. DOC_ACTION은 헤더 또는 상세 상태전이·승인 이력. 문서 상태는 상세의 처리 결과와 모순되지 않아야 한다. 실행 상세와 출발·도착 추적을 통해 분할 작업 지원. 출발 전표 한 건은 운송 회차 하나에 대응(복수 차량이면 출발 전표 분리), 인수·반송·승인분실 합은 해당 출발분을 초과하지 않음.
6. WORK_EVENT 한 건은 재고 영향이 있는 확정 업무 사실의 한 실행 단위(원천 line 및 실행 detail, 승인 근거와 일치). event_key는 요청번호가 아니라 실제 확정 단위를 식별하는 멱등키다. WORK_EVENT는 예약 관련 변경의 근거로도 참조 가능하나 보유재고 변동 없는 단순 예약 자체는 STOCK_LEDGER에 기록하지 않는다. STOCK_LEDGER 한 행은 event_id+leg_no 단위의 증감 효과. 이동/상태 전환은 -/+ 효과 합이 0. EVENT_POSTING은 원장과 현재고가 일관되게 적용된 시점을 나타낸다. 원장 효과와 현재고·예약 사용의 업무적 원자성을 보장하며 실패·재시도 시 중복 증가하지 않는다. 미반영 이벤트는 공식 반영재고 합계에서 제외하되 기대재고 검증에는 포함. 초기재고도 근거 이벤트 필요. posting_seq는 처리 순서 확인용; 업무 순서는 실제 확정 순서와 별도로 결정(TBD-029).
7. 정정은 최초 업무를 삭제하지 않고 EVENT_LINK로 연결한 차액/역분개 효과를 기록한다. occurred_at, confirmed_at, effective_at, original_business_date, posting_business_date, recorded_at, applied_at을 혼용하지 않는다. 동일 사건의 소급 반영과 당월 반영 중복 금지. 정정한 업무시점의 순변동과 시스템 당시 인식 결과를 분리 재구성. 출고제한과 예약도 당시 효력/기록 시간 이력으로 조회한다.
8. RESERVATION은 반출/이동 요청행의 예약 의사결정. RESERVE_COVERAGE는 센터·재고식별별 가용풀에서 확보된 수량 근거. 일반 LOT 예약은 내부적으로 잠정 LOT에 귀속하되 위치 고정 전 재배분 가능(고객 지정 조건은 유지). 일반 Serial 예약도 내부적으로 개체를 잠정 확보할 수 있다. 예약잔량은 RESERVATION_CHANGE의 합, 할당잔량은 ALLOCATION_CHANGE의 합. 예약풀의 가용량은 해당 풀의 정상·비제한 보유재고에서 유효 예약을 제외한 값. 하나의 위치 없는 예약을 여러 실제 구획에 할당할 수 있으나 할당 합은 유효예약 이하. 구획별 할당량은 출고 가능한 물리재고 이하. 피킹으로 위치가 바뀌면 할당 대상도 변경하고 기존 예약을 중복 차감하지 않는다. 불량/리콜/분실 발생 시 영향 예약 조정과 수불이 일관되게 처리되어야 한다.
9. 실사 대상은 위치·재고식별·품질 단위(원가층·제한집합과 반드시 같지 않음). 미식별은 identity_id 없이 관측 가능, 0과 미실사 구분. 각 관측은 계수시점 기준 기대수량과 실제수량 보존. 최종 확정은 선택 관측과 확정 근거 기록; 재확정 시 이전 결과 유지. ISSUE_SOURCE는 이동 불일치 등 실사 외의 원천 업무 근거를 연결한다. 여러 실사가 하나의 불일치에 연결될 수 있고 하나의 불일치에 여러 조치가 가능. 수량조정은 ADJ_DECISION의 승인된 범위에서만 WORK_EVENT로 반영; 정정·조정·단순 위치/품질 정정을 구분. 승인 후 반영전 취소와 역조정 구분. 실사·조정 대상의 LOT/Serial·위치는 원천 상세 및 원장으로 확인.
10. RECALL_TARGET은 상품과 제조 LOT 또는 개별 제품을 기준으로 범위 지정(LOT 범위는 해당 LOT 내 모든 개체 포함). RECALL_EXPOSURE는 실제 판매 실행상세 기준 회수 대상량이며 재판매·반품 이력을 차감해 중복 대상을 방지. 회수 반입은 RECALL_RECOVERY로 추적. 판매제한은 RESTRICTION_CASE로 연결하고 재고수량 자체를 임의 증가/감소시키지 않는다.
11. DAILY_STOCK은 희소 집계(변동 있는 구획/일자와 필요한 0 전환·초기 기준) 및 집계 버전의 논리 후보. 무수불일은 직전 유효 기말로 조회하되 처리범위 완료, 관리대상, 기준시점과 버전 확인 필수. 수불 유형별 상세 집계는 원장에서 제공하고 단순 재고 시점 수량은 기간 합산하지 않는다. business_date+slice_id+run_scope_id는 유일. 현재고는 원장으로 재구성 가능하지만 성능을 위해 별도 현재 수량을 유지하는 결정.
12. CLOSE_PERIOD는 범위(센터/운송 중/전사), 기간(일/월)을 식별. CLOSE_VERSION은 잠정·확정·재확정 결과. version_no는 period_id 내 유일. CLOSE_BALANCE는 확정 당시 구획별 수량. CLOSE_DEPENDENCY는 전기 공식 확정본 및 회사 전체 마감에 사용한 하위 범위의 확정본을 추적. 전사 집계는 같은 범위 중복 합산 금지. 마감 승인 대상 버전과 승인 시의 집계가 같아야 하며 변경 시 재승인. 이전 확정본은 보존하고 최신 공식본은 원자적으로 교체. 마감취소는 CLOSE_ACTION의 권한 승인으로 제한적으로 허용. 이월은 신규 수불 아님. 다기간 재마감은 연결된 버전 전체의 승인과 정합성 보장 필요.
13. PROCESS_RUN/PROCESS_SCOPE/PROCESS_ERROR는 실행·실행범위·오류의 이력이며 업무 사실이나 마감승인 자체와 동일하지 않음. 동일 범위 재실행도 실행기록 보존, 오류와 실제 수불 영향은 독립적으로 검증.
14. COST_EVENT와 VALUATION_RUN/DETAIL은 회계 확장용 잠정 모형. 수량과 원가/금액평가는 분리. 원가정정은 수량 변동을 자동 발생시키지 않음. 실제 원가층 배분, 회계계정, 통화 환산, 세금, 매출원가 및 평가손실의 세부 모델은 회계 요구사항 확정 후 별도 설계.
15. 사용자·승인권자·코드·단위 마스터는 공통 시스템 참조로 가정하여 상세 ERD 생략. 상태값, 수량 정밀도, 자연키의 NULL 처리, 물리 인덱스, 파티션, 보관 정책, 분산 트랜잭션 및 오류복구 구현은 후속 단계. BR-001~371의 주제별 반영 설계안이며 개별 규칙별 완전 추적성/테스트는 아직 미완료.

## 업무 규칙 범위별 검증 지도

| BR 범위 | 대응 주제 | 검증 시나리오 |
|---|---|---|
| 001–024 | 입고·전표·정정 | 분할반입, 검수불량, 잔량 취소, 소급 정정 |
| 025–056 | 예약·출고 | 동시예약, 부분출고, 취소 후 재적치 |
| 057–105 | 이동 | 출발 100, 정상 95, 불량 3, 분실 2, 월경계 |
| 106–165 | 실사·조정 | 비동결 계수, 재실사, 부분 승인, 역조정 |
| 166–237 | LOT·Serial·품질 | FEFO, 고객 기한조건, 제한 중복, 리콜, LOT 불일치 |
| 238–307 | 원장·현재고·일재고 | 수불 중복, 무수불일, 지연 반영, 부분실패, 당시 인식 조회 |
| 308–371 | 마감·이월·평가 | 잠정/확정, 재마감, 당월 조정, 운송 중 재고, 금액평가 |
