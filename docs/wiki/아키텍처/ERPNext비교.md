---
status: study
updated: 2026-12-18
---
# ERPNext와 PRJ-001의 재고 모델 비교

[지식 지도](../index.md) · [물리 ERD](../../25-model/PRJ-001-Physical-ERD-21021bd.md) · [EX-007 행 추적](../../50-results/PRJ-001-EX-007-Row-Trace.md) · [REF-001 검토 기록](../../50-results/PRJ-001-REF-001-result.md)

**현재고 한 행으로 어떤 질문에 답할 수 있는가?** ERPNext v15의 Bin은 한 창고에 특정 상품이 몇 개 있는지 집계한다. PRJ-001 A7 V2.6의 STOCK_SLICE는 그중 어느 화주의 어떤 로트를 어느 위치에서 출고할 수 있는지 판단하는 기초가 된다. 두 모델을 비교할 때는 먼저 같은 범위의 수량을 맞춘다.

## REF-007~016 분석 결과

[종합 판단과 개선 순서](../../50-results/PRJ-001-REF-016-result.md) · [독립 시험 코드](../../50-results/PRJ-001-REF-007-016-checks.md)

| 번호 | 상세 보고서 | 요약 | 판단 |
|---|---|---|---|
| 007 | [재고예약·할당·피킹](../../50-results/PRJ-001-REF-007-result.md) | [요약](../../50-results/PRJ-001-REF-007-Summary.md) | 예약을 할당으로 바꿀 때 가용량을 두 번 차감하지 않는다. |
| 008 | [재고이동·보류·해제](../../50-results/PRJ-001-REF-008-result.md) | [요약](../../50-results/PRJ-001-REF-008-Summary.md) | 일반 보류는 수량을 제한하고 피킹 부족은 해당 구획을 차단한다. |
| 009 | [재고실사·감모 조정](../../50-results/PRJ-001-REF-009-result.md) | [요약](../../50-results/PRJ-001-REF-009-Summary.md) | 실사 결과가 승인됐더라도 그 뒤에 해당 구획의 원장이 바뀌면 같은 증빙을 그대로 소비하지 않는다. |
| 010 | [취소·역분개·소급처리](../../50-results/PRJ-001-REF-010-result.md) | [요약](../../50-results/PRJ-001-REF-010-Summary.md) | 이미 확정된 출하를 되돌릴 때는 원전표 오류와 실제 반품을 구분한다. |
| 011 | [동시성·잠금·멱등성](../../50-results/PRJ-001-REF-011-result.md) | [요약](../../50-results/PRJ-001-REF-011-Summary.md) | 동일 요청의 재전송과 서로 다른 주문의 재고 경합은 별개로 검증한다. |
| 012 | [인증·권한·감사](../../50-results/PRJ-001-REF-012-result.md) | [요약](../../50-results/PRJ-001-REF-012-Summary.md) | 권한은 창고와 화주의 조합으로 판단하고, 재전송 때도 현재 권한과 최초 실행자를 확인한다. |
| 013 | [재고평가·원가·회계 연계](../../50-results/PRJ-001-REF-013-result.md) | [요약](../../50-results/PRJ-001-REF-013-Summary.md) | 물류 수량은 A7에 두고 평가 금액은 원장 행과 평가 버전으로 추적하는 방안을 권고한다. |
| 014 | [구매·판매·생산과 WMS 연계](../../50-results/PRJ-001-REF-014-result.md) | [요약](../../50-results/PRJ-001-REF-014-Summary.md) | 외부 주문 한 줄과 실제 수불 한 줄의 관계를 일대일로 고정하지 않는다. |
| 015 | [대용량 성능과 확장성](../../50-results/PRJ-001-REF-015-result.md) | [요약](../../50-results/PRJ-001-REF-015-Summary.md) | 실시간 수량 검사와 변경분 대사, 독립 전수 대사를 함께 유지한다. |
| 016 | [PRJ-001 개선안 종합](../../50-results/PRJ-001-REF-016-result.md) | [요약](../../50-results/PRJ-001-REF-016-Summary.md) | A7 V2.6의 수량 엔진은 유지하고, 정정 한도와 검수 사용 순서를 먼저 검증한다. |

SQLite에서 수량과 제약을 시험했고, ERPNext FIFO 클래스는 정수 전용 대역으로 분리 실행했다. 실서비스 마이그레이션, ERP 연계, PostgreSQL 운영 부하 검증은 별도 과제다.

## REF-006 · 분할 출하와 검수 잔량

[화면 답변](../../50-results/PRJ-001-REF-006-Summary.md) · [상세 보고서와 재현 코드](../../50-results/PRJ-001-REF-006-result.md) · [반출](../업무/반출.md)

ERPNext의 Delivery Note 상세는 품질검사를 단일 Link로 참조한다. PRJ-001은 검수 1039의 잔량 20과 검수 1049의 합격 30을 출하 1052에 각각 연결한다. 수량 합계 외에 출하 당시 해당 검수가 존재했는지도 감사 대상이다.

## REF-005 · 반입과 미인수 반송

[화면 답변](../../50-results/PRJ-001-REF-005-Summary.md) · [상세 보고서와 재현 코드](../../50-results/PRJ-001-REF-005-result.md) · [반입](../업무/반입.md)

일반 구매입고에서 ERPNext는 정상·불량 창고에 각각 90과 10을 기록할 수 있다. EX-007의 PRJ-001은 인수 90과 미인수 10을 분리한다. 반송 후 남은 90만 대조하면 인수 전 실물 이력이 누락돼도 발견하기 어렵다.

## REF-004 · 현재고와 재고수불원장

[화면 답변 원문](../../50-results/PRJ-001-REF-004-Summary.md) · [결과 보고서와 검산 SQL](../../50-results/PRJ-001-REF-004-result.md) · [재고수불원장](../데이터모델/재고수불원장.md)

ERPNext의 Bin은 상품·창고 잔량을 관리하고 SLE에는 처리 후 잔량과 평가 결과가 있다. A7은 구획 보유와 주문 확보 증감을 통합한다. EX-007에서 보류 사건을 함께 읽어야 STEP 16~19의 가용 5개를 복원할 수 있었다. 원가 평가는 별도 근거가 필요하다.

## REF-003 · 상품·창고·화주·위치·LOT

[심층 비교 보고서와 재현 코드](../../50-results/PRJ-001-REF-003-result.md) · [구획 식별 기준](../데이터모델/재고구획.md)

같은 창고의 100개 중 A 소유 60개, B 소유 40개라면 A의 L01 지정 주문에 쓸 수 있는 수량은 사례에서 50개다. PRJ-001 SQLite는 A의 주문에 B의 구획을 할당하는 연결을 차단했다. ERPNext의 원장 차원과 표준 예약 함수는 적용 범위가 다르다. 화주 차원만 추가한 환경에서 초과 예약이 차단되는지는 실행 검증이 필요하다.

## REF-002 역설계 결과

[완료 보고서](../../50-results/PRJ-001-REF-002-Summary.md) · [논리 ERD 4개](../../25-model/REF-002/PRJ-001-REF-002-ERD.md) · [DocType 72개](../../25-model/REF-002/catalog.md) · [필드 목록](../../25-model/REF-002/fields.csv) · [관계 목록](../../25-model/REF-002/relations.csv) · [재현 방법](../../50-results/PRJ-001-REF-002-result.md)

Stock 모듈은 일반 문서 37개, 자식 30개, Single 5개로 구성된다. Bin과 Stock Ledger Entry는 상품과 창고를 각각 참조한다. 원장에 Bin ID가 없으므로 상품·창고별 집계와 개별 로트 추적 경로를 구분한다. 예약과 일련번호·로트 묶음은 같은 자식 정의를 사용하므로 상세 조회 시 부모 종류와 필드도 확인한다.

## 현재고 한 행의 의미

| 관점 | ERPNext | PRJ-001 |
|---|---|---|
| 업무상 유일한 조합 | Bin의 item_code + warehouse | 창고·화주·상품·위치·LOT·재고상태. 구획은 slice_id로 참조 |
| 실물 | actual_qty | on_hand_qty |
| 예약과 할당 | Bin의 reserved_qty와 reserved_stock은 별도 필드. Stock Reservation Entry에 원문서와 예약·출하량 기록 | STOCK_COMMITMENT의 미할당 예약과 구획별 allocated_qty를 구별 |
| 계획과 평가 | ordered_qty, planned_qty, projected_qty, valuation_rate, stock_value | STOCK_SLICE에는 이 필드가 없다. ERP 확장 검토 대상으로 둔다 |

[Bin 필드](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/bin/bin.json) · [상품·창고 유일성 제약](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/bin/bin.py) · [예약 필드](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reservation_entry/stock_reservation_entry.json) · [재고구획](../데이터모델/재고구획.md) · [재고예약](../데이터모델/재고예약.md)

예를 들어 W01의 P001이 모두 정상 상태이고 ERPNext에서 W01을 하나의 Warehouse로 매핑한다고 가정한다.

| 화주 | 위치 | LOT | 보유량 |
|---|---|---|---:|
| A | A-01 | L01 | 30 |
| A | A-02 | L01 | 20 |
| A | A-02 | L02 | 10 |
| B | A-03 | L03 | 40 |

네 구획의 합계 100개를 Bin 한 행과 비교할 수 있다. 그러나 화주 A의 L01 출고 요청에는 최대 50개만 후보가 된다. 실제 가용량을 구하려면 예약·할당·보류도 확인해야 한다. ERPNext에서 위치를 하위 창고로 분리하면 비교할 Bin의 범위도 달라진다. Bin에 없는 속성만으로 ERPNext 전체의 지원 여부를 판단할 수 없다.

## 업무 문서에서 원장까지

ERPNext의 [StockController](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/stock_controller.py)는 make_sl_entries를 통해 [공통 수불 처리](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/stock_ledger.py)를 호출한다. [Stock Ledger Entry](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_ledger_entry/stock_ledger_entry.json)의 voucher_type, voucher_no, voucher_detail_no로 원문서를 추적한다. actual_qty는 해당 수불의 증감량이고 qty_after_transaction은 처리 후 잔량이다. Bin의 actual_qty와 의미가 다르다.

PRJ-001의 반입확정 사례는 명령 1009 → 업무사건 1010 → 원장 (1010, 1) → 재고구획 1로 추적한다. 아래는 **조사할 업무 대응 관계**다. 문서와 사건은 일대일 관계로 가정하지 않는다.

| 업무 | ERPNext 조사 대상 | PRJ-001 추적 대상 |
|---|---|---|
| 입고와 출하 | Purchase Receipt, Delivery Note | 반입확정상세, 반출확정 및 검수 사용 내역 |
| 이동·피킹 | Stock Entry, Pick List | 물류작업상세, WORK_EVENT, STOCK_LEDGER |
| 예약 | Stock Reservation Entry | STOCK_COMMITMENT, STOCK_LEDGER |
| 실사·조정 | Stock Reconciliation | 실사 증빙, 조정 사건과 원장 |
| 중복·보류·가용 통제 | 각 문서 처리 경로에서 별도 확인 | COMMAND_RECEIPT, STOCK_HOLD, STOCK_AVAIL_CTRL |

## EX-007에서 비교할 수량

[원본 21개 시점](../../50-results/PRJ-001-EX-007-Row-Trace.md)을 유지한다. 아래 값은 PRJ-001을 기준으로 세운 기대값이며 ERPNext 실측은 남아 있다.

| STEP | 업무 | 대조할 결과 |
|---|---|---|
| 00–05 | 예정·도착 100, 합격 90, 불량 10 반송 | 인수 후 보유 90. 미인수 반송으로 재차 차감하지 않는다. |
| 06–08 | 적치 60 + 30 | 위치가 바뀌어도 총보유 90 |
| 09–11 | 지시·예약·할당 80 | 예약 후 가용 10. 할당 전환 후에도 10 |
| 12–15 | 피킹 50, 검수 50, 출하 30 | 출하 후 총보유 60, 검수 잔량 20 |
| 16–19 | 보류 5, 피킹·검수 30, 출하 50 | 검수 잔량 20과 신규 30 사용. 총보유 10 |
| 20 | 보류 5 해제 | 총보유 10, 가용 10 |

각 시점의 원문서 상세 키, INSERT·UPDATE 행, 수불 증감, 보유·가용량과 커밋 경계를 기록한다. 대응 단계가 없으면 대체 처리와 차이를 적는다. 최종 수량이 같아도 중간에 예약이 이중 차감되거나 검수 잔량이 재사용되면 실패다.

## 조사 범위

| REF | 조사 범위 | 산출물 |
|---|---|---|
| 001–004 | 001 아키텍처, 002 ERD 역설계, 003 상품·창고·화주·위치·LOT, 004 현재고·원장 | DocType 관계, PK·UK·FK와 논리 참조 구분, 수량 대응표 |
| 005–009 | 005 반입, 006 반출, 007 예약·할당·피킹, 008 이동·보류·해제, 009 실사·조정 | EX-007 행 추적과 별도 예외 사례 |
| 010–012 | 010 취소·소급, 011 잠금·멱등성, 012 인증·권한 | 역처리, 중복 요청, 롤백, 경합 및 권한 시험 |
| 013–016 | 013 평가·회계, 014 구매·판매·생산, 015 성능, 016 개선안 | ERP 확장 경계, 현재고 500만·일수불 100만 목표 시험, 설계 유지·변경 근거 |

REF-002에서 ERPNext 소스를 별도 체크아웃하고 Frappe 참조 커밋을 기록했다. REF-003에서는 SQLite 제약과 가용량 뷰를 시험했다. REF-004는 EX-007 수량을 재구성했다. REF-005에서는 미인수 반송과 확정재고를 비교했다. 물리 제약, 트랜잭션과 성능은 설치된 DB에서 검증한다. SQLite 결과로 PostgreSQL 행 잠금 성능을 추정하지 않는다.

분담 제안은 Claude Code가 추출·실행과 증적 수집을 맡고 ChatGPT가 모델과 기대값을 독립 검토하는 방식이다. 설계 변경은 사용자 승인 후 별도 과제로 다룬다. 기본 WMS 개발 순서는 유지한다.

[시나리오엔진](시나리오엔진.md) · [동시성제어](동시성제어.md) · [재고수불원장](../데이터모델/재고수불원장.md)
