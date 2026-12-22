---
project: PRJ-001
id: MVP-S1-result
status: implemented
date: 2026-12-22
decision: ADR-DEV-024
---
# MVP S1 결과 · 반입 화면

[MVP 작업서](../40-tasks/PRJ-001-MVP.md) · [ADR-DEV-024](../30-decisions/ADR-DEV-024-MVP-Scope.md) · [S0 결과](PRJ-001-MVP-S0-result.md) · 기준 main `8a8e26c`, 브랜치 `mvp-s1`

## 변경

|파일|내용|
|---|---|
|`app/wms/app/controllers/ui/inbound_controller.rb` (신규)|`/ui/inbound` 화면과 고정 경로 5개(예정·도착·검수·확정·반송). M2에 따라 `Wms::EngineGateway`를 개발 로그인 사용자(채널 UI)로 직접 호출한다. 폼에서 정해진 칸만 읽는다(E1). 요청키는 폼과 함께 발급하고, 실패 시 유지하고, 성공 뒤 새로 만든다(E3). 실패는 `Wms::ErrorMapper` 코드와 한글 문구로 같은 폼에 보인다(E4). 성공하면 결과 번호를 다음 폼에 자동으로 채운다|
|`app/wms/app/components/command_form_component.*` (신규)|명령 폼 공통 컴포넌트(준비·오류 상태, 숨은 요청키, 라벨·필수 표시, 오류 연결 `aria-describedby`·`aria-invalid`). S2~S4에서 재사용한다|
|`app/wms/app/views/ui/inbound/show.html.erb` (신규)|업무일 표시, 완료 알림, 폼 5개|
|`app/wms/config/routes.rb`, `ui/base_controller.rb`, `home/show.html.erb`, `user_bar_component.html.erb`|경로 5개, 메뉴에 "반입", 첫 화면 제목 "업무 화면", 상단 "WMS"|
|`test/integration/ui/inbound_screen_test.rb`, `test/components/command_form_component_test.rb` (신규)|MVP-S1-01~09, C01~C02|
|`test/integration/ui/read_screens_test.rb`|첫 화면 메뉴 링크 3 → 4개, 개발 로그인 꺼짐 404 대상에 `/ui/inbound` 추가|

엔진, DDL, `roles.rb`, HTTP API, `harness.yml`은 바꾸지 않았다. 권한 판정·감사 행·엔진 검사는 API와 같은 경로를 탄다.

## 시험 (2026-12-22, Windows, SQLite)

|ID|시험|결과|
|---|---|---|
|S1-01|폼 5개, 서로 다른 요청키, 확정 적용일에 업무일, 메뉴 링크|통과|
|S1-02|EX-007 STEP 01~05: 예정 100 → 도착 100 → 검수 90/10 → 확정 90 → 반송 10. 도착·검수 뒤 보유 0, 확정 뒤 90, 번호 자동 채움, 불변식 뷰 4종 0행|통과|
|S1-03|같은 키·같은 내용 재전송: 업무 표 무변경, `REPLAY_ALLOWED` 감사 1행(채널 UI)|통과|
|S1-04|같은 키·다른 내용: 409 `REQUEST_CONFLICT`, 키 유지, 전 표 무변경|통과|
|S1-05|합격량 초과 확정(91): 422 `PASS_LIMIT`, 문구 표시, 입력값·키 유지, 전 표 무변경, 보유 0|통과|
|S1-06|조회 사용자의 예정 등록: 403 `DENIED`, `DENIED` 감사 1행(채널 UI), 문서 없음|통과|
|S1-07|폼에 `business_day`·`authorize`·`approval`을 넣어도 엔진에 전달되지 않음(업무일 2026-12-15)|통과|
|S1-08|잘못된 번호(`x`): 400대 코드와 문구, 서버 오류 아님, 문서 없음|통과|
|S1-09|로그인 없이 화면·명령 → 로그인으로 이동, 문서 없음|통과|
|C01·C02|컴포넌트 준비·오류 상태 렌더링|통과|

- 건수: 반입 화면 9건 81단언, 컴포넌트 2건 15단언. `app/prj001`의 `ruby bin/check.rb` 22단계 PASS(rails 338 → 349건, 8,575단언). PostgreSQL 5단계는 미실행.
- 기존 시험 1건 조정: 첫 전체 검사에서 `read_screens_test.rb`의 "첫 화면 링크 3개" 단언이 실패했다. 메뉴에 반입을 의도적으로 추가했기 때문이다. 기대값을 4개로 바꾸고, 반입 링크 존재와 개발 로그인을 끈 상태의 `/ui/inbound` 404를 단언에 더했다(검사 강화, 완화 아님).
- 되돌림 확인: 실패 시 요청키 유지를 없애면 S1-04·S1-05가 실패했다. 선택 칸(로트)을 nil로 보내지 않으면 S1-02의 도착 단계가 `LINE_FIELDS`로 실패했다(개발 중 실제로 발견해 고침).
- 실제 브라우저(Playwright, Chromium, 임시 SQLite, 시연 변수): `demo-manager`로 로그인해 5단계를 입력했다. 예정 줄 번호 1002가 도착 폼에 채워졌다. 확정 91은 "PASS_LIMIT · 검수 합격 수량을 넘습니다"로 거절되고 입력값이 남았다. 90으로 고친 확정과 반송 10이 성공했다. 재고 화면에서 구획 재고 1010(위치 1)에 보유 90.000이 보였다. 콘솔 오류는 `favicon.ico` 404와 의도한 422 응답뿐이었다. 서버는 PID로 종료했고 임시 DB는 지웠다.

## 알게 된 점

- 확정 재고는 입고장 위치(위치 1, 출고 적격 아님)에 생겨 가용량이 0이다. EX-007과 같은 동작이며, S2 적치로 보관 위치에 옮겨야 가용량이 생긴다.
- 도착 줄의 `lot_id`는 엔진이 키 존재를 요구한다. 화면은 빈 로트를 nil로 보낸다.

## 한계

- 폼은 한 줄(상품 1개)만 입력한다. 여러 줄 입력은 MVP 범위 밖이다.
- 반입 진행 목록(예정·도착·검수 상태 표)은 없다. 번호는 완료 알림과 자동 채움으로 넘긴다.
- 브라우저 자동 시험(system test)은 S5에서 한다. 독립 검토는 MVP 끝에 한 번 한다(M4).
- SQLite만 확인했다. 동시성·성능은 판정하지 않는다(E5).
