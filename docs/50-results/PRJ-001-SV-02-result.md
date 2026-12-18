# SV-02 · 검산 중복 제거와 실제 조회량 개선

[SV 작업서](../40-tasks/PRJ-001-SQL-Verification-Plan.md) · [ADR-DEV-019](../30-decisions/ADR-DEV-019-SQL-Verification.md) · [SV-01 결과](PRJ-001-SV-01-result.md) · [SQL 원칙](../20-spec/PRJ-001-SQL-Principles.md)

기준은 SV-01 병합본 main 37beb17이다. 대상은 시험 검산 호출부(`app/prj001/test/reconcile.rb`)이며 엔진(`lib/`)·DDL·`db/14_event_checks.sql`·기존 시험 기대값은 바꾸지 않았다. 기존 실시간 검산(엔진 verify, 오류 뷰)은 줄이지 않았다.

## 변경

`Reconcile#compare_step`은 STEP마다 `SELECT COUNT(*) FROM v_invariant_errors`를 실행한 뒤, 이어서 `14_event_checks.sql`의 진단 SQL 3번(`select * from v_invariant_errors`)을 다시 실행했다. 두 조회는 같은 뷰를 같은 시점에, 사이에 쓰기 없이 읽는다. 진단 SQL이 파일에 있으면 그 결과 한 번으로 판정하고 오류 행을 메시지에 싣는다. 파일에 없으면 COUNT로 폴백한다.

| 보존 항목 | 결과 |
|---|---|
| 오류 원인 | 위반 시 `STEP n v_invariant_errors`로 시작(뒤에 진단 행을 덧붙임). 다른 뷰 세 개는 COUNT 그대로 |
| 검사 번호 | 진단 SQL 오류는 파일 순서 번호 `A7 check N`을 유지(기존 `A7 check 4` 시험 통과) |
| 평가 순서 | 첫 값 대조 → v_invariant_errors → v_ship / v_restriction / v_inbound → 진단 SQL, 이전과 동일 |
| 독립 진단 | `14_event_checks.sql`은 그대로이며 `sqlite_check`·PG 시험이 계속 단독 실행한다 |
| 폴백 | 파일에 `select * from v_invariant_errors`가 없으면 COUNT로 읽어 보호가 줄지 않는다(SV-T02-06) |

## 전후 비교 (EX-007 20단계 + STEP 0)

| 항목 | 변경 전 | 변경 후 |
|---|---:|---:|
| CHECK SQL (SQLite) | 462 | 441 |
| CHECK SQL (PostgreSQL 16, 로컬 5433) | 462 | 441 |
| PRE / TX / FINAL (PostgreSQL) | 17 / 705 / 30 | 17 / 705 / 30 |
| 전체 (PostgreSQL) | 1,214 | 1,193 |
| UNCLASSIFIED | 0 | 0 |
| 28표 · 행 | 28 · 78 | 28 · 78 |

STEP별 CHECK는 22건에서 21건이 됐다(21회 x 1건 = 21건 감소). 업무 SQL(PRE, TX)은 바뀌지 않았다. 신규 실행 시간은 CHECK 508ms, 합계 682ms이다. 같은 PG에서도 측정마다 565, 614, 508ms로 흔들려 시간 절감을 주장하지 않는다. 효과 판정은 건수로 한다(작업서 규칙).

## 엔진 재조회 조사 (SQL-03)

`app/labs/sv02/dup_scan.rb`가 EX-007 STEP 1~20의 업무 트랜잭션에서 같은 SQL과 같은 바인드(값은 해시로만 비교)가 반복된 SELECT를 찾는다. 판정은 PostgreSQL SQL로 한다(SQLite는 `FOR UPDATE`를 내지 않아 잠금 읽기와 일반 읽기를 구분하지 못한다). 시퀀스 호출(`nextval`)은 제외했다. 반복 58종 77건 중 쓰기 없이 바로 반복된 진짜 중복은 17건, 쓰기 뒤 재조회는 60건이다. 이번 실행의 잠금 읽기(`FOR UPDATE`) 중복은 없었다.

| 위치 | 반복 | 직전 쓰기 | 판단 |
|---|---|---|---|
| shipping.rb lock_shipment ↔ business_engine.rb scope(STALE_SCOPE) ↔ shipping.rb verify_shipment (출하 STEP 15·19, outbound_line 단건) | 3회 | 첫 두 번 사이 없음, 마지막은 쓰기 뒤 | **유지.** 두 번째는 `apply_plan`의 `guard(scope == @scope, "STALE_SCOPE")` 재조회다. 첫 읽기는 BEGIN 전(잠금 전)이고 이 재조회는 잠금 뒤다. `@order`가 `find_by!(**@scope)`로 이미 같은 범위를 필터하므로 제거하면 거절 코드가 STALE_SCOPE에서 RecordNotFound로 바뀐다. 세 번째는 쓰기 뒤 검증 |
| business_engine.rb lock_resources(328·332) ↔ scope(222) ↔ verify(571·577) (STEP 7·8·13·17, warehouse_task_line · stock_slice) | 3회 | 첫 두 번 사이 없음 | 같은 STALE_SCOPE 재조회 계열. 후속 PR에서 키·잠금·시점 확인 후 판단 |
| restrictions.rb (STEP 16·20, stock_hold 합계 · stock_hold · work_event) | 2~4회 | 일부 없음 | 보류·해제 경로. 후속 PR 후보 |
| business_engine.rb:51 (STEP 4, arrival) | 2회 | 없음 | 반입확정 경로. 후속 PR 후보 |
| 쓰기 뒤 재조회 60건 | | 있음 | 사후 검증이므로 유지(원장·잔액·이력 합계 대조) |

작업서가 요구한 `task_actions.rb`·`outbound_changes.rb`는 EX-007 실행 경로에서 위 표의 반복을 만들지 않았다(변경·취소 흐름은 EX-007이 쓰지 않는다). `outbound_changes.rb`·`restrictions.rb`의 다른 경로는 별도 시나리오 시험이 필요해 미조사다.

**결정: 출하 경로 엔진은 변경하지 않았다.** 출하의 유일한 쓰기 없는 반복이 의도된 TOCTOU 방어이고, 바꾸면 거절 코드가 달라진다. 작업서의 "키·잠금·시점이 다른 재조회는 유지" 조건에 따라 출하 SQL 수(STEP 15 TX 52건, STEP 19 TX 53건, SQLite)를 특성 고정으로 묶었다(SV-T03). 이 재조회를 줄이려면 STALE_SCOPE 의미와 거절 코드를 ADR로 정해야 한다.

## 시험

| ID | 내용 | 결과 |
|---|---|---|
| SV-T02-01 | CHECK 441건, STEP마다 v_invariant_errors 1회·COUNT 0회 | 통과 |
| SV-T02-02 | PRE 17, FINAL 30, UNCLASSIFIED 0, 28표 78행 유지 | 통과 |
| SV-T02-03 | 나머지 뷰 COUNT 3개와 진단 SQL 5건이 각각 1회 실행 | 통과 |
| SV-T02-04 | 원장 한 줄 변조 시 `STEP 11 v_invariant_errors`와 진단 행 | 통과 |
| SV-T02-05 | `A7 check 4` 번호 유지 | 통과 |
| SV-T02-06 | 진단 SQL이 없으면 COUNT 폴백, 변조 탐지 | 통과 |
| SV-T03 | 출하 STEP 15·19 TX 52·53건, outbound_line 단건 3회 고정 | 통과 |

- 전체 하네스: `ruby bin/check.rb` 12단계 통과(기존 10단계 건수 변경 전과 동일, sv01 18건/129단언, sv02 7건/91단언). pg_engine·pg_rails는 DATABASE_URL이 없으면 SKIP이다.
- PostgreSQL: `DATABASE_URL`을 지정한 `ruby bin/check.rb --only pg_engine` 통과(46건/675단언). `pg_rails`는 이번에 실행하지 않았다.
- 시험 기대값·검증 조건·허용 오차는 완화하지 않았다. 새 시험은 추가이며 기존 `a7_test`의 `A7 check 4` 기대는 그대로 통과한다.
- 새 오류 메시지는 `STEP n v_invariant_errors: [[...]]`로 진단 행이 붙는다. 이전 문자열과 정확히 비교하는 시험은 없었다.

## 한계와 미결

- 오류 탐지 범위는 같다. 실시간 검산(엔진 verify, 오류 뷰)은 건드리지 않았고 이번 변경은 시험 호출부뿐이다.
- 시험 검산은 운영 요청 경로가 아니므로 이번 건수 감소는 운영 응답에 영향이 없다. 운영 읽기량·실행계획·EXPLAIN은 미측정이다(SV-05).
- 엔진 재조회 17건 중 출하 2건은 유지로 결정했다. 나머지는 후속 PR로 키·잠금·시점을 확인한다. 후속 PR은 STALE_SCOPE 의미(잠금 전 읽기와 잠금 뒤 재확인)를 먼저 ADR로 정해야 안전하게 줄일 수 있다.
- 조사는 EX-007 한 시나리오와 PostgreSQL 한 번 실행이다. 데이터 규모를 바꾼 호출당 읽기량 변화(SQL-12)는 SV-05에서 본다.
- SQLite 결과와 PostgreSQL 건수 확인까지이며 잠금·동시성·대용량은 미검증이다.
