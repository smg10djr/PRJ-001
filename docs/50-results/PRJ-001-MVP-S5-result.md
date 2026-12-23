---
project: PRJ-001
id: MVP-S5-RESULT
status: implemented
date: 2026-12-23
decision: ADR-DEV-024
---
# MVP-S5 결과서 · 브라우저 인수 시험(EX-007)

[작업서](../40-tasks/PRJ-001-MVP-S5.md) · [MVP 작업서](../40-tasks/PRJ-001-MVP.md) · [시연 안내](../40-tasks/PRJ-001-MVP-Demo-Guide.md)

위키·작업 일지·PM-03 현황·독립 검토는 이번 실행에서 하지 않았다(작업서 결정 7). 참조: 위키 운영지침·지식 지도는 열지 않았고 반영하지 않았다.

## 변경

- `app/wms/test/system/application_system_test_case.rb`, `ex007_browser_test.rb`(신규): headless Chrome(Capybara + Selenium). 로그인과 STEP 01~20의 모든 업무 명령을 화면 폼 입력과 버튼으로 실행한다. 엔진·게이트웨이를 직접 부르지 않고, 계정만 기존 시험 지원 코드(`Wms::Demo.seed_users!`)로 만든다.
- 판정: `app/prj001/test/reconcile.rb`의 `compare_step`(단계 00~20마다)과 `compare_tables`(마지막)를 `FullLab` 객체로 그대로 부른다. 비교기·기대 데이터는 바꾸거나 복제하지 않았다. `@results[n]`에는 DB에 저장된 명령 결과 JSON(`be_doc_request` 또는 `command_receipt`)을 넣는다.
- 시험이 폼의 숨은 요청키를 `EX007-nn`(적치·피킹 지시는 기준 데이터대로 `TP1`·`TK1`)으로 바꿔 넣는다. 제품 코드의 요청키 발급은 그대로다.
- `Gemfile` test 그룹에 `capybara`, `selenium-webdriver`. `bundle install --local`로 `Gemfile.lock`만 갱신했고 기존 gem 버전은 바뀌지 않았다(추가만: capybara 3.40.0, selenium-webdriver 4.41.0, addressable, matrix, public_suffix, rexml, rubyzip, websocket, xpath).
- `harness.yml`에 `mvp_system` 묶음(`app/wms`, `ruby bin/rails test test/system`). `watch`는 `app/wms/test/system/`만이다. CI 파일은 고치지 않았다(아래 NOT_RUN).
- 시험 전용 보정(`application_system_test_case.rb`): Capybara 3.40은 시험마다 Chrome을 `Storage.clearDataForOrigin origin "*"`로 초기화하는데 현재 Chrome 159가 `* is not a valid URL`로 거절해 모든 시험이 정리 단계에서 실패한다. 그 한 가지 거절만 무시하는 모듈을 덧붙였다(쿠키는 바로 앞 호출로 이미 지워진다).

## 더한 화면 칸과 이유

|화면|변경|이유|
|---|---|---|
|반입예정|선택 칸 "공급처"(`source_party_id`, 정수, 비우면 보내지 않음, 마스터 힌트 연결)|결정 3. EX-007 기준은 공급처 3이고 `INBOUND_ORDER` 표에 값이 있다. 엔진이 이미 받는 값이다.|
|반입확정|칸은 그대로. 엔진에는 `lines` 배열 대신 줄 값을 최상위에 둔 한 줄 형식(`flat`, 출고·적치 화면과 같은 방식)으로 보낸다|비교기는 STEP 04 결과를 `event_id`·`receipt_line_id` 최상위 키로 읽는데, `lines` 형식은 결과를 `lines[0]`에 중첩해 저장해서 `compare_tables`가 `receipt_line_id`를 찾지 못했다. 엔진의 승인된 RECEIPT_CONFIRM 계획서(`arrival_line_id`, `inspection_id`, `confirmed_qty`)가 받는 형식이며 엔진·DDL은 바꾸지 않았다.|

적치지시·피킹지시의 담당자 칸은 화면이 로그인 사용자 번호를 채우는데 기준 데이터는 사용자 1이어서, 시험이 `1`을 직접 입력한다(화면 변경 없음).

기존 시험 1건의 기대 문구만 맞췄다: `inbound_screen_test` S1-02의 반입확정 안내 정규식이 `완료 · 반입 번호`였는데 flat 결과는 `사건`이 앞에 붙어 `완료 · .*반입 번호 \d+`로 바꿨다(반입 번호 숫자 확인은 그대로, 약화 아님).

## 시험 (`app/wms/test/system/ex007_browser_test.rb`, 1 run / 66 assertions)

|ID|결과|
|---|---|
|S5-01 STEP 01~20 화면 처리, 단계(00~20)마다 `compare_step` 수량 19개 + 오류 뷰 + A7 검사|통과 (21단계)|
|S5-02 STEP 20 뒤 `compare_tables`|통과: 28표 78행, `WORK_EVENT` 11, `STOCK_LEDGER` 14|

두 시험 ID는 한 시험 메서드(한 번의 흐름)에 있다. 흐름을 두 번 돌리지 않으려는 선택이다.

## 검사 명령과 결과

- `ruby app/prj001/bin/check.rb --only mvp_system` 연속 3회: 각 1 run, 66 assertions, 0 failures (25.4초, 24.9초, 25.0초). 흔들리지 않았다.
- `ruby bin/rails test test/integration/ui/inbound_screen_test.rb`: 12 runs, 112 assertions, 0 failures.
- 마지막: `ruby app/prj001/bin/check.rb --only rails,mvp_system` — rails **528 runs, 11038 assertions, 0 failures** (321.5초), mvp_system 1 run, 66 assertions, 0 failures. 종료 통과. SQLite 통과이며 PostgreSQL 잠금·동시성 통과가 아니다.
- 내려받은 것: Selenium Manager의 브라우저 드라이버(chromedriver) 하나, 캐시는 `SE_CACHE_PATH`(저장소 파일에 경로를 쓰지 않음). gem은 새로 설치하지 않았다.
- 작업서의 전체 묶음(`--only ex007,...`)은 주 세션이 실행한다. 이번에는 NOT_RUN.

## NOT_RUN·한계

- CI(`.github/workflows/check.yml`): 고치지 않았고 실행하지 않았다. `bin/check.rb`가 `harness.yml`의 `mvp_system`을 함께 돌리므로 ubuntu-latest 러너의 Chrome과 Selenium Manager 내려받기에 기대고 있다. 실제 CI에서 확인하지 않았다(NOT_RUN).
- PostgreSQL 묶음 NOT_RUN.
- 검증력 한계: 요청키를 시험이 바꿔 넣고, `result_data` 열은 DB에서 읽은 값과 비교하므로 약하다. 수량 19개(단계마다)와 28표 값이 실제 근거다. 화면의 시각 표현, 접근성, 다른 브라우저는 검증하지 않았다.
- 시험은 Windows·Chrome 159에서만 실행했다. Capybara의 Chrome 초기화 보정은 Capybara가 고쳐지면 불필요해질 수 있다.
- 반입확정 화면 입력 형식이 바뀌었다(위). 같은 입력의 API(`/api/v1/receipts`)는 그대로 `lines` 형식이다. 화면과 API의 결과 JSON 모양이 다르다.
- **알려진 제한(M4 검토 R1, 2026-12-23, 코드 유지):** 구 화면·API의 `lines` 형식으로 성공한 반입확정을 같은 요청키로 새 화면(한 줄 형식)에서 다시 보내면 `REQUEST_CONFLICT`가 난다. 이중 반영은 없고 결과 JSON 모양만 다르다. S2~S5 적용에는 시연 DB 재생성이 필요해 이전 화면의 요청키가 남지 않으므로 그대로 둔다([검토 001](../70-review/chatgpt/PRJ-001-MVP-M4-Review-001.md), [FIX-02](../40-tasks/PRJ-001-MVP-FIX-02.md)).
- 독립 검토(M4), 푸시, PR, 병합: 하지 않음. (M4 검토는 이후 [Codex가 수행](../70-review/chatgpt/PRJ-001-MVP-M4-Review-001.md)했다.)

## SQL 원칙(SQL-01~12) 기록

SQL·뷰·Active Record 쿼리를 새로 쓰지 않았다(화면 칸·입력 형식·시험 추가만). 호출당 조회 범위 변화 없음, 측정은 해당 없음(미측정).
