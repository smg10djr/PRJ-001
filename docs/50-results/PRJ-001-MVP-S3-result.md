---
project: PRJ-001
id: MVP-S3-RESULT
status: implemented
date: 2026-12-23
decision: ADR-DEV-024
---
# MVP-S3 결과서 · 출고 화면

[작업서](../40-tasks/PRJ-001-MVP-S3.md) · [MVP 작업서](../40-tasks/PRJ-001-MVP.md) · [시연 안내](../40-tasks/PRJ-001-MVP-Demo-Guide.md)

위키·작업 일지·PM-03 현황·독립 검토는 이번 실행에서 하지 않았다(작업서 결정 7). 참조: 위키 운영지침·지식 지도는 열지 않았고 반영하지 않았다.

## 변경

- 화면 `/ui/outbound`: `Ui::OutboundController`, 폼 7개, 고정 경로 7개(`POST /ui/outbound/order|reserve|allocate|pick-task|pick|check|ship` = `OUTBOUND_REGISTER`·`STOCK_RESERVE`·`STOCK_ALLOCATE`·`PICK_TASK_CREATE`·`PICK_EXECUTE`·`OUTBOUND_CHECK`·`SHIP_CONFIRM`). S1·S2 방식(서버 요청키·실패 시 유지, `EngineGateway` 호출, 사유 표시, 칸 옆 번호 안내, 이전 결과 번호 자동 채움, STOCK_READ 때만 현황 표). 피킹지시 담당자 번호 기본값은 로그인 사용자 번호(결정 2). 검수는 합격 수량만 받고 `fail_qty`는 서버가 `"0"`을 넣는다(결정 3·E1).
- 현황 표 4개(신규 `Wms::OutboundStatusQuery`, 창고·화주 키 + 최신순 20건 한도): 출고 줄, 예약·할당·피킹 완료 번호, 피킹지시 줄, 재고 있는 저장 구획. 할당 구획 번호 기본값은 첫 저장 구획이다.
- `Wms::Roles`: `OUTBOUND`(지시·예약·할당), `PICKER`(피킹지시·실행), `SHIPPER`(검수·확정). `Demo::BUNDLES` 작업자·관리자에 추가, 조회 불변. `EngineGateway` 진입점 7개. 메뉴(`NAV`, `MenuFinder`)·라우트 추가.
- `ErrorMapper`: SQLite `outbound_order` 유일 규칙을 `DOCUMENT_UNIQUE`에 추가(피킹지시 번호는 S2의 `warehouse_task` 규칙이 이미 포함). 출고 경로에서 호출자 입력이 부르는 사유(`ORDER_LIMIT`, `AVAILABLE`, `FREE_QTY`, `POOL`, `NOT_PICKED`, `CHECK_LIMIT`, `PASS_SHORTAGE`, `PICKED_LIMIT` 등)를 명시 매핑했다. **`DESTINATION`은 `INTERNAL`(500)에서 422로 옮겼다**: 피킹지시 도착 위치가 출고 준비 위치가 아니면 엔진이 이 코드를 내는데 호출자 입력 탓이라 500이면 안 된다(S2 적치에도 같은 효과). 엔진은 바꾸지 않았다.
- 안내서 3-3절(S3 절차, **시연 DB 재생성 필요**)과 MVP 작업서 S3 시험표·진행 상태를 더했다.
- 새 역할·메뉴의 직접 결과로 기대값이 바뀐 기존 시험 4건(약화·삭제 아님): `read_screens_test`(홈 메뉴 링크 5→6, `/ui/outbound` 확인), `demo_test`(권한 행 `1+8+9+1`, GRANTED 13→19, 출고 7개 동작 단언 추가), `mcp_reads_test` T09(메뉴에 출고 추가, 인덱스 이동, "출고" 검색 추가), `inbound_documents_lib_test`(역할 수 12→15).

## 시험 (`app/wms/test/integration/ui/outbound_screen_test.rb`, 12 runs / 397 assertions, 모두 통과)

|ID|결과|
|---|---|
|S3-01 지시·예약·할당 80 (90/80/10, 폼 자동 채움)|통과|
|S3-02 피킹지시 80(재고·원장 무변경), 피킹 50 (저장 40, 출고 대기 50)|통과|
|S3-03 검수 50, 확정 30 (보유 60, 출고 30, 불합격 0)|통과|
|S3-04 피킹 30 → 검수 30 → 확정 50 (보유 10, 출고 80, 작업·지시 완료)|통과|
|S3-05 `ORDER_LIMIT`·`PASS_SHORTAGE`·`TASK_LIMIT` 거절, `table_snapshot` 무변경, 입력·키 유지|통과|
|S3-05b 출고 경로 사유가 500이 아니고 화면 문구가 있음(보조 시험)|통과|
|S3-06 같은 지시번호·같은 피킹지시 번호 새 키 → 409 `DOCUMENT_CONFLICT`, 무변경|통과|
|S3-07 조회 사용자 7개 명령 → 403 `DENIED`, 감사 7건 채널 `UI`, 무변경|통과|
|S3-08 로그인 없음 → 로그인으로 이동(화면 + 7경로)|통과|
|S3-09 같은 키·내용 `REPLAY_ALLOWED` / 다른 내용 409 `REQUEST_CONFLICT` (지시·예약)|통과|
|S3-10 서버 소유 키와 `fail_qty` 주입이 전달되지 않음|통과|
|S3-11 시드 묶음 권한·메뉴|통과|

S3-01~05·06에서 `assert_invariants_clean`(불변식 뷰 0행)을 확인했다. 입력은 EX-007 STEP 01~08을 S1·S2 폼으로 처리했다.

## 검사 명령과 결과

- 개발 중 관련 파일 개별 실행: `outbound_screen_test`(12/397, 0 실패), `putaway_screen_test`(9/163), `error_mapper_test`(11/77), `demo_test`, `inbound_documents_lib_test`, `read_screens_test`, `mcp_reads_test`, `ui_stack_test` 모두 0 실패.
- 마지막 실행: `ruby app/prj001/bin/check.rb --only rails` — **519 runs, 10772 assertions, 0 failures, 0 errors, 0 skips, 종료코드 0** (314.8초, 기준 SHA의 506 + S3 12 + 기존 1건 증가분). SQLite 통과이며 PostgreSQL 잠금·동시성 통과가 아니다.
- 작업서의 전체 묶음(`--only ex007,...`)은 주 세션이 실행한다. 이번 실행에서는 NOT_RUN. PostgreSQL 묶음: NOT_RUN.

## SQL 원칙(SQL-01~12) 기록

- 호출당 조회: 화면 한 번에 `MasterHints` 5건(기존), 현황 4건(모두 창고·화주 키 + 한도 20, 이력 합산 없음), 권한 1건. 명령은 엔진 경로만 지난다(엔진 SQL 불변, 기존 검산 유지).
- 변경 전후 SQL 수·읽기량, 대량 데이터 측정: **미측정**(SQLite 기능 시험, 소량). P08(PostgreSQL)에서 본다.

## 미검증·남은 위험

- **정정(MVP-FIX-01·02, 2026-12-23):** 아래 "PostgreSQL 문서 중복"의 "이름 부여는 DDL 변경이라 별도 승인이 필요하다"는 틀린 설명이다. DDL 변경 없이 자동 제약 이름(`outbound_order_warehouse_id_owner_id_source_system_ext_orde_key`, `warehouse_task_warehouse_id_owner_id_task_no_key`)을 `DOCUMENT_CONSTRAINTS`에 넣어 409 `DOCUMENT_CONFLICT`로 풀었고 CI PostgreSQL 16에서 통과했다([MVP-FIX-01](../40-tasks/PRJ-001-MVP-FIX-01.md)). 출고 지시번호는 M4 검토 R3에 따라 실제 명령 경로의 PostgreSQL 시험도 더했다([FIX-02 결과](PRJ-001-MVP-FIX-02-result.md)).
- **`DESTINATION` 범위 정정(M4 R2):** 이 결과서의 "`DESTINATION` 500→422" 변경은 지시 생성(`PUTAWAY_TASK_CREATE`, `PICK_TASK_CREATE`)에만 적용한다. 반입확정·적치 실행·피킹 실행처럼 저장된 위치를 읽는 경로는 이전처럼 500 `ENGINE_INVARIANT`이다.
- **PostgreSQL 문서 중복:** `db_pg/01_schema.sql`의 `outbound_order` 유일 규칙(`unique(warehouse_id,owner_id,source_system,ext_order_no,split_no)`)과 `db_pg/02_lab.sql`의 `warehouse_task` 규칙은 이름 없는 `unique(...)`라 `DOCUMENT_CONSTRAINTS`에 넣지 않았다. PostgreSQL에서 같은 지시번호·피킹지시 번호 재전송은 500 `DB_ERROR`로 남는다. 이름 부여는 DDL 변경이라 별도 승인이 필요하다.
- 브라우저(수동·JS) 확인 안 함. 서버 렌더링 통합 시험만. 줄이 20건을 넘으면 표에서 오래된 줄이 보이지 않는다.
- 취소·예약/할당 해제·피킹 부족/복귀·검수 불합격 처리·보류는 제외 범위(화면 없음).
- 새 오류 문구는 일반 규칙 설명이며 새 업무 정책이 아니다. 예: `STAGE`("이미 피킹된 구획") 문구는 엔진 조건(해당 구획에 할당 외 단계의 약정이 있음)을 줄여 쓴 것이다.
- 이미 만든 시연 DB에는 출고 역할이 없다. 안내서대로 DB를 다시 만들어야 한다.
- 독립 검토(M4), 푸시, PR, 병합: 하지 않음.
