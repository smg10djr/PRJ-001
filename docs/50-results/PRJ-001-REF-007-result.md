# REF-007 · 재고예약·할당·피킹

[요약](PRJ-001-REF-007-Summary.md) · [비교 위키](../wiki/아키텍처/ERPNext비교.md) · [종합 판단](PRJ-001-REF-016-result.md) · [재현 코드와 시험 범위](PRJ-001-REF-007-016-checks.md)

**예약을 할당으로 바꿀 때 가용량을 두 번 차감하지 않는다.**

90개 중 80개를 예약하면 새 주문에 줄 수 있는 재고는 10개다. 80개를 구획에 할당하고 50개를 출고장으로 옮겨도 이 값은 10개다. 첫 출하 전에는 전체 보유가 90개로 유지된다.

| 상태 | 미할당 | 보관장 보유 / 할당 | 출고장 보유 / 확보 | 가용 |
|---|---:|---:|---:|---:|
| 초기 | 0 | 90 / 0 | 0 / 0 | 90 |
| 예약 | 80 | 90 / 0 | 0 / 0 | 10 |
| 할당 | 0 | 90 / 80 | 0 / 0 | 10 |
| 피킹 | 0 | 40 / 30 | 50 / 50 | 10 |

## 단계별 책임

ERPNext의 Stock Reservation Entry는 수량 기준과 일련번호·배치 기준을 구분한다. 제출·취소 시 원문서와 Pick List, 상태, Bin의 reserved_stock을 갱신한다. 일반 예약 가능량 경로는 상품·창고 잔량에서 미출하 예약을 차감한다. 배치를 지정한 경로는 별도 함수로 분기한다. Pick List의 위치 선택과 실제 창고 간 이동 전표는 구분해야 한다.

PRJ-001은 출하지시 상세에 연결된 STOCK_COMMITMENT를 여러 행으로 관리한다. EX-007의 1028은 구획 없는 UNALLOCATED, 1031은 보관장 ALLOCATED, 1037은 출고장 PICKED다. 동일 행의 단계만 바꾸는 방식으로 해석하면 부분 피킹 후 남은 30개를 놓친다.

```mermaid
flowchart TD
 A["예약 1028 · 80"] -->|"할당 전환 80"| B["보관장 확보 1031 · 80"]
 B -->|"피킹 50"| C["출고장 확보 1037 · 50"]
 B --> D["보관장 미피킹 30"]
 C -->|"출하 30"| E["출고장 잔량 20"]
 D -->|"추가 피킹 30"| F["출고장 50"]
 E --> F
```

## 검산과 판정

- **07-A** · SQLite의 V_AVAILABILITY가 90 → 10 → 10 → 10을 반환했다. 마지막 보유 합 90, 열린 확보 합 80이다. 같은 지시상세에 미할당 행을 하나 더 만들면 유일성 위반으로 거절됐다.
- **07-B** · 소스의 check_reserve는 지시 상한과 가용을 확인한다. check_allocate는 미할당 잔량, 보관장·상태·구획 차단, 보유−할당−보류를 확인한다. 할당 전환의 원장 확보 증감은 −80, +80이고 실물 증감은 0이다.
- **권고** · 세 단계를 현행 한 테이블로 유지한다. 채팅이나 화면에서 ‘80개 확보’를 표시할 때 열린 세 단계 합과 이미 출하한 수량을 구분한다. 부분 피킹 50 이후 31개 추가 피킹과 동일 작업의 동시 재요청은 앱 회귀시험에 포함한다.

## 근거와 검증 범위

[예약 갱신](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reservation_entry/stock_reservation_entry.py#L70-L94) · [예약 가능량](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reservation_entry/stock_reservation_entry.py#L525-L557) · [위치 선택](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/pick_list/pick_list.py#L1311-L1360) · [할당과 검산](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/business_engine.rb#L476-L563) · [피킹](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/task_actions.rb#L54-L133) · [구획·확보 DDL](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/db/01_schema.sql) · [EX-007](PRJ-001-EX-007-Row-Trace.md)

기준은 PRJ-001 8bf8df6과 ERPNext v15 cd8b39d다. SQLite 시험과 앱 소스 검토를 구분했다. ERPNext·Rails 앱 및 PostgreSQL은 이번에 실행하지 않았다.
