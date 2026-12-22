---
project: PRJ-001
id: MVP-S4-RESULT
status: implemented
date: 2026-12-23
decision: ADR-DEV-024
---
# MVP-S4 결과서 · 보류 화면

[작업서](../40-tasks/PRJ-001-MVP-S4.md) · [MVP 작업서](../40-tasks/PRJ-001-MVP.md) · [시연 안내](../40-tasks/PRJ-001-MVP-Demo-Guide.md)

위키·작업 일지·PM-03 현황·독립 검토는 이번 실행에서 하지 않았다(작업서 결정 7). 참조: 위키 운영지침·지식 지도는 열지 않았고 반영하지 않았다.

## 변경

- 화면 `/ui/holds`: `Ui::HoldsController`, 폼 2개, 고정 경로 2개(`POST /ui/holds/hold` = `STOCK_HOLD`, `POST /ui/holds/release` = `RELEASE_HOLD`). S3 방식(서버 요청키·실패 시 유지, `EngineGateway` 호출, 사유 표시, 칸 옆 구획 번호 안내, 보류 번호 자동 채움, STOCK_READ 때만 현황 표). 보류 사유는 입력 칸(기본 `RECALL_REVIEW`)이고 화면에 사유 목록이 없다. `authorize`·`business_day`·`approval`은 서버만 만든다(E1).
- 현황 표 2개(신규 `Wms::HoldStatusQuery`, 창고·화주 키 + 한도 20): 저장 구획(보유·할당·보류·빈 수량), 열린 보류.
- `Wms::Roles`: `HOLDER`(`STOCK_HOLD`, `RELEASE_HOLD`). `Demo::BUNDLES` 작업자·관리자에 추가, 조회 불변, 기존 역할 불변. `EngineGateway` 진입점 2개, 메뉴(`NAV`, `MenuFinder` "보류")·라우트 추가.
- `ErrorMapper`: 명시 매핑 `HOLD_REASON` 400, `RESERVED_REASON`·`ALREADY_RELEASED`·`RELEASE_DATE`·`HOLD_LOCATION` 422(전에는 표에 없어 경고 로그와 함께 422로 떨어졌다). 상태는 같은 422이며 엔진은 바꾸지 않았다. 없는 구획·보류 번호는 `RecordNotFound` → 404 `NOT_FOUND`.
- 안내서 3-4절(S4 절차, **시연 DB 재생성 필요**)과 MVP 작업서 S4 시험표·진행 상태를 더했다.
- 새 역할·메뉴의 직접 결과로 기대값이 바뀐 기존 시험 4건(약화·삭제 아님): `read_screens_test`(홈 메뉴 링크 6→7, `/ui/holds` 확인), `demo_test`(권한 행 `1+9+10+1`, GRANTED 19→21, 보류 동작 단언 추가), `mcp_reads_test` T09(메뉴에 보류 추가, 인덱스 이동, "보류" 검색 추가), `inbound_documents_lib_test`(역할 수 15→16).

## 시험 (`app/wms/test/integration/ui/holds_screen_test.rb`, 9 runs / 256 assertions, 모두 통과)

|ID|결과|
|---|---|
|S4-01 보류 5 → 가용 10→5, 보유 40·할당 30 무변경, 원장 무증가, 해제 칸 자동 채움|통과|
|S4-02 해제 → 가용 10, 보유·할당 무변경, 원장 무증가|통과|
|S4-03 `FREE_QTY`(11)·`RESERVED_REASON`·`HOLD_REASON`·없는 구획(404)·없는 보류 번호(404)·이중 해제(`ALREADY_RELEASED`), 모두 500 아님, `table_snapshot` 무변경, 입력·키 유지|통과|
|S4-03b 보류 경로 사유가 500이 아니고 화면 문구가 있음(보조)|통과|
|S4-04 조회 사용자 두 명령 → 403 `DENIED`, 감사 2건 채널 `UI`, 무변경|통과|
|S4-05 로그인 없음 → 로그인으로 이동(화면 + 2경로)|통과|
|S4-06 같은 키·내용 `REPLAY_ALLOWED` / 다른 내용 409 `REQUEST_CONFLICT` (보류·해제)|통과|
|S4-07 서버 소유 키 주입이 전달되지 않음(업무일 2026-12-15 유지)|통과|
|S4-08 시드 묶음 권한·메뉴|통과|

S4-01~03에서 `assert_invariants_clean`(불변식 뷰 0행)을 확인했다. 입력은 EX-007 STEP 01~15를 S1·S2·S3 폼으로 처리했다.

## 검사 명령과 결과

- 개발 중 개별 실행: `holds_screen_test`(9/256), `outbound_screen_test`(12/397), `demo_test`, `inbound_documents_lib_test`, `read_screens_test`(20/666), `mcp_reads_test`(15/112), `error_mapper_test`(11/77) 모두 0 실패.
- 마지막 실행: `ruby app/prj001/bin/check.rb --only rails` — **528 runs, 11038 assertions, 0 failures, 0 errors, 0 skips, 종료코드 0** (321.8초). SQLite 통과이며 PostgreSQL 잠금·동시성 통과가 아니다.
- 작업서의 전체 묶음(`--only ex007,...`)은 주 세션이 실행한다. 이번 실행에서는 NOT_RUN. PostgreSQL 묶음: NOT_RUN.

## SQL 원칙(SQL-01~12) 기록

- 호출당 조회: 화면 한 번에 현황 2건(창고·화주 키 + 한도 20; 구획별 열린 보류 합은 구획 키 부분 조회이며 `ix_hold_slice` 사용, 전체 보류 뷰 아님), 권한 1건. 명령은 엔진 경로만 지난다(엔진 SQL 불변, 기존 검산 유지).
- 변경 전후 SQL 수·읽기량, 대량 데이터 측정: **미측정**(SQLite 기능 시험, 소량). P08(PostgreSQL)에서 본다.

## 미검증·남은 위험

- 브라우저(수동·JS) 확인 안 함. 서버 렌더링 통합 시험만. 구획·보류가 20건을 넘으면 오래된 행은 표에 보이지 않는다.
- 부족 보류(`PICK_SHORTAGE`) 해소는 실사 경로이며 화면이 없다. 해제 화면은 `COUNT_REQUIRED`로 거절된다(시험은 사유 매핑만 확인, 부족 보류 행을 만드는 경로는 이번 범위 밖).
- `HOLD_LOCATION`·`RELEASE_DATE`는 매핑·문구만 확인했고 화면 시험으로 유도하지 않았다(`RELEASE_DATE`는 업무일이 고정이라 폼에서 만들기 어렵다).
- 새 오류 문구는 일반 규칙 설명이며 새 업무 정책이 아니다.
- 이미 만든 시연 DB에는 `HOLDER`가 없다. 안내서대로 DB를 다시 만들어야 한다.
- 독립 검토(M4), 푸시, PR, 병합: 하지 않음.
