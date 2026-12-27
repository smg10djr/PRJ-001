---
id: SHORT-01-result
project: PRJ-001
status: implemented
date: 2026-12-27
---
# SHORT-01 구현 결과 · 해제한 예약의 부족 건 다시 열기

근거: [ADR-DEV-032](../30-decisions/ADR-DEV-032-Shortage-Reopen.md)(Q1~Q5 추천안과 DDL 승인) · [설계](../20-spec/PRJ-001-Shortage-Reopen.md) · [작업서](../40-tasks/PRJ-001-SHORT-01.md) · [시험표](../40-tasks/PRJ-001-SHORT-01-tests.md). 브랜치 `shortage-reopen-impl`(설계 PR #127의 머리 `f2030ac`에서 분기). 작업 중 main에 들어온 UI-DESIGN-08(PR #128, 예외 처리 화면 개편)을 합치고 다시 검증했다.

## 바꾼 것

| 대상 | 내용 |
|---|---|
| `db/01_schema.sql`, `db_pg/01_schema.sql` | `shortage_entry` CHECK 두 곳에 `REOPEN` 추가. `v_shortage_status`의 `unresolved_qty`에 `REOPEN` 합계를 더하고 `reopened_qty` 열을 끝에 추가. 새 표·표의 열·색인·트리거 없음 |
| `lib/shortage_history.rb` | `reopen_cases`(해소 수량 = 대체 할당 + `SECURE` - `REOPEN`, 나중 건부터), `check_case_gap`(미해결 합계 > 부족분이면 `CASE_DRIFT`) |
| `lib/outbound_changes.rb` `unreserve` | 해제 뒤 두 메서드 호출, 다시 연 건이 있으면 응답에 `reopened_case_ids` |
| `exceptions_controller.rb` | "부족 건 N번을 다시 열었습니다" 안내 |
| 시험 | 새 파일 3개, `a7_test.rb`에 `require_relative` 한 줄. 기존 기대값 변경·삭제 없음 |

시나리오 YAML, `approved.json`, 역할 표, `.lock` 호출 수는 바꾸지 않았다.

## 기존 DB

변환 스크립트는 없다. **이 변경 전에 만든 시연·개발 DB는 다시 만들어야 한다.** 옛 뷰에는 `reopened_qty`가 없고 옛 CHECK는 `REOPEN`을 거절한다. [시연 안내](../40-tasks/PRJ-001-MVP-Demo-Guide.md)에 적었다. 이 작업에서 로컬 DB 파일은 지우지 않았다.

## 시험 결과

환경: Windows, Ruby 3.4.8, SQLite.

| 실행 | 결과 |
|---|---|
| 구현 전 `shortage_reopen_test.rb` | R01~R09, R11, R12, R14, R15 실패 또는 오류(예: R01 기대 `[건]`, 실제 없음). R17은 `REOPEN`이 CHECK에 없어 오류. R10, R10b, R13은 바뀌면 안 되는 동작이라 통과 |
| `ruby bin/check.rb` (환경 지정 없음) | **FAIL: `a7` 오류 1건뿐** (213건, 실패 0). `BusinessDaysTest`의 `TZInfo::DataSourceNotFound`로 기존 문제다. `ex007`(28표 78행 일치), `invariants`, `rails` 692건, `mvp_system` 5건, `auth` 13건과 나머지 SQLite 단계 PASS |
| `RUBYLIB`에 tzinfo-data 지정, `--only a7` | PASS. 213건 2740단언 |
| PostgreSQL 16 | 로컬 **미실행**(`pg_engine`, `pg_rails`, `sv03_pg`, `sv05_pg`, `sv06_pg` SKIP). PR CI 결과로 확인 |

R16은 구현 뒤 시나리오를 한 번 고쳤다. 부족 신고 직후 구획은 실사 대기라 다시 예약할 수 없어, 실사를 확정한 뒤 예약한다. 첫 화면 주소도 `/ui`로 고쳤다. R17은 기본 키가 겹치지 않는 사건을 쓰도록 고쳤다. main을 합친 뒤에는 새 화면 구조(목록·상세 패널)에 맞춰 R16을 다시 썼다. 목록의 "부족·불합격" 열은 처음 부족 수량(10)을 보여 주고 남은 미해결 수량(4)은 상세 패널에 나온다(UI-DESIGN-08의 기존 동작, 이번에 바꾸지 않음). 모두 이번에 쓴 새 시험이다.

## 업무 호출당 조회(SQL-01~12)

`STOCK_UNRESERVE` 한 번에 주문 줄 하나의 부족 건 조회 2회, 할당 잔량 합계 1회가 늘고, 다시 연 건마다 삽입 1회가 있다. `shortage_entry.outbound_line_id`에 색인이 없어 SQLite는 전체를 읽는다(기존 `cover_cases`와 같다). 색인은 승인 범위가 아니다. SQL 수와 읽기량은 측정하지 않았다. 다른 명령의 조회는 바뀌지 않았고 기존 검산은 줄이지 않았다.

## 미실행과 한계

- 로컬 PostgreSQL, 해제와 예약의 다중 세션 경합(R19), 대량 데이터.
- 실제 시연 DB를 다시 만들어 브라우저에서 손으로 확인하는 것.
- 소급 적용 없음: 변경 전에 이미 해제한 줄의 닫힌 건은 그대로다(새 DB에는 해당 없음).
- 독립 검토(별도 세션): **조건부 병합 가능**. 지적과 조치는 아래 「독립 검토 후속」. 조치분의 재검토는 미실시.

참조: [운영지침](../wiki/운영지침.md)·[지식 지도](../wiki/index.md). [반출](../wiki/업무/반출.md), [미결사항](../wiki/프로젝트관리/미결사항.md), [개발현황](../wiki/프로젝트관리/개발현황.md), [변경 기록](../wiki/log.md)에 반영했다. PM-02 자동 구간은 바꾸지 않았다.

## 독립 검토 후속 (2026-12-27)

지적(중간, 재현됨): 예외 화면 이력 탭의 action 이름 목록 `CASE_ACTIONS`(`app/wms/lib/wms/exception_board_query.rb`)에 `REOPEN`이 없어 영문 그대로 표시됐다. 재현: 피킹 부족 10 → 실사 확정 → 10 예약 → 4 예약 해제 → 해당 건의 이력 탭.

조치: `"REOPEN" => "부족 다시 열림"`을 추가하고, R16에 이력 탭의 항목 이름 전체를 비교하는 단언을 넣었다. DDL과 엔진은 바꾸지 않았다.

| 확인 | 결과 |
|---|---|
| R16, 이름 추가 전 | FAIL. 이력 탭에 `REOPEN`이 나왔다 |
| R16, 이름 추가 후 | PASS (1건, 단언 46개) |
| `ruby bin/check.rb` (환경 지정 없음) | FAIL: `a7`의 기존 `TZInfo::DataSourceNotFound` 1건뿐 (213건, 실패 0). `rails` 692건을 포함한 나머지 SQLite 단계 PASS, PostgreSQL 단계 SKIP |

같은 종류의 누락: `app/wms`의 app·lib·config와 `app/prj001/lib`에서 `shortage_entry`의 action을 이름으로 바꾸는 목록을 검색했고, `CASE_ACTIONS` 외에는 없었다.

main(PR #130, SYS-01·SYS-02) 병합 뒤: 충돌은 작업 일지·wiki log·개발현황 3개 문서였고 양쪽 항목을 모두 남겼다. 병합 커밋 `158d6c9`에서 로컬 `check.rb`는 `rails` 703건 PASS, FAIL은 `a7`의 같은 기존 오류 1건이다. [CI 52087487012](https://github.com/smg10djr/PRJ-001/actions/runs/52087487012)는 SQLite CHECK PASS(23단계, `a7` 213건·`rails` 703건), PostgreSQL 16 PASS(`pg_engine` 51건, `pg_rails` 31건)다.
