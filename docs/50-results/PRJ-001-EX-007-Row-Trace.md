# EX-007 · 처음부터 끝까지 행 단위로 읽는 재고 엔진

[최종 ERD](../25-model/PRJ-001-Physical-ERD-21021bd.md) · [V2.3 기준표](PRJ-001-EX-007-Full-Data-Simulation-v2.3.md) · [SQL 분석도](PRJ-001-EX-007-SQL-Trace.png)

## 읽는 순서

1. STEP 00에서 구획 3개와 통제행을 먼저 확인한다. 01~03은 예정·도착·검수다. 도착한 100개는 인수 전 실물이다.
2. STEP 04에서 COMMAND_RECEIPT 1009 → WORK_EVENT 1010 → STOCK_LEDGER (1010, 1) → STOCK_SLICE 1의 수량 변화를 따라간다. 05의 불량 10개 반송은 인수 전 이동이다.
3. STEP 07~08 적치는 총보유를 유지한다. 10의 미할당 예약 1028은 가용을 80 줄이고, 11은 같은 양을 확보 1031로 이전한다. 13의 피킹은 출고장 확보 1037을 만든다.
4. STEP 15에서 검수 50 중 30만 출하한다. STEP 19에서 남은 20과 새 검수 30을 함께 사용한다. 16과 20은 보류·해제 사건으로 가용만 달라지며 수불 행은 없다.

## 단계별 수량 · EA

구획은 입고장·보관장·출고장 순서다. 미할당·할당·피킹은 같은 확보량의 서로 다른 단계다. 보유와 더하지 않는다.

| STEP | 업무 | 미인수 | 입고장 | 보관장 | 출고장 | 보유 | 미할당 | 할당 | 피킹 | 보류 | 가용 | 출하누계 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 0 | 초기 데이터 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 1 | 반입예정 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 2 | 상품도착 100 | 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 3 | 반입검수 합격90 / 불합격10 | 100 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| 4 | 반입확정 90 | 10 | 90 | 0 | 0 | 90 | 0 | 0 | 0 | 0 | 0 | 0 |
| 5 | 미인수 불량 10 반송 | 0 | 90 | 0 | 0 | 90 | 0 | 0 | 0 | 0 | 0 | 0 |
| 6 | 적치지시 90 | 0 | 90 | 0 | 0 | 90 | 0 | 0 | 0 | 0 | 0 | 0 |
| 7 | 1차 적치 60 | 0 | 30 | 60 | 0 | 90 | 0 | 0 | 0 | 0 | 60 | 0 |
| 8 | 2차 적치 30 | 0 | 0 | 90 | 0 | 90 | 0 | 0 | 0 | 0 | 90 | 0 |
| 9 | 반출지시 80 | 0 | 0 | 90 | 0 | 90 | 0 | 0 | 0 | 0 | 90 | 0 |
| 10 | 재고예약 80 | 0 | 0 | 90 | 0 | 90 | 80 | 0 | 0 | 0 | 10 | 0 |
| 11 | 재고할당 80 | 0 | 0 | 90 | 0 | 90 | 0 | 80 | 0 | 0 | 10 | 0 |
| 12 | 피킹지시 80 | 0 | 0 | 90 | 0 | 90 | 0 | 80 | 0 | 0 | 10 | 0 |
| 13 | 1차 피킹 50 | 0 | 0 | 40 | 50 | 90 | 0 | 30 | 50 | 0 | 10 | 0 |
| 14 | 반출검수 50 합격 | 0 | 0 | 40 | 50 | 90 | 0 | 30 | 50 | 0 | 10 | 0 |
| 15 | 1차 반출확정 30 | 0 | 0 | 40 | 20 | 60 | 0 | 30 | 20 | 0 | 10 | 30 |
| 16 | 자유재고 5 보류 | 0 | 0 | 40 | 20 | 60 | 0 | 30 | 20 | 5 | 5 | 30 |
| 17 | 2차 피킹 30 | 0 | 0 | 10 | 50 | 60 | 0 | 0 | 50 | 5 | 5 | 30 |
| 18 | 추가 반출검수 30 합격 | 0 | 0 | 10 | 50 | 60 | 0 | 0 | 50 | 5 | 5 | 30 |
| 19 | 2차 반출확정 50 | 0 | 0 | 10 | 0 | 10 | 0 | 0 | 0 | 5 | 5 | 80 |
| 20 | 보류 5 해제 | 0 | 0 | 10 | 0 | 10 | 0 | 0 | 0 | 0 | 10 | 80 |

## 전표별 쓰기 순서

제공된 PostgreSQL EX-007 주석 로그의 DML과 바인드를 21021bd의 SQLite 스키마에 재적용한 결과다. 초기화는 03_masters와 12_ex007을 사용했다. INSERT는 기본값을 포함하며 NULL 열을 생략했다. UPDATE는 바뀐 값만 표시한다. 시각은 기록 여부로 나타내며 로그에서 잘린 해시·응답 본문은 저장 여부만 표시한다. ID는 이 실행의 예다. 새 엔진 실행이나 PostgreSQL 성능 측정 결과로 해석하지 않는다.

<a name="ex007-00"></a>

### STEP 00 · 초기 데이터

업무일은 2026-12-15다. 상품 NB01의 LOT001을 입고장 1, 보관장 2, 출고장 3에 각각 0개로 준비한다. 아래는 초기화 완료 상태다. LAB_SEQ는 SQLite의 초기 번호용이며 이후 식별자는 PostgreSQL 로그를 사용한다.

**PARTY**

| party_id | party_code | name |
|---|---|---|
| 1 | O1 | A사(화주) |
| 2 | B1 | 고객 B |
| 3 | V1 | 공급업체 |

**PRODUCT**

| product_id | product_code | base_uom | name |
|---|---|---|---|
| 1 | NB01 | EA | 노트북 |

**WAREHOUSE**

| warehouse_id | warehouse_code |
|---|---|
| 1 | W1 |

**LOCATION**

| location_id | warehouse_id | location_type | allocatable |
|---|---|---|---|
| 1 | 1 | RECEIVING | N |
| 2 | 1 | STORAGE | Y |
| 3 | 1 | STAGING | N |

**LOT**

| lot_id | product_id | lot_no |
|---|---|---|
| 1 | 1 | LOT001 |

**STOCK_SLICE**

| slice_id | warehouse_id | owner_id | product_id | location_id | lot_id | stock_status | on_hand_qty | allocated_qty | created_at | updated_at |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 1 | 1 | 1 | 1 | 1 | AVAILABLE | 0 | 0 | 시각 기록 | 시각 기록 |
| 2 | 1 | 1 | 1 | 2 | 1 | AVAILABLE | 0 | 0 | 시각 기록 | 시각 기록 |
| 3 | 1 | 1 | 1 | 3 | 1 | AVAILABLE | 0 | 0 | 시각 기록 | 시각 기록 |

**STOCK_AVAIL_CTRL**

| warehouse_id | owner_id | product_id | unalloc_reserved_qty |
|---|---|---|---|
| 1 | 1 | 1 | 0 |

**BE_PERIOD**

| business_day | status |
|---|---|
| 2026-12-15 | OPEN |

**LAB_SEQ**

| id |
|---|
| 999 |

<a name="ex007-01"></a>

### STEP 01 · 반입예정 100


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | BE_DOC_REQUEST | request_id=1000 | source_system WMS, request_key EX007-01, payload_hash 해시 저장 |
| 2 | INSERT | INBOUND_ORDER | inbound_id=1001 | warehouse_id 1, owner_id 1, doc_no IB1, source_party_id 3, inbound_type PURCHASE |
| 3 | INSERT | INBOUND_LINE | inbound_line_id=1002 | inbound_id 1001, line_no 1, product_id 1, plan_base_qty 100, revision_no 1 |
| 4 | UPDATE | BE_DOC_REQUEST | request_id=1000 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 0, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [0, 0] · 가용 0 · 출하 누계 0 EA.

<a name="ex007-02"></a>

### STEP 02 · 상품도착 100


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | BE_DOC_REQUEST | request_id=1003 | source_system WMS, request_key EX007-02, payload_hash 해시 저장 |
| 2 | INSERT | ARRIVAL | arrival_id=1004 | warehouse_id 1, dock_location_id 1, arrived_at 시각 기록, doc_no AR1 |
| 3 | INSERT | ARRIVAL_LINE | arrival_line_id=1005 | arrival_id 1004, owner_id 1, actual_product_id 1, lot_id 1, inbound_line_id 1002, line_no 1, arrived_base_qty 100 |
| 4 | INSERT | CUSTODY_MOVEMENT | custody_move_id=1006 | arrival_line_id 1005, to_location_id 1, move_type ARRIVAL, qty 100 |
| 5 | UPDATE | BE_DOC_REQUEST | request_id=1003 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 0, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [0, 0] · 가용 0 · 출하 누계 0 EA.

<a name="ex007-03"></a>

### STEP 03 · 반입검수 합격90 / 불합격10


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | BE_DOC_REQUEST | request_id=1007 | source_system WMS, request_key EX007-03, payload_hash 해시 저장 |
| 2 | INSERT | INSPECTION | inspection_id=1008 | arrival_line_id 1005, pass_qty 90, fail_qty 10, status ACTIVE, portion_no 1, revision_no 1 |
| 3 | UPDATE | BE_DOC_REQUEST | request_id=1007 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 0, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [0, 0] · 가용 0 · 출하 누계 0 EA.

<a name="ex007-04"></a>

### STEP 04 · 반입확정 90


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1009 | source_system WMS, request_key EX007-04, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1010 | command_id 1009, source_key WMS:E01, payload_hash 해시 저장, event_type RECEIPT, effective_date 2026-12-15, posted_at 시각 기록 |
| 3 | INSERT | RECEIPT | receipt_id=1011 | confirmed_at 시각 기록, owner_id 1, warehouse_id 1, status CONFIRMED |
| 4 | INSERT | RECEIPT_LINE | receipt_line_id=1012 | receipt_id 1011, line_no 1, arrival_line_id 1005, inspection_id 1008, slice_id 1, event_id 1010, confirmed_qty 90 |
| 5 | INSERT | CUSTODY_MOVEMENT | custody_move_id=1013 | arrival_line_id 1005, from_location_id 1, move_type ACCEPT, qty 90, receipt_line_id 1012 |
| 6 | INSERT | STOCK_LEDGER | event_id=1010, leg_no=1 | slice_id 1, on_hand_delta 90, commitment_delta 0 |
| 7 | UPDATE | STOCK_SLICE | slice_id=1 | on_hand_qty 0 → 90, updated_at 시각 갱신 |
| 8 | UPDATE | COMMAND_RECEIPT | command_id=1009 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [90, 0, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [0, 0] · 가용 0 · 출하 누계 0 EA.

<a name="ex007-05"></a>

### STEP 05 · 미인수 불량 10 반송


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | BE_DOC_REQUEST | request_id=1014 | source_system WMS, request_key EX007-05, payload_hash 해시 저장 |
| 2 | INSERT | CUSTODY_MOVEMENT | custody_move_id=1015 | arrival_line_id 1005, from_location_id 1, move_type RETURN, qty 10 |
| 3 | UPDATE | BE_DOC_REQUEST | request_id=1014 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [90, 0, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [0, 0] · 가용 0 · 출하 누계 0 EA.

<a name="ex007-06"></a>

### STEP 06 · 적치지시 90


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | BE_DOC_REQUEST | request_id=1016 | source_system WMS, request_key TP1, payload_hash 해시 저장 |
| 2 | INSERT | WAREHOUSE_TASK | task_id=1017 | task_type PUTAWAY, status READY, warehouse_id 1, owner_id 1, task_no TP1, assigned_user_id 1 |
| 3 | INSERT | WAREHOUSE_TASK_LINE | task_line_id=1018 | task_id 1017, line_no 1, from_slice_id 1, to_location_id 2, receipt_line_id 1012, request_qty 90, completed_qty 0, cancelled_qty 0, status READY |
| 4 | UPDATE | BE_DOC_REQUEST | request_id=1016 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [90, 0, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [0, 0] · 가용 0 · 출하 누계 0 EA.

<a name="ex007-07"></a>

### STEP 07 · 1차 적치 60


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1019 | source_system WMS, request_key EX007-07, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1020 | command_id 1019, source_key WMS:E02, payload_hash 해시 저장, event_type PUTAWAY, effective_date 2026-12-15, posted_at 시각 기록, task_line_id 1018 |
| 3 | INSERT | STOCK_LEDGER | event_id=1020, leg_no=1 | slice_id 1, on_hand_delta -60, commitment_delta 0 |
| 4 | UPDATE | STOCK_SLICE | slice_id=1 | on_hand_qty 90 → 30, updated_at 시각 갱신 |
| 5 | INSERT | STOCK_LEDGER | event_id=1020, leg_no=2 | slice_id 2, on_hand_delta 60, commitment_delta 0 |
| 6 | UPDATE | STOCK_SLICE | slice_id=2 | on_hand_qty 0 → 60, updated_at 시각 갱신 |
| 7 | UPDATE | WAREHOUSE_TASK_LINE | task_line_id=1018 | completed_qty 0 → 60, status READY → IN_PROGRESS |
| 8 | UPDATE | WAREHOUSE_TASK | task_id=1017 | status READY → IN_PROGRESS |
| 9 | UPDATE | COMMAND_RECEIPT | command_id=1019 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [30, 60, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [60, 0] · 가용 60 · 출하 누계 0 EA.

<a name="ex007-08"></a>

### STEP 08 · 2차 적치 30


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1021 | source_system WMS, request_key EX007-08, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1022 | command_id 1021, source_key WMS:E03, payload_hash 해시 저장, event_type PUTAWAY, effective_date 2026-12-15, posted_at 시각 기록, task_line_id 1018 |
| 3 | INSERT | STOCK_LEDGER | event_id=1022, leg_no=1 | slice_id 1, on_hand_delta -30, commitment_delta 0 |
| 4 | UPDATE | STOCK_SLICE | slice_id=1 | on_hand_qty 30 → 0, updated_at 시각 갱신 |
| 5 | INSERT | STOCK_LEDGER | event_id=1022, leg_no=2 | slice_id 2, on_hand_delta 30, commitment_delta 0 |
| 6 | UPDATE | STOCK_SLICE | slice_id=2 | on_hand_qty 60 → 90, updated_at 시각 갱신 |
| 7 | UPDATE | WAREHOUSE_TASK_LINE | task_line_id=1018 | completed_qty 60 → 90, status IN_PROGRESS → DONE |
| 8 | UPDATE | WAREHOUSE_TASK | task_id=1017 | status IN_PROGRESS → DONE |
| 9 | UPDATE | COMMAND_RECEIPT | command_id=1021 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 90, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [90, 0] · 가용 90 · 출하 누계 0 EA.

<a name="ex007-09"></a>

### STEP 09 · 반출지시 80


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | BE_DOC_REQUEST | request_id=1023 | source_system WMS, request_key EX007-09, payload_hash 해시 저장 |
| 2 | INSERT | OUTBOUND_ORDER | outbound_id=1024 | warehouse_id 1, owner_id 1, ship_to_party_id 2, ext_order_no SO1, source_system ERP, split_no 1, status REQUESTED |
| 3 | INSERT | OUTBOUND_LINE | outbound_line_id=1025 | outbound_id 1024, line_no 1, warehouse_id 1, owner_id 1, product_id 1, request_qty 80, issued_qty 0, cancelled_qty 0 |
| 4 | UPDATE | BE_DOC_REQUEST | request_id=1023 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 90, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [90, 0] · 가용 90 · 출하 누계 0 EA.

<a name="ex007-10"></a>

### STEP 10 · 재고예약 80


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1026 | source_system WMS, request_key EX007-10, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1027 | command_id 1026, source_key WMS:E08, payload_hash 해시 저장, event_type RESERVE, effective_date 2026-12-15, posted_at 시각 기록 |
| 3 | INSERT | STOCK_COMMITMENT | commitment_id=1028 | outbound_line_id 1025, warehouse_id 1, owner_id 1, product_id 1, commitment_stage UNALLOCATED, open_qty 0 |
| 4 | UPDATE | STOCK_COMMITMENT | commitment_id=1028 | open_qty 0 → 80 |
| 5 | INSERT | STOCK_LEDGER | event_id=1027, leg_no=1 | commitment_id 1028, on_hand_delta 0, commitment_delta 80, commitment_recorded_at 시각 기록 |
| 6 | UPDATE | STOCK_AVAIL_CTRL | warehouse_id=1, owner_id=1, product_id=1 | unalloc_reserved_qty 0 → 80 |
| 7 | UPDATE | COMMAND_RECEIPT | command_id=1026 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 90, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [80, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [90, 0] · 가용 10 · 출하 누계 0 EA.

<a name="ex007-11"></a>

### STEP 11 · 재고할당 80


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1029 | source_system WMS, request_key EX007-11, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1030 | command_id 1029, source_key WMS:E09, payload_hash 해시 저장, event_type ALLOCATE, effective_date 2026-12-15, posted_at 시각 기록 |
| 3 | UPDATE | STOCK_COMMITMENT | commitment_id=1028 | open_qty 80 → 0 |
| 4 | INSERT | STOCK_LEDGER | event_id=1030, leg_no=1 | commitment_id 1028, on_hand_delta 0, commitment_delta -80, commitment_recorded_at 시각 기록 |
| 5 | INSERT | STOCK_COMMITMENT | commitment_id=1031 | outbound_line_id 1025, warehouse_id 1, owner_id 1, product_id 1, slice_id 2, commitment_stage ALLOCATED, open_qty 0 |
| 6 | UPDATE | STOCK_COMMITMENT | commitment_id=1031 | open_qty 0 → 80 |
| 7 | INSERT | STOCK_LEDGER | event_id=1030, leg_no=2 | slice_id 2, commitment_id 1031, on_hand_delta 0, commitment_delta 80, commitment_recorded_at 시각 기록 |
| 8 | UPDATE | STOCK_SLICE | slice_id=2 | allocated_qty 0 → 80, updated_at 시각 갱신 |
| 9 | UPDATE | STOCK_AVAIL_CTRL | warehouse_id=1, owner_id=1, product_id=1 | unalloc_reserved_qty 80 → 0 |
| 10 | UPDATE | COMMAND_RECEIPT | command_id=1029 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 90, 0] / 할당 [0, 80, 0] · 미할당·할당·피킹 잔량 [0, 80, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [90, 0] · 가용 10 · 출하 누계 0 EA.

<a name="ex007-12"></a>

### STEP 12 · 피킹지시 80


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | BE_DOC_REQUEST | request_id=1032 | source_system WMS, request_key TK1, payload_hash 해시 저장 |
| 2 | INSERT | WAREHOUSE_TASK | task_id=1033 | task_type PICK, status READY, warehouse_id 1, owner_id 1, task_no TK1, assigned_user_id 1 |
| 3 | INSERT | WAREHOUSE_TASK_LINE | task_line_id=1034 | task_id 1033, line_no 1, from_slice_id 2, to_location_id 3, commitment_id 1031, request_qty 80, completed_qty 0, cancelled_qty 0, status READY |
| 4 | UPDATE | BE_DOC_REQUEST | request_id=1032 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 90, 0] / 할당 [0, 80, 0] · 미할당·할당·피킹 잔량 [0, 80, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [90, 0] · 가용 10 · 출하 누계 0 EA.

<a name="ex007-13"></a>

### STEP 13 · 1차 피킹 50


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1035 | source_system WMS, request_key EX007-13, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1036 | command_id 1035, source_key WMS:E04, payload_hash 해시 저장, event_type PICK, effective_date 2026-12-15, posted_at 시각 기록, task_line_id 1034 |
| 3 | INSERT | STOCK_COMMITMENT | commitment_id=1037 | outbound_line_id 1025, warehouse_id 1, owner_id 1, product_id 1, slice_id 3, commitment_stage PICKED, open_qty 0 |
| 4 | INSERT | STOCK_LEDGER | event_id=1036, leg_no=1 | slice_id 2, commitment_id 1031, on_hand_delta -50, commitment_delta -50, commitment_recorded_at 시각 기록 |
| 5 | UPDATE | STOCK_SLICE | slice_id=2 | on_hand_qty 90 → 40, allocated_qty 80 → 30, updated_at 시각 갱신 |
| 6 | INSERT | STOCK_LEDGER | event_id=1036, leg_no=2 | slice_id 3, commitment_id 1037, on_hand_delta 50, commitment_delta 50, commitment_recorded_at 시각 기록 |
| 7 | UPDATE | STOCK_SLICE | slice_id=3 | on_hand_qty 0 → 50, allocated_qty 0 → 50, updated_at 시각 갱신 |
| 8 | UPDATE | STOCK_COMMITMENT | commitment_id=1031 | open_qty 80 → 30 |
| 9 | UPDATE | STOCK_COMMITMENT | commitment_id=1037 | open_qty 0 → 50 |
| 10 | UPDATE | WAREHOUSE_TASK_LINE | task_line_id=1034 | completed_qty 0 → 50, status READY → IN_PROGRESS |
| 11 | UPDATE | WAREHOUSE_TASK | task_id=1033 | status READY → IN_PROGRESS |
| 12 | UPDATE | COMMAND_RECEIPT | command_id=1035 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 40, 50] / 할당 [0, 30, 50] · 미할당·할당·피킹 잔량 [0, 30, 50] · 검수 미사용 [0, 0] · 적치·피킹 완료 [90, 50] · 가용 10 · 출하 누계 0 EA.

<a name="ex007-14"></a>

### STEP 14 · 반출검수 50 합격


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | BE_DOC_REQUEST | request_id=1038 | source_system WMS, request_key EX007-14, payload_hash 해시 저장 |
| 2 | INSERT | OUTBOUND_CHECK | check_id=1039 | commitment_id 1037, pass_qty 50, fail_qty 0, status ACTIVE |
| 3 | UPDATE | BE_DOC_REQUEST | request_id=1038 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 40, 50] / 할당 [0, 30, 50] · 미할당·할당·피킹 잔량 [0, 30, 50] · 검수 미사용 [50, 0] · 적치·피킹 완료 [90, 50] · 가용 10 · 출하 누계 0 EA.

<a name="ex007-15"></a>

### STEP 15 · 1차 반출확정 30


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1040 | source_system WMS, request_key EX007-15, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1041 | command_id 1040, source_key WMS:E05, payload_hash 해시 저장, event_type SHIP, effective_date 2026-12-15, posted_at 시각 기록 |
| 3 | INSERT | SHIPMENT | shipment_id=1042 | confirmed_at 시각 기록, outbound_id 1024, event_id 1041, shipment_no SH-1042, status CONFIRMED |
| 4 | INSERT | SHIPMENT_LINE | shipment_id=1042, seq_no=1 | outbound_id 1024, outbound_line_id 1025, commitment_id 1037, slice_id 3, ship_qty 30 |
| 5 | INSERT | SHIP_CHECK_USE | shipment_id=1042, seq_no=1, check_id=1039 | commitment_id 1037, use_qty 30 |
| 6 | INSERT | STOCK_LEDGER | event_id=1041, leg_no=1 | slice_id 3, commitment_id 1037, on_hand_delta -30, commitment_delta -30, commitment_recorded_at 시각 기록 |
| 7 | UPDATE | STOCK_SLICE | slice_id=3 | on_hand_qty 50 → 20, allocated_qty 50 → 20, updated_at 시각 갱신 |
| 8 | UPDATE | STOCK_COMMITMENT | commitment_id=1037 | open_qty 50 → 20 |
| 9 | UPDATE | OUTBOUND_LINE | outbound_line_id=1025 | issued_qty 0 → 30 |
| 10 | UPDATE | OUTBOUND_ORDER | outbound_id=1024 | status REQUESTED → PARTIALLY_SHIPPED |
| 11 | UPDATE | COMMAND_RECEIPT | command_id=1040 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 40, 20] / 할당 [0, 30, 20] · 미할당·할당·피킹 잔량 [0, 30, 20] · 검수 미사용 [20, 0] · 적치·피킹 완료 [90, 50] · 가용 10 · 출하 누계 30 EA.

<a name="ex007-16"></a>

### STEP 16 · 자유재고 5 보류


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1043 | source_system WMS, request_key EX007-16, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | STOCK_HOLD | hold_id=1044 | slice_id 2, hold_qty 5, hold_reason RECALL_REVIEW |
| 3 | INSERT | WORK_EVENT | event_id=1045 | command_id 1043, source_key WMS:E10, payload_hash 해시 저장, event_type HOLD, effective_date 2026-12-15, posted_at 시각 기록, hold_id 1044, hold_qty_delta 5 |
| 4 | UPDATE | COMMAND_RECEIPT | command_id=1043 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 40, 20] / 할당 [0, 30, 20] · 미할당·할당·피킹 잔량 [0, 30, 20] · 검수 미사용 [20, 0] · 적치·피킹 완료 [90, 50] · 가용 5 · 출하 누계 30 EA.

<a name="ex007-17"></a>

### STEP 17 · 2차 피킹 30


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1046 | source_system WMS, request_key EX007-17, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1047 | command_id 1046, source_key WMS:E06, payload_hash 해시 저장, event_type PICK, effective_date 2026-12-15, posted_at 시각 기록, task_line_id 1034 |
| 3 | INSERT | STOCK_LEDGER | event_id=1047, leg_no=1 | slice_id 2, commitment_id 1031, on_hand_delta -30, commitment_delta -30, commitment_recorded_at 시각 기록 |
| 4 | UPDATE | STOCK_SLICE | slice_id=2 | on_hand_qty 40 → 10, allocated_qty 30 → 0, updated_at 시각 갱신 |
| 5 | INSERT | STOCK_LEDGER | event_id=1047, leg_no=2 | slice_id 3, commitment_id 1037, on_hand_delta 30, commitment_delta 30, commitment_recorded_at 시각 기록 |
| 6 | UPDATE | STOCK_SLICE | slice_id=3 | on_hand_qty 20 → 50, allocated_qty 20 → 50, updated_at 시각 갱신 |
| 7 | UPDATE | STOCK_COMMITMENT | commitment_id=1031 | open_qty 30 → 0 |
| 8 | UPDATE | STOCK_COMMITMENT | commitment_id=1037 | open_qty 20 → 50 |
| 9 | UPDATE | WAREHOUSE_TASK_LINE | task_line_id=1034 | completed_qty 50 → 80, status IN_PROGRESS → DONE |
| 10 | UPDATE | WAREHOUSE_TASK | task_id=1033 | status IN_PROGRESS → DONE |
| 11 | UPDATE | COMMAND_RECEIPT | command_id=1046 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 10, 50] / 할당 [0, 0, 50] · 미할당·할당·피킹 잔량 [0, 0, 50] · 검수 미사용 [20, 0] · 적치·피킹 완료 [90, 80] · 가용 5 · 출하 누계 30 EA.

<a name="ex007-18"></a>

### STEP 18 · 추가 반출검수 30 합격


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | BE_DOC_REQUEST | request_id=1048 | source_system WMS, request_key EX007-18, payload_hash 해시 저장 |
| 2 | INSERT | OUTBOUND_CHECK | check_id=1049 | commitment_id 1037, pass_qty 30, fail_qty 0, status ACTIVE |
| 3 | UPDATE | BE_DOC_REQUEST | request_id=1048 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 10, 50] / 할당 [0, 0, 50] · 미할당·할당·피킹 잔량 [0, 0, 50] · 검수 미사용 [20, 30] · 적치·피킹 완료 [90, 80] · 가용 5 · 출하 누계 30 EA.

<a name="ex007-19"></a>

### STEP 19 · 2차 반출확정 50


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1050 | source_system WMS, request_key EX007-19, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1051 | command_id 1050, source_key WMS:E07, payload_hash 해시 저장, event_type SHIP, effective_date 2026-12-15, posted_at 시각 기록 |
| 3 | INSERT | SHIPMENT | shipment_id=1052 | confirmed_at 시각 기록, outbound_id 1024, event_id 1051, shipment_no SH-1052, status CONFIRMED |
| 4 | INSERT | SHIPMENT_LINE | shipment_id=1052, seq_no=1 | outbound_id 1024, outbound_line_id 1025, commitment_id 1037, slice_id 3, ship_qty 50 |
| 5 | INSERT | SHIP_CHECK_USE | shipment_id=1052, seq_no=1, check_id=1039 | commitment_id 1037, use_qty 20 |
| 6 | INSERT | SHIP_CHECK_USE | shipment_id=1052, seq_no=1, check_id=1049 | commitment_id 1037, use_qty 30 |
| 7 | INSERT | STOCK_LEDGER | event_id=1051, leg_no=1 | slice_id 3, commitment_id 1037, on_hand_delta -50, commitment_delta -50, commitment_recorded_at 시각 기록 |
| 8 | UPDATE | STOCK_SLICE | slice_id=3 | on_hand_qty 50 → 0, allocated_qty 50 → 0, updated_at 시각 갱신 |
| 9 | UPDATE | STOCK_COMMITMENT | commitment_id=1037 | open_qty 50 → 0 |
| 10 | UPDATE | OUTBOUND_LINE | outbound_line_id=1025 | issued_qty 30 → 80 |
| 11 | UPDATE | OUTBOUND_ORDER | outbound_id=1024 | status PARTIALLY_SHIPPED → COMPLETED |
| 12 | UPDATE | COMMAND_RECEIPT | command_id=1050 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 10, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [90, 80] · 가용 5 · 출하 누계 80 EA.

<a name="ex007-20"></a>

### STEP 20 · 보류 5 해제


| 순번 | 처리 | 테이블 | PK | 입력값 또는 변경 전 → 후 |
|---|---|---|---|---|
| 1 | INSERT | COMMAND_RECEIPT | command_id=1053 | source_system WMS, request_key EX007-20, payload_hash 해시 저장, created_at 시각 기록 |
| 2 | INSERT | WORK_EVENT | event_id=1054 | command_id 1053, source_key WMS:E11, payload_hash 해시 저장, event_type RELEASE_HOLD, effective_date 2026-12-15, posted_at 시각 기록, hold_id 1044, hold_qty_delta -5 |
| 3 | UPDATE | STOCK_HOLD | hold_id=1044 | released_at NULL → 시각 기록 |
| 4 | UPDATE | COMMAND_RECEIPT | command_id=1053 | result_data NULL → 응답 저장 |

**커밋 후** 입고장·보관장·출고장 보유 [0, 10, 0] / 할당 [0, 0, 0] · 미할당·할당·피킹 잔량 [0, 0, 0] · 검수 미사용 [0, 0] · 적치·피킹 완료 [90, 80] · 가용 10 · 출하 누계 80 EA.

<a name="ex007-final"></a>

## 종료 시점 · 테이블별 행


| 테이블 | 초기 행 | INSERT | UPDATE | 최종 행 |
|---|---|---|---|---|
| PARTY | 3 | 0 | 0 | 3 |
| PRODUCT | 1 | 0 | 0 | 1 |
| WAREHOUSE | 1 | 0 | 0 | 1 |
| LOCATION | 3 | 0 | 0 | 3 |
| LOT | 1 | 0 | 0 | 1 |
| INBOUND_ORDER | 0 | 1 | 0 | 1 |
| INBOUND_LINE | 0 | 1 | 0 | 1 |
| ARRIVAL | 0 | 1 | 0 | 1 |
| ARRIVAL_LINE | 0 | 1 | 0 | 1 |
| INSPECTION | 0 | 1 | 0 | 1 |
| RECEIPT | 0 | 1 | 0 | 1 |
| RECEIPT_LINE | 0 | 1 | 0 | 1 |
| CUSTODY_MOVEMENT | 0 | 3 | 0 | 3 |
| WAREHOUSE_TASK | 0 | 2 | 4 | 2 |
| WAREHOUSE_TASK_LINE | 0 | 2 | 4 | 2 |
| OUTBOUND_ORDER | 0 | 1 | 2 | 1 |
| OUTBOUND_LINE | 0 | 1 | 2 | 1 |
| OUTBOUND_CHECK | 0 | 2 | 0 | 2 |
| SHIPMENT | 0 | 2 | 0 | 2 |
| SHIPMENT_LINE | 0 | 2 | 0 | 2 |
| SHIP_CHECK_USE | 0 | 3 | 0 | 3 |
| COMMAND_RECEIPT | 0 | 11 | 11 | 11 |
| WORK_EVENT | 0 | 11 | 0 | 11 |
| STOCK_LEDGER | 0 | 14 | 0 | 14 |
| STOCK_SLICE | 3 | 0 | 12 | 3 |
| STOCK_COMMITMENT | 0 | 3 | 9 | 3 |
| STOCK_AVAIL_CTRL | 1 | 0 | 2 | 1 |
| STOCK_HOLD | 0 | 1 | 1 | 1 |
| COUNT_EVIDENCE | 0 | 0 | 0 | 0 |
| WMS_USER | 0 | 0 | 0 | 0 |
| SCOPE_GRANT | 0 | 0 | 0 | 0 |
| AUTH_AUDIT | 0 | 0 | 0 | 0 |
| SHORTAGE_ENTRY | 0 | 0 | 0 | 0 |
| CHECK_ACTION | 0 | 0 | 0 | 0 |
| BE_DOC_REQUEST | 0 | 9 | 9 | 9 |
| BE_PERIOD | 1 | 0 | 0 | 1 |
| LAB_SEQ | 1 | 0 | 0 | 1 |

### 기준정보

**PARTY**


| party_id | party_code | name |
|---|---|---|
| 1 | O1 | A사(화주) |
| 2 | B1 | 고객 B |
| 3 | V1 | 공급업체 |

**PRODUCT**


| product_id | product_code | base_uom | name |
|---|---|---|---|
| 1 | NB01 | EA | 노트북 |

**WAREHOUSE**


| warehouse_id | warehouse_code |
|---|---|
| 1 | W1 |

**LOCATION**


| location_id | warehouse_id | location_type | allocatable |
|---|---|---|---|
| 1 | 1 | RECEIVING | N |
| 2 | 1 | STORAGE | Y |
| 3 | 1 | STAGING | N |

**LOT**


| lot_id | product_id | lot_no |
|---|---|---|
| 1 | 1 | LOT001 |

### 반입

**INBOUND_ORDER**


| inbound_id | warehouse_id | owner_id | doc_no | source_party_id | inbound_type |
|---|---|---|---|---|---|
| 1001 | 1 | 1 | IB1 | 3 | PURCHASE |

**INBOUND_LINE**


| inbound_line_id | inbound_id | line_no | product_id | plan_base_qty | revision_no |
|---|---|---|---|---|---|
| 1002 | 1001 | 1 | 1 | 100 | 1 |

**ARRIVAL**


| arrival_id | warehouse_id | dock_location_id | arrived_at | doc_no |
|---|---|---|---|---|
| 1004 | 1 | 1 | 시각 기록 | AR1 |

**ARRIVAL_LINE**


| arrival_line_id | arrival_id | owner_id | actual_product_id | lot_id | inbound_line_id | line_no | arrived_base_qty |
|---|---|---|---|---|---|---|---|
| 1005 | 1004 | 1 | 1 | 1 | 1002 | 1 | 100 |

**INSPECTION**


| inspection_id | arrival_line_id | pass_qty | fail_qty | status | portion_no | revision_no |
|---|---|---|---|---|---|---|
| 1008 | 1005 | 90 | 10 | ACTIVE | 1 | 1 |

**RECEIPT**


| confirmed_at | receipt_id | owner_id | warehouse_id | status |
|---|---|---|---|---|
| 시각 기록 | 1011 | 1 | 1 | CONFIRMED |

**RECEIPT_LINE**


| receipt_line_id | receipt_id | line_no | arrival_line_id | inspection_id | slice_id | event_id | confirmed_qty |
|---|---|---|---|---|---|---|---|
| 1012 | 1011 | 1 | 1005 | 1008 | 1 | 1010 | 90 |

**CUSTODY_MOVEMENT**


| custody_move_id | arrival_line_id | from_location_id | to_location_id | move_type | qty | receipt_line_id |
|---|---|---|---|---|---|---|
| 1006 | 1005 | NULL | 1 | ARRIVAL | 100 | NULL |
| 1013 | 1005 | 1 | NULL | ACCEPT | 90 | 1012 |
| 1015 | 1005 | 1 | NULL | RETURN | 10 | NULL |

### 물류작업

**WAREHOUSE_TASK**


| task_id | task_type | status | warehouse_id | owner_id | task_no | assigned_user_id |
|---|---|---|---|---|---|---|
| 1017 | PUTAWAY | DONE | 1 | 1 | TP1 | 1 |
| 1033 | PICK | DONE | 1 | 1 | TK1 | 1 |

**WAREHOUSE_TASK_LINE**


| task_line_id | task_id | line_no | from_slice_id | to_location_id | receipt_line_id | commitment_id | request_qty | completed_qty | cancelled_qty | status |
|---|---|---|---|---|---|---|---|---|---|---|
| 1018 | 1017 | 1 | 1 | 2 | 1012 | NULL | 90 | 90 | 0 | DONE |
| 1034 | 1033 | 1 | 2 | 3 | NULL | 1031 | 80 | 80 | 0 | DONE |

### 반출

**OUTBOUND_ORDER**


| outbound_id | warehouse_id | owner_id | ship_to_party_id | ext_order_no | source_system | split_no | status |
|---|---|---|---|---|---|---|---|
| 1024 | 1 | 1 | 2 | SO1 | ERP | 1 | COMPLETED |

**OUTBOUND_LINE**


| outbound_id | line_no | outbound_line_id | warehouse_id | owner_id | product_id | request_qty | issued_qty | cancelled_qty |
|---|---|---|---|---|---|---|---|---|
| 1024 | 1 | 1025 | 1 | 1 | 1 | 80 | 80 | 0 |

**OUTBOUND_CHECK**


| check_id | commitment_id | pass_qty | fail_qty | status |
|---|---|---|---|---|
| 1039 | 1037 | 50 | 0 | ACTIVE |
| 1049 | 1037 | 30 | 0 | ACTIVE |

**SHIPMENT**


| confirmed_at | shipment_id | outbound_id | event_id | shipment_no | status |
|---|---|---|---|---|---|
| 시각 기록 | 1042 | 1024 | 1041 | SH-1042 | CONFIRMED |
| 시각 기록 | 1052 | 1024 | 1051 | SH-1052 | CONFIRMED |

**SHIPMENT_LINE**


| shipment_id | seq_no | outbound_id | outbound_line_id | commitment_id | slice_id | ship_qty |
|---|---|---|---|---|---|---|
| 1042 | 1 | 1024 | 1025 | 1037 | 3 | 30 |
| 1052 | 1 | 1024 | 1025 | 1037 | 3 | 50 |

**SHIP_CHECK_USE**


| shipment_id | seq_no | check_id | commitment_id | use_qty |
|---|---|---|---|---|
| 1042 | 1 | 1039 | 1037 | 30 |
| 1052 | 1 | 1039 | 1037 | 20 |
| 1052 | 1 | 1049 | 1037 | 30 |

### 재고 엔진 A7

**COMMAND_RECEIPT**


| command_id | source_system | request_key | payload_hash | result_data | created_at |
|---|---|---|---|---|---|
| 1009 | WMS | EX007-04 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1019 | WMS | EX007-07 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1021 | WMS | EX007-08 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1026 | WMS | EX007-10 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1029 | WMS | EX007-11 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1035 | WMS | EX007-13 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1040 | WMS | EX007-15 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1043 | WMS | EX007-16 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1046 | WMS | EX007-17 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1050 | WMS | EX007-19 | 해시 저장 | 응답 저장 | 시각 기록 |
| 1053 | WMS | EX007-20 | 해시 저장 | 응답 저장 | 시각 기록 |

**WORK_EVENT**


| event_id | command_id | source_key | payload_hash | event_type | effective_date | posted_at | original_event_id | hold_id | hold_qty_delta | task_line_id |
|---|---|---|---|---|---|---|---|---|---|---|
| 1010 | 1009 | WMS:E01 | 해시 저장 | RECEIPT | 2026-12-15 | 시각 기록 | NULL | NULL | NULL | NULL |
| 1020 | 1019 | WMS:E02 | 해시 저장 | PUTAWAY | 2026-12-15 | 시각 기록 | NULL | NULL | NULL | 1018 |
| 1022 | 1021 | WMS:E03 | 해시 저장 | PUTAWAY | 2026-12-15 | 시각 기록 | NULL | NULL | NULL | 1018 |
| 1027 | 1026 | WMS:E08 | 해시 저장 | RESERVE | 2026-12-15 | 시각 기록 | NULL | NULL | NULL | NULL |
| 1030 | 1029 | WMS:E09 | 해시 저장 | ALLOCATE | 2026-12-15 | 시각 기록 | NULL | NULL | NULL | NULL |
| 1036 | 1035 | WMS:E04 | 해시 저장 | PICK | 2026-12-15 | 시각 기록 | NULL | NULL | NULL | 1034 |
| 1041 | 1040 | WMS:E05 | 해시 저장 | SHIP | 2026-12-15 | 시각 기록 | NULL | NULL | NULL | NULL |
| 1045 | 1043 | WMS:E10 | 해시 저장 | HOLD | 2026-12-15 | 시각 기록 | NULL | 1044 | 5 | NULL |
| 1047 | 1046 | WMS:E06 | 해시 저장 | PICK | 2026-12-15 | 시각 기록 | NULL | NULL | NULL | 1034 |
| 1051 | 1050 | WMS:E07 | 해시 저장 | SHIP | 2026-12-15 | 시각 기록 | NULL | NULL | NULL | NULL |
| 1054 | 1053 | WMS:E11 | 해시 저장 | RELEASE_HOLD | 2026-12-15 | 시각 기록 | NULL | 1044 | -5 | NULL |

**STOCK_LEDGER**


| event_id | leg_no | slice_id | commitment_id | on_hand_delta | commitment_delta | reason_code | commitment_recorded_at |
|---|---|---|---|---|---|---|---|
| 1010 | 1 | 1 | NULL | 90 | 0 | NULL | NULL |
| 1020 | 1 | 1 | NULL | -60 | 0 | NULL | NULL |
| 1020 | 2 | 2 | NULL | 60 | 0 | NULL | NULL |
| 1022 | 1 | 1 | NULL | -30 | 0 | NULL | NULL |
| 1022 | 2 | 2 | NULL | 30 | 0 | NULL | NULL |
| 1027 | 1 | NULL | 1028 | 0 | 80 | NULL | 시각 기록 |
| 1030 | 1 | NULL | 1028 | 0 | -80 | NULL | 시각 기록 |
| 1030 | 2 | 2 | 1031 | 0 | 80 | NULL | 시각 기록 |
| 1036 | 1 | 2 | 1031 | -50 | -50 | NULL | 시각 기록 |
| 1036 | 2 | 3 | 1037 | 50 | 50 | NULL | 시각 기록 |
| 1041 | 1 | 3 | 1037 | -30 | -30 | NULL | 시각 기록 |
| 1047 | 1 | 2 | 1031 | -30 | -30 | NULL | 시각 기록 |
| 1047 | 2 | 3 | 1037 | 30 | 30 | NULL | 시각 기록 |
| 1051 | 1 | 3 | 1037 | -50 | -50 | NULL | 시각 기록 |

**STOCK_SLICE**


| slice_id | warehouse_id | owner_id | product_id | location_id | lot_id | stock_status | on_hand_qty | allocated_qty | created_at | updated_at |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 1 | 1 | 1 | 1 | 1 | AVAILABLE | 0 | 0 | 시각 기록 | 시각 기록 |
| 2 | 1 | 1 | 1 | 2 | 1 | AVAILABLE | 10 | 0 | 시각 기록 | 시각 기록 |
| 3 | 1 | 1 | 1 | 3 | 1 | AVAILABLE | 0 | 0 | 시각 기록 | 시각 기록 |

**STOCK_COMMITMENT**


| commitment_id | outbound_line_id | warehouse_id | owner_id | product_id | slice_id | commitment_stage | open_qty |
|---|---|---|---|---|---|---|---|
| 1028 | 1025 | 1 | 1 | 1 | NULL | UNALLOCATED | 0 |
| 1031 | 1025 | 1 | 1 | 1 | 2 | ALLOCATED | 0 |
| 1037 | 1025 | 1 | 1 | 1 | 3 | PICKED | 0 |

**STOCK_AVAIL_CTRL**


| warehouse_id | owner_id | product_id | unalloc_reserved_qty |
|---|---|---|---|
| 1 | 1 | 1 | 0 |

**STOCK_HOLD**


| hold_id | slice_id | hold_qty | hold_reason | released_at |
|---|---|---|---|---|
| 1044 | 2 | 5 | RECALL_REVIEW | 시각 기록 |

### 증빙·권한

**COUNT_EVIDENCE**

이 시나리오에서 생성된 행 없음.

**WMS_USER**

이 시나리오에서 생성된 행 없음.

**SCOPE_GRANT**

이 시나리오에서 생성된 행 없음.

**AUTH_AUDIT**

이 시나리오에서 생성된 행 없음.

### 예외·제어

**SHORTAGE_ENTRY**

이 시나리오에서 생성된 행 없음.

**CHECK_ACTION**

이 시나리오에서 생성된 행 없음.

**BE_DOC_REQUEST**


| request_id | source_system | request_key | payload_hash | result_data |
|---|---|---|---|---|
| 1000 | WMS | EX007-01 | 해시 저장 | 응답 저장 |
| 1003 | WMS | EX007-02 | 해시 저장 | 응답 저장 |
| 1007 | WMS | EX007-03 | 해시 저장 | 응답 저장 |
| 1014 | WMS | EX007-05 | 해시 저장 | 응답 저장 |
| 1016 | WMS | TP1 | 해시 저장 | 응답 저장 |
| 1023 | WMS | EX007-09 | 해시 저장 | 응답 저장 |
| 1032 | WMS | TK1 | 해시 저장 | 응답 저장 |
| 1038 | WMS | EX007-14 | 해시 저장 | 응답 저장 |
| 1048 | WMS | EX007-18 | 해시 저장 | 응답 저장 |

**BE_PERIOD**


| business_day | status |
|---|---|
| 2026-12-15 | OPEN |

**LAB_SEQ**


| id |
|---|
| 999 |

## 대조 결과

- STEP 00~20의 19개 수량 항목 399개가 V2.3 기준표와 일치했다. 매 단계 FK 위반 0건이며 구획별 보유량 및 확보별 잔량이 각각 통합원장 증감 합계와 일치했다.
- 초기 업무 13행 + 업무 INSERT 65행 = EX-007 기본 28표 78행이다. 문서 요청 9행을 더하면 전체 INSERT는 74회다. UPDATE는 56회다. SQLite 준비용 LAB_SEQ는 최초 상태만 표시했다.
- BE_DOC_REQUEST 9건과 COMMAND_RECEIPT 11건이 20단계를 처리했다. WORK_EVENT 11건, STOCK_LEDGER 14행이다. 권한·실사·예외는 이 시나리오에서 미사용이다.
- 100 도착 = 10 반송 + 80 출하 + 10 보유. 미인수·확보·활성 보류는 모두 0이며 남은 보관장 10개가 가용하다.
