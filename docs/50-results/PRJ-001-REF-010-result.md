# REF-010 · 취소·역분개·소급처리

[요약](PRJ-001-REF-010-Summary.md) · [비교 위키](../wiki/아키텍처/ERPNext비교.md) · [종합 판단](PRJ-001-REF-016-result.md) · [재현 코드와 시험 범위](PRJ-001-REF-007-016-checks.md)

**이미 확정된 출하를 되돌릴 때는 원전표 오류와 실제 반품을 구분한다.**

80개 지시 중 30개 출하 후 10개를 취소하려면 미출하 50개 중 어디에 있는지 먼저 찾는다. 미피킹·피킹·검수완료·출하확정에 따라 취소할 대상이 다르다. 원사건 참조만으로 중복 정정과 초과 역수불까지 막을 수는 없다.

## 업무별 복구 기준

| 위치와 상태 | 선행 조건 | 처리 후 검산 |
|---|---|---|
| 미할당 예약 | 원 지시의 열린 예약 확인 | 예약 취소분만큼 가용 증가 |
| 할당·미피킹 | 작업 취소와 주문 감량 분리 | 할당 해제만 하면 미할당으로 복귀하고 예약 총량 유지 |
| 피킹·검수완료 | 미사용 합격분 한도, 불합격 격리 | VOID_PASS와 출고장→보관장 이동, 확보 단계 복귀 |
| 출하확정 | 일반 취소 제외 | 전표 오류는 원사건 정정, 고객 반품은 신규 실물 도착과 검수 |

ERPNext의 make_sl_entries는 취소 대상의 활성 수불을 표시하고 수량 부호를 반전하는 경로가 있다. Repost Item Valuation은 후속 수불과 회계 재처리를 호출한다. PRJ-001은 개방된 업무일을 검사하고 사건의 effective_date와 posted_at을 나눈다. 날짜 두 개만 있어도 후속 원가가 자동으로 재산정되는 것은 아니다.

## 독립 시험과 한계

**10-A** · 원사건 없는 REVERSE는 SQLite CHECK가 거절했다. 같은 원사건을 서로 다른 키로 참조한 REVERSE 헤더 두 건은 저장됐다. 원장 행을 쓰지 않고 롤백했다. 두 DB의 ix_event_orig는 일반 인덱스다. 정상 앱에서 이중 역수불이 실행됐다는 증거는 없다.

**선결 결정** · 전량 1회 정정만 허용한다면 유효 원사건당 1회 제약을 검토한다. 부분 정정이 필요하면 원장 행별 수량 상한이 핵심이다. 원출하 30에 20과 15를 동시에 정정하려 할 때 원행을 잠그고 기존 승인량과 합산하여 35가 확정되지 않게 한다. 최초 요청 재전송은 기존 결과를 재현한다.

**소급 예시** · 12월 15일 거래를 18일에 발견했을 때 마감 상태와 영향 전표를 먼저 확인한다. 마감 후 당기 보정과 승인 재개방 중 하나를 결정하고, 원일자·발견시점·정정 근거·재평가 완료 범위를 보존한다. 당시 보고값과 정정 후 재산정값을 구분한다. 이 절차는 제안이다.

## 근거와 검증 범위

[취소 수불](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/stock_ledger.py#L140-L171) · [재평가](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/repost_item_valuation/repost_item_valuation.py#L563-L594) · [반품 한도](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/sales_and_purchase_return.py#L395-L449) · [피킹 복귀](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/outbound_changes.rb#L173-L250) · [원사건](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/db/01_schema.sql#L67-L107) · [기간 검사](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/business_engine.rb#L174-L198) · [승인 정책](../30-decisions/ADR-DEV-003-WMS-Policies.md)

기준은 PRJ-001 8bf8df6과 ERPNext v15 cd8b39d다. SQLite 시험과 앱 소스 검토를 구분했다. ERPNext·Rails 앱 및 PostgreSQL은 이번에 실행하지 않았다.
