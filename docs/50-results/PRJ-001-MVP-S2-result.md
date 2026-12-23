---
project: PRJ-001
id: MVP-S2-RESULT
status: implemented
date: 2026-12-23
decision: ADR-DEV-024
---
# MVP-S2 결과서 · 적치 화면

[작업서](../40-tasks/PRJ-001-MVP-S2.md) · [MVP 작업서](../40-tasks/PRJ-001-MVP.md) · [시연 안내](../40-tasks/PRJ-001-MVP-Demo-Guide.md)

위키·작업 일지·PM-03 현황·독립 검토는 이번 실행에서 하지 않았다(작업서 결정 7). 참조: 위키 운영지침·지식 지도는 이번 실행에서 열지 않았고 반영하지 않았다.

## 변경

- 화면 `/ui/putaway`: `Ui::PutawayController`(고정 경로 `POST /ui/putaway/task` = `PUTAWAY_TASK_CREATE`, `POST /ui/putaway/execute` = `PUTAWAY_EXECUTE`). S1의 `CommandFormComponent`, 서버 발급 요청키(실패 시 유지), 사유 표시, 칸 옆 번호 안내를 재사용했다. 담당자 번호 기본값은 로그인 사용자 번호다. 지시를 만들면 지시 줄 번호가 실행 폼에 채워지고, STOCK_READ가 있으면 최근 반입 확정 줄의 번호·지시 가능 수량이 지시 폼에 채워진다. `authorize`·`business_day`·`approval`은 서버만 만든다(E1).
- 상태 표 두 개(STOCK_READ 때만): 반입 확정 줄(확정·지시·지시 가능)과 적치 지시 줄(지시·완료·상태). 신규 `Wms::PutawayStatusQuery`는 창고·화주 키로 한정하고 최신순 20건 한도이며, 줄마다의 합계는 쪽에 있는 행에 대해서만 상관 하위질의로 구한다.
- `Wms::Roles`: 새 역할 `PUTAWAY` = `PUTAWAY_TASK_CREATE`, `PUTAWAY_EXECUTE`. `Wms::Demo::BUNDLES`의 작업자·관리자에 추가(조회 묶음 불변). `Wms::EngineGateway.putaway_task_create`/`putaway_execute`. `Wms::ErrorMapper`에 `RECEIPT_LIMIT`·`TASK_LIMIT`·`TASK_STATUS`·`SOURCE`(422), `TASK_NO`(400) 명시. 메뉴(`Ui::BaseController::NAV`, `Wms::MenuFinder`)와 라우트 추가.
- 안내서 3-2절에 S2 절차와 **시연 DB 재생성 필요**를 적었고, MVP 작업서에 S2 시험표와 진행 상태를 더했다.
- Ruby 3.4 단언 2건(`proposal_confirm_test.rb`, `wms_mcp_server_test.rb`)을 `2c650bc`의 방식으로 별도 커밋(175883f)했다.
- 새 동작의 직접 결과로 기대값이 바뀐 기존 시험 4건(약화·삭제 아님, 같은 강도의 정확한 값): `read_screens_test`(홈 메뉴 링크 4→5와 `/ui/putaway` 확인), `demo_test`(GRANTED 감사 11→13, 권한 행 `1+5+6+1`, 적치 권한 단언 추가), `mcp_reads_test` T09(메뉴 목록에 적치 추가, 작업자·조회 인덱스 이동, "적치" 이름 검색 추가), `inbound_documents_lib_test`(역할 수 11→12).

## 시험 (`app/wms/test/integration/ui/putaway_screen_test.rb`, 9 runs / 163 assertions, 모두 통과)

|ID|시험 이름|결과|
|---|---|---|
|S2-01|`S2-01 a task for 90 changes no stock: one task, no new ledger row; the form is prefilled`|통과|
|S2-02, S2-03|`S2-02 and S2-03 split putaway 60 then 30 moves 90 to storage and finishes the task` (30/60/60/60 → 0/90/90/90, 줄·작업 DONE)|통과|
|S2-04|`S2-04 over the received quantity (RECEIPT_LIMIT) and over the task quantity (TASK_LIMIT) are refused, input and key kept`|통과|
|S2-10|`S2-10 the same task number with a new request key is refused as DOCUMENT_CONFLICT (409), nothing changes, input and key kept` (검토 F1)|통과|
|S2-05|`S2-05 a viewer is refused on both commands (403 DENIED) with audit rows on channel UI`|통과|
|S2-06|`S2-06 without a login the screen and both commands go to the login`|통과|
|S2-07|`S2-07 the same key and content again changes nothing (REPLAY_ALLOWED); the same key with other content is 409 REQUEST_CONFLICT`|통과|
|S2-08|`S2-08 E1: server-owned keys in the forms are not passed to the engine`|통과|
|S2-09|`S2-09 the demo seed gives PUTAWAY to the operator and the manager, not to the viewer; the menu follows`|통과|

S2-01~03·04에서 `assert_invariants_clean`(`v_invariant_errors`, `v_restriction_errors`, `v_inbound_errors`, `v_ship_errors` 0행)을 확인했다. 입력은 S1 시험과 같은 EX-007 STEP 01~05를 S1 폼으로 수행했다.

## 검토 반영 (reviewSha 47d87a9)

- F1: 같은 지시 문서 번호를 새 요청키로 다시 지시하면 500 DB_ERROR였다. `ErrorMapper::DOCUMENT_UNIQUE`에 SQLite `warehouse_task`의 (창고, 화주, task_no) 유일 규칙을 추가해 409 `DOCUMENT_CONFLICT`와 중복 문구를 보인다. 시험 S2-10 추가(무변경·입력·키 유지·불변식 0행). **PostgreSQL은 미처리:** `app/prj001/db_pg/02_lab.sql`의 이 유일 규칙은 이름이 없는 `unique(...)`라 제약 이름을 확인할 수 없어 `DOCUMENT_CONSTRAINTS`에 추측해 넣지 않았다. PostgreSQL에서는 기존처럼 500 DB_ERROR로 남으며, 이름 부여는 DDL 변경이라 별도 승인이 필요하다.
- **정정(MVP-FIX-01·02, 2026-12-23):** 위 F1의 "PostgreSQL은 미처리… 이름 부여는 DDL 변경이라 별도 승인이 필요하다"는 틀린 설명이다. DDL은 바꾸지 않고, PostgreSQL이 붙인 자동 제약 이름(`warehouse_task_warehouse_id_owner_id_task_no_key`)을 `DOCUMENT_CONSTRAINTS`에 넣어 409 `DOCUMENT_CONFLICT`로 풀었다. 시험은 `pg_constraint`의 실제 이름이 목록에 있는지 확인하며 CI PostgreSQL 16에서 통과했다([MVP-FIX-01](../40-tasks/PRJ-001-MVP-FIX-01.md)).
- F2: S2-04의 지시 거절 부분이 `table_snapshot` 전체를 거절 직후 비교한다.

## 검사 명령

`ruby app/prj001/bin/check.rb --only ex007,invariants,a7,precision,reservation,daily,recheck,p06,rails,auth,sv01,sv02,sv03,sv05,sv06,pilot01,auto_count_evidence_list_test,auto_pilot_02_replay_test,auto_pilot_03_unreserve_test,auto_pilot_06_unreserve_conflict_test,auto_test04_full_release_test,auto_test05_sequential_release_test`

- 전체 묶음 1차 실행: `rails`만 실패(4건: 위 기존 시험 기대값 3건 + 로그에 보이지 않은 1건은 2차에서 `inbound_documents_lib_test`로 확인), 나머지 단계 전부 PASS(ex007 28표 78행, invariants, a7 166건, precision, reservation, daily, recheck, p06, auth, sv01·02·03·05·06, pilot01, auto_* 6건).
- 기대값 갱신 후 전체 묶음 2차 실행: `rails` 506건 중 1건 실패(`inbound_documents_lib_test`의 역할 수), 나머지 단계 PASS. 이 시험 갱신 뒤 `--only rails` 단독 재실행: **506 runs, 10331 assertions, 0 failures, 0 errors, 0 skips, 종료코드 0**. 갱신은 시험 파일뿐이라 나머지 단계는 마지막 변경 뒤 다시 돌리지 않았고 2차 실행 결과(PASS)를 근거로 한다. 한 번에 모든 단계를 통과한 단일 실행은 없다.
- 기준 SHA의 Ruby 3.4 실패 2건은 위 단언 수정으로 해소됐다.

## SQL 원칙(SQL-01~12) 기록

- 호출당 조회: 화면 한 번에 `MasterHints` 5건(기존), 상태 표 2건(창고·화주 키 + 한도 20), 권한 1건. 명령은 엔진 경로만 지난다(엔진 SQL 불변, 기존 검산 유지).
- 변경 전후 SQL 수·읽기량, 대량 데이터 측정: **미측정**(SQLite 기능 시험 범위, 데이터 소량). 행 수 증가에 따른 지연은 P08(PostgreSQL)에서 본다.

## 미검증·남은 위험

- PostgreSQL 묶음: NOT_RUN(작업서 지시). SQLite 결과는 PostgreSQL 잠금·동시성 판정이 아니다.
- 독립 검토(M4), 푸시, PR, 병합: 하지 않음. 작업서 결과란은 주 세션이 쓴다.
- 이미 만든 시연 DB에는 `PUTAWAY` 권한이 없다. 안내서대로 DB를 지우고 다시 만들어야 한다.
- 브라우저(수동·JS) 확인은 하지 않았다. 통합 시험(서버 렌더링)만 수행했다. 지시 줄이 20건을 넘으면 표에서 오래된 줄이 보이지 않는다.
- 새 오류 사유(`SOURCE`, `DESTINATION`, `TASK_STATUS`) 문구는 일반 규칙 설명이며 업무 정책 새로 정한 것이 아니다. `DESTINATION`은 기존 엔진 매핑(내부 정합성 오류, 500)을 바꾸지 않았다.
