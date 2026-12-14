---
status: study
version: "1.0"
---
# 데이터 모델과 버전별 설계 근거

## 반입 업무 V1.2 · 승인

[[INBOUND-ERD-v1.2|반입 관계도와 편집용 도면]] · [[ADR-002]] · [[REQ-002]] · [[INV-001]]

|카드|업무명|한 행의 의미|
|---|---|---|
|[[INBOUND_ORDER]]|반입예정|한 화주와 한 센터에 대해 접수한 예정 전표 한 장이다.|
|[[INBOUND_LINE]]|반입예정상세|한 예정 전표에서 상품과 예정 수량을 약속한 한 줄이다.|
|[[ARRIVAL]]|상품도착|한 센터에 실물이 한 번 도착한 사건이다.|
|[[ARRIVAL_LINE]]|상품도착상세|한 도착에서 같은 실상품·화주·LOT·단위·처리 조건을 가진 실물 한 묶음이다.|
|[[INSPECTION]]|반입검수|한 도착상세의 특정 물량을 한 차수에 판정한 기록이다.|
|[[RECEIPT]]|반입확정|동일 화주와 센터의 확정상세를 한 번에 승인하는 전표 한 장이다.|
|[[RECEIPT_LINE]]|반입확정상세|한 도착상세에서 한 구획으로 인수한 한 번의 확정분이다.|
|[[CUSTODY_MOVEMENT]]|인수 전 실물 이동|한 도착상세에서 발생한 도착·이동·인수 전환·공급처 회수 중 한 사건이다.|

구매발주 두 엔터티는 ERP 선택 연동으로 분리한다. 미인수 실물 이동을 추가한다. 아래 쪽수는 보관한 V1.1 원본 기준이다. 같은 이름의 반입 카드는 위 승인 내용을 반영했다.

## V1.1 원본 찾아보기

[ERD 7쪽 PDF](../90-reference/PRJ-001-Inventory-ERD.pdf) · [[PRJ-001_Logical_ERD_v0.1|초기 60개 정의와 관계도]]

같은 영문명은 비교의 출발점이다. 이름이 다르면 삭제 여부나 동일성을 추정하지 않는다. 키 표기는 도면 기준이며 물리 DDL 검증 전이다.

- [[PRODUCT]] 상품 · 1쪽
- [[LOT]] 제조 로트 · 1쪽
- [[PARTY]] 거래주체 · 1쪽
- [[LOCATION]] 보관위치 · 1쪽
- [[WAREHOUSE]] 물류센터 · 1쪽
- [[STOCK_SLICE]] 재고구획 · 1쪽
- [[STOCK_BALANCE]] 현재고 · 1쪽
- [[STOCK_LEDGER]] 재고수불원장 · 1쪽
- [[WORK_EVENT]] 재고업무이벤트 · 1쪽
- [[PURCHASE_ORDER]] 구매발주 · 4쪽
- [[PURCHASE_LINE]] 발주상세 · 4쪽
- [[INBOUND_ORDER]] 반입예정 · 4쪽
- [[INBOUND_LINE]] 반입예정상세 · 4쪽
- [[ARRIVAL]] 상품도착 · 4쪽
- [[ARRIVAL_LINE]] 도착상세 · 4쪽
- [[INSPECTION]] 반입검수 · 4쪽
- [[RECEIPT]] 반입확정 · 4쪽
- [[RECEIPT_LINE]] 반입확정상세 · 4쪽
- [[PUTAWAY_MOVE]] 적치실적 · 4쪽
- [[INBOUND_CHANGE]] 예정량 변경이력 · 4쪽
- [[SALES_ORDER]] 판매주문 · 5쪽
- [[SALES_LINE]] 주문상세 · 5쪽
- [[OUTBOUND_ORDER]] 반출지시 · 5쪽
- [[OUTBOUND_LINE]] 반출지시상세 · 5쪽
- [[STOCK_AVAIL_CTRL]] 가용재고 제어 · 5쪽
- [[RESERVATION]] 재고예약 · 5쪽
- [[ALLOCATION]] 구획별 할당 · 5쪽
- [[PICK_MOVE]] 피킹실적 · 5쪽
- [[OUTBOUND_CHECK]] 반출검수 · 5쪽
- [[SHIPMENT_LINE]] 반출확정상세 · 5쪽
- [[SHIPMENT]] 반출확정 · 5쪽
- [[OUTBOUND_CANCEL]] 반출 잔량 취소 · 5쪽
- [[PUTBACK_MOVE]] 재적치실적 · 6쪽

## v0.1 한 행의 의미와 FK

|초기 엔터티|의미|FK|동명 카드|
|---|---|---|---|
|PARTY|거래처|—|[[PARTY]]|
|PARTY_ROLE|거래처 역할|`party_id` → `PARTY`|별도 검토|
|WAREHOUSE|물류센터|—|[[WAREHOUSE]]|
|PRODUCT|상품|—|[[PRODUCT]]|
|PRODUCT_POLICY|상품 관리정책 이력|`product_id` → `PRODUCT`|별도 검토|
|CUSTOMER_PRODUCT_RULE|고객별 출고조건 이력|`customer_id` → `PARTY`; `product_id` → `PRODUCT`|별도 검토|
|WAREHOUSE_PRODUCT|센터 취급상품|`warehouse_id` → `WAREHOUSE`; `product_id` → `PRODUCT`|별도 검토|
|LOT|제조 LOT|`product_id` → `PRODUCT`; `manufacturer_id` → `PARTY`|[[LOT]]|
|SERIAL_UNIT|개별 제품|`product_id` → `PRODUCT`; `lot_id` → `LOT` (선택); `manufacturer_id` → `PARTY`|별도 검토|
|STOCK_IDENTITY|재고 식별대상|`product_id` → `PRODUCT`; `lot_id` → `LOT` (선택); `serial_id` → `SERIAL_UNIT` (선택)|별도 검토|
|STOCK_POSITION|재고 위치|`warehouse_id` → `WAREHOUSE` (선택); `dispatch_detail_id` → `EXEC_DETAIL` (선택)|별도 검토|
|DOC|업무전표|`party_id` → `PARTY` (선택); `source_wh_id` → `WAREHOUSE` (선택); `dest_wh_id` → `WAREHOUSE` (선택)|별도 검토|
|DOC_LINE|업무전표 상품행|`doc_id` → `DOC`; `product_id` → `PRODUCT`; `requested_lot_id` → `LOT` (선택); `requested_serial_id` → `SERIAL_UNIT` (선택); `customer_rule_id` → `CUSTOMER_PRODUCT_RULE` (선택)|별도 검토|
|DOC_LINE_LINK|업무행 연계|`from_line_id` → `DOC_LINE`; `to_line_id` → `DOC_LINE`|별도 검토|
|DOC_ACTION|전표 처리·승인 이력|`doc_id` → `DOC`; `line_id` → `DOC_LINE` (선택)|별도 검토|
|EXEC_DETAIL|실제 작업 상세|`line_id` → `DOC_LINE`; `identity_id` → `STOCK_IDENTITY`; `source_position_id` → `STOCK_POSITION` (선택); `dest_position_id` → `STOCK_POSITION` (선택)|별도 검토|
|TRANSPORT_TRIP|운송 회차|`dispatch_doc_id` → `DOC`; `carrier_id` → `PARTY`|별도 검토|
|TRANSFER_TRACE|출발·인수 추적|`dispatch_detail_id` → `EXEC_DETAIL`; `receive_detail_id` → `EXEC_DETAIL`|별도 검토|
|RECEIPT_LAYER|반입 출처·FIFO 층|`identity_id` → `STOCK_IDENTITY`; `origin_event_id` → `WORK_EVENT`; `origin_detail_id` → `EXEC_DETAIL` (선택)|별도 검토|
|STOCK_POOL|센터·상품 식별별 예약풀|`warehouse_id` → `WAREHOUSE`; `identity_id` → `STOCK_IDENTITY`|별도 검토|
|RESTRICTION_CASE|출고제한 근거|`recall_id` → `RECALL_CASE` (선택); `issue_id` → `DISCREPANCY` (선택); `source_line_id` → `DOC_LINE` (선택)|별도 검토|
|RESTRICTION_ACTION|출고제한 적용·해제 이력|`restriction_id` → `RESTRICTION_CASE`; `event_id` → `WORK_EVENT` (선택)|별도 검토|
|RESTRICTION_SET|제한 사유 집합|—|별도 검토|
|RESTRICTION_MEMBER|제한 집합 구성|`set_id` → `RESTRICTION_SET`; `restriction_id` → `RESTRICTION_CASE`|별도 검토|
|STOCK_SLICE|재고 세부 관리대상|`position_id` → `STOCK_POSITION`; `identity_id` → `STOCK_IDENTITY`; `layer_id` → `RECEIPT_LAYER` (선택); `set_id` → `RESTRICTION_SET`; `pool_id` → `STOCK_POOL` (선택)|[[STOCK_SLICE]]|
|STOCK_BALANCE|현재 보유재고|`slice_id` → `STOCK_SLICE`|[[STOCK_BALANCE]]|
|WORK_EVENT|확정 재고업무 사실|`line_id` → `DOC_LINE`; `detail_id` → `EXEC_DETAIL` (선택); `approval_id` → `ADJ_DECISION` (선택)|[[WORK_EVENT]]|
|EVENT_LINK|정정·상쇄 업무 연결|`prior_event_id` → `WORK_EVENT`; `new_event_id` → `WORK_EVENT`|별도 검토|
|EVENT_POSTING|재고 반영상태|`event_id` → `WORK_EVENT`|별도 검토|
|STOCK_LEDGER|재고수불원장|`event_id` → `WORK_EVENT`; `slice_id` → `STOCK_SLICE`|[[STOCK_LEDGER]]|
|RESERVATION|재고예약|`request_line_id` → `DOC_LINE`|[[RESERVATION]]|
|RESERVE_COVERAGE|예약 수량의 재고풀 확보|`reservation_id` → `RESERVATION`; `pool_id` → `STOCK_POOL`|별도 검토|
|RESERVATION_CHANGE|예약변동 이력|`coverage_id` → `RESERVE_COVERAGE`; `event_id` → `WORK_EVENT` (선택)|별도 검토|
|ALLOCATION|실제 보관위치 할당|`coverage_id` → `RESERVE_COVERAGE`; `slice_id` → `STOCK_SLICE`|[[ALLOCATION]]|
|ALLOCATION_CHANGE|할당·피킹 변동|`allocation_id` → `ALLOCATION`; `event_id` → `WORK_EVENT` (선택)|별도 검토|
|COUNT_SESSION|실사계획 및 실행|`warehouse_id` → `WAREHOUSE`|별도 검토|
|COUNT_TARGET|실사 대상 및 기준|`count_id` → `COUNT_SESSION`; `position_id` → `STOCK_POSITION`; `identity_id` → `STOCK_IDENTITY` (선택)|별도 검토|
|COUNT_OBSERVATION|실사 회차별 관측|`target_id` → `COUNT_TARGET`|별도 검토|
|COUNT_RESULT|실사 최종 확정|`target_id` → `COUNT_TARGET`; `observation_id` → `COUNT_OBSERVATION`|별도 검토|
|DISCREPANCY|재고 불일치 사건|—|별도 검토|
|ISSUE_SOURCE|불일치 원천 업무 근거|`issue_id` → `DISCREPANCY`; `line_id` → `DOC_LINE` (선택); `detail_id` → `EXEC_DETAIL` (선택); `event_id` → `WORK_EVENT` (선택); `position_id` → `STOCK_POSITION` (선택); `identity_id` → `STOCK_IDENTITY` (선택)|별도 검토|
|ISSUE_OBSERVATION|불일치와 실사 근거|`issue_id` → `DISCREPANCY`; `result_id` → `COUNT_RESULT`|별도 검토|
|ISSUE_ACTION|불일치 조치|`issue_id` → `DISCREPANCY`; `line_id` → `DOC_LINE` (선택); `event_id` → `WORK_EVENT` (선택)|별도 검토|
|ADJ_DECISION|조정 상품행 승인|`line_id` → `DOC_LINE`; `action_id` → `DOC_ACTION`|별도 검토|
|RECALL_CASE|리콜 지시·관리|`manufacturer_id` → `PARTY`|별도 검토|
|RECALL_TARGET|리콜 대상 식별|`recall_id` → `RECALL_CASE`; `product_id` → `PRODUCT`; `lot_id` → `LOT` (선택); `serial_id` → `SERIAL_UNIT` (선택)|별도 검토|
|RECALL_EXPOSURE|판매분 회수 대상|`recall_target_id` → `RECALL_TARGET`; `ship_detail_id` → `EXEC_DETAIL`|별도 검토|
|RECALL_RECOVERY|리콜 회수확정 근거|`exposure_id` → `RECALL_EXPOSURE`; `return_detail_id` → `EXEC_DETAIL`|별도 검토|
|PROCESS_RUN|배치·검증 실행|—|별도 검토|
|PROCESS_SCOPE|실행 관리범위|`run_id` → `PROCESS_RUN`; `warehouse_id` → `WAREHOUSE` (선택)|별도 검토|
|PROCESS_ERROR|처리 오류|`run_scope_id` → `PROCESS_SCOPE`; `event_id` → `WORK_EVENT` (선택)|별도 검토|
|DAILY_STOCK|일별 재고 집계본|`slice_id` → `STOCK_SLICE`; `run_scope_id` → `PROCESS_SCOPE`|별도 검토|
|CLOSE_PERIOD|마감 관리기간·범위|`warehouse_id` → `WAREHOUSE` (선택)|별도 검토|
|CLOSE_VERSION|마감 확정·검토본|`period_id` → `CLOSE_PERIOD`; `run_scope_id` → `PROCESS_SCOPE` (선택)|별도 검토|
|CLOSE_BALANCE|마감 재고 상세|`version_id` → `CLOSE_VERSION`; `slice_id` → `STOCK_SLICE`|별도 검토|
|CLOSE_DEPENDENCY|마감본 간 연결|`version_id` → `CLOSE_VERSION`; `depends_on_version_id` → `CLOSE_VERSION`|별도 검토|
|CLOSE_ACTION|마감 신청·취소·승인 이력|`period_id` → `CLOSE_PERIOD`; `version_id` → `CLOSE_VERSION` (선택)|별도 검토|
|COST_EVENT|원가 발생·정정 근거|`line_id` → `DOC_LINE`; `event_id` → `WORK_EVENT` (선택)|별도 검토|
|VALUATION_RUN|재고금액 평가 실행|`version_id` → `CLOSE_VERSION`; `run_scope_id` → `PROCESS_SCOPE` (선택)|별도 검토|
|VALUATION_DETAIL|평가 결과 상세|`valuation_id` → `VALUATION_RUN`; `product_id` → `PRODUCT`|별도 검토|

[[00-Start|홈]]
