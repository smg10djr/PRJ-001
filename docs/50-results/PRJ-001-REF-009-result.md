# REF-009 · 재고실사·감모 조정

[요약](PRJ-001-REF-009-Summary.md) · [비교 위키](../wiki/아키텍처/ERPNext비교.md) · [종합 판단](PRJ-001-REF-016-result.md) · [재현 코드와 시험 범위](PRJ-001-REF-007-016-checks.md)

**실사 결과가 승인됐더라도 그 뒤에 해당 구획의 원장이 바뀌면 같은 증빙을 그대로 소비하지 않는다.**

장부 40개와 실사 37개의 차이는 3개다. 피킹 부족 보류가 5개였어도 감모는 3개만 기록한다. 현재 COUNT_EVIDENCE는 부족 실사와 반출검수 분실을 대상으로 하며 실사 수량이 장부보다 큰 경우는 별도 정책이 필요하다.

## 두 시스템의 기준 수량

ERPNext Stock Reconciliation은 상품·창고와 전기 시점을 기준으로 이전 수불을 조회하고 일련번호·배치 대상은 별도 처리한다. 예약 재고를 검사하는 경로가 있다. PRJ-001의 SHORTAGE_COUNT는 부족 보류를, MISSING은 출고장 피킹 확보와 검수를 근거로 사용한다. 정기 전수실사와 증감 양방향 재고조정 전체를 구현했다고 볼 수 없다.

| 구분 | SHORTAGE_COUNT | MISSING |
|---|---|---|
| 출처 | hold_id | 지시상세·확보·check_id |
| 수량 | 감모 0 허용 | 실사량이 장부보다 작아야 함 |
| 처리 | 보류 해제, 손실 있으면 감소 사건 | 불합격 잔량과 증빙을 대조해 처분 |

## 상태와 증빙 무결성

```mermaid
flowchart TD
 A["등록 PENDING"] --> B["승인 APPROVED"]
 A --> C["취소 CANCELLED"]
 B --> C
 B --> D{"기준 원장·권한·대상 일치?"}
 D -->|"예"| E["소비 CONSUMED"]
 D -->|"아니요"| F["거절 후 원인 확인"]
```

**09-A** · 실제 SQLite 제약에서 40,000·37,000은 0.001 단위 정수다. 실사 41,000과 승인 감모 4,000은 각각 CHECK 위반이고 3,000은 승인 상태로 저장됐다.

**09-B** · 소비 SQL의 핵심 조건만 분리했다. 같은 구획에 후속 원장을 넣었을 때 변경 0행, 그 시험 행을 롤백한 뒤 최초 소비 1행·재소비 0행이었다. 서비스는 승인자·승인 권한·구획·수량·사건·명령·근거까지 추가 확인한다. 이번 시험은 권한 검증과 실제 손실 전기까지 수행하지 않았다.

**권고** · 초과 발견을 음수 감모로 저장하지 않는다. 재실사, 잘못된 위치·LOT 확인, 미전기 입고 확인을 거친 뒤 증가조정이 필요한 경우 별도 승인 대상으로 둔다. ledger_mark가 MAX(event_id)이므로 다중 연결에서 같은 구획의 순서가 잠금과 일치하는지도 검증한다.

## 근거와 검증 범위

[예약 검사](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reconciliation/stock_reconciliation.py#L762-L802) · [실사 전기](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reconciliation/stock_reconciliation.py#L802-L876) · [증빙 제약](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/db/15_count_evidence.sql) · [조건부 소비](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/count_evidence.rb#L125-L140) · [해제와 감모](https://github.com/smg10djr/PRJ-001/blob/8bf8df66bebe07f21c9368e1f8bd624fbd555104/app/prj001/lib/restrictions.rb#L160-L201) · [증빙 정책](../30-decisions/ADR-DEV-011-Count-Required.md)

기준은 PRJ-001 8bf8df6과 ERPNext v15 cd8b39d다. SQLite 시험과 앱 소스 검토를 구분했다. ERPNext·Rails 앱 및 PostgreSQL은 이번에 실행하지 않았다.
