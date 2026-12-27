---
id: SHORT-01-tests
project: PRJ-001
status: implemented
date: 2026-12-27
---
# SHORT-01 시험표

[작업서](PRJ-001-SHORT-01.md) · [설계](../20-spec/PRJ-001-Shortage-Reopen.md). 승인된 선택 기준이다. 실행 결과는 [구현 결과](../50-results/PRJ-001-SHORT-01-result.md)에 있다. R01~R15·R17은 `app/prj001/test/shortage_reopen_test.rb`, R16은 `app/wms/test/integration/ui/shortage_reopen_screen_test.rb`, PostgreSQL은 `app/prj001/test_pg/pg_shortage_reopen_test.rb`다. 모든 정상 시험 뒤에 오류 뷰 4개와 외래 키 검사가 비어 있고, 줄의 미해결 합계 ≤ 부족분임을 확인한다.

| ID | 준비와 동작 | 기대 |
|---|---|---|
| R01 | 예약 부족 10 → 10 예약 → 10 해제 | 같은 건 미해결 10, `REOPEN` 1행, 응답 `reopened_case_ids`, 목록에 다시 표시 |
| R02 | 같은 준비에서 4 해제, 다시 3 해제, 다시 5 해제 | 미해결 4 → 7 → 10(해소 수량까지만) |
| R03 | 일반 예약 70 + 해소 10, 5 해제 | 미해결 5 (Q2 가) |
| R04 | 파손 3(A) + 오피킹 2(B), 5 예약, 4 해제 | B 2, A 2 (Q3 가) |
| R05 | 대체 할당 성공 → 할당 해제 → 예약 해제 10 | `PICK_SHORTAGE` 건 미해결 10, `investigation_open` 유지 (Q4 가) |
| R06 | R01 뒤 다시 4 예약, 그 뒤 다시 4 해제 | 해소 → 재개방 반복이 같은 식으로 맞음 |
| R07 | 담당자 지정 → 해소 → 해제 | 담당자 유지, 다시 지정 가능(`CASE_CLOSED` 아님) |
| R08 | R01 뒤 주문 취소 4 | `REDUCE` 4, 미해결 6 |
| R09 | 해소 → 주문 취소(해소분이 풀림) → 1 해제 | 미해결 1, 부족분 1 |
| R10 | 부족이 없던 줄의 해제, 할당 해제만, 주문 취소만 | `REOPEN` 0행, 응답에 `reopened_case_ids` 없음 |
| R11 | R01의 같은 요청 키 재전송, 다른 내용 재전송 | 같은 결과, 이력 1행 / `REQUEST_CONFLICT` |
| R12 | `REOPEN` 삽입에서 강제 실패 | 예약·원장·이력 모두 롤백, 재시도 성공 |
| R13 | `POOL` 초과 해제 | 거절, 이력 변화 없음 |
| R14 | 소수 0.3 부족·0.1 해제 | `ROUND` 3자리로 정확 |
| R15 | 미해결이 부족분을 넘게 만든 이력에서 해제 | `CASE_DRIFT`, 롤백 |
| R16 | 화면에서 해제 | 다시 연 건 번호 안내, 부족 목록·첫 화면 현황에 표시 |
| R17 | 새 DDL에서 `REOPEN`에 `case_id=event_id`, 수량 0 | CHECK 거절 (SQLite, PostgreSQL) |
| R18 | 전체 `check.rb`, CI PostgreSQL 16 | 통과, EX-007 28표 78행 일치 |

다중 세션 경합(해제와 예약이 동시에) R19는 추가하지 않았고 미검증이다. SQLite 결과로 판정하지 않는다.
