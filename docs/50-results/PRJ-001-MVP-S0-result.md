---
project: PRJ-001
id: MVP-S0-result
status: implemented
date: 2026-12-22
decision: ADR-DEV-024
---
# MVP S0 결과 · 시연 환경

[MVP 작업서](../40-tasks/PRJ-001-MVP.md) · [ADR-DEV-024](../30-decisions/ADR-DEV-024-MVP-Scope.md) · [실행 안내서](../40-tasks/PRJ-001-MVP-Demo-Guide.md) · 기준 main `b7bc1f2`, 브랜치 `mvp-s0`

## 변경

|파일|내용|
|---|---|
|`app/wms/lib/wms/demo.rb` (신규)|M1 `business_day_provider`: `WMS_BUSINESS_DAY`는 개발 로그인이 켜졌을 때만 받는다. 실제 날짜 `YYYY-MM-DD`가 아니면 부팅을 거부한다. M3 `setup!`: development 환경의 빈 DB에만 엔진 표를 만들고 `seed_users!`를 실행한다. `seed_users!`: Bootstrap으로 `demo-admin`을 만들고, 이 호출 동안만 전역 계정 권한을 준 뒤 `UserAdmin`으로 세 묶음 사용자와 권한을 만든다. 모든 행에 감사 행이 남는다|
|`app/wms/config/initializers/wms.rb`|`after_initialize`에서 개발 로그인 검사 뒤 시연 업무일을 적용한다|
|`app/wms/lib/tasks/wms.rake`|`bin/rails wms:demo:setup`|
|`app/wms/test/lib/wms/demo_test.rb`, `test/integration/ui/demo_login_test.rb` (신규)|MVP-S0-01~08|

엔진, DDL, `roles.rb`, `harness.yml`, CI는 바꾸지 않았다. 업무일은 여전히 서버 설정에서만 오고 요청에서 받지 않는다(E1).

## 시험 (2026-12-22, Windows, SQLite)

|ID|결과|근거|
|---|---|---|
|S0-01~04|통과|값 적용, 값 없음, 시연 모드 아님 거부, 형식 오류 7종 거부(`2026-13-01`, `2026-02-30`, `20261215`, 앞뒤 공백, 개행, `today`)|
|S0-05|통과|사용자 5(시스템 DISABLED 1, 시연 ACTIVE 4), 열린 권한 11, `USER_CREATED` 3, `GRANTED` 11, `DENIED` 0, 전역 권한 설정 원복|
|S0-06|통과|작업자는 반입 5동작·재고 조회 허용, 감사 조회 거절. 관리자는 감사 조회 허용. 조회 사용자는 재고 조회만|
|S0-07|통과|test·production 환경에서 거부하고 표를 만들지 않음. 비어 있지 않은 DB는 거부, 사용자 수 불변|
|S0-08|통과|`demo-operator` 로그인 → `/ui/stock` 200, `demo-viewer`의 감사 화면 403|

- 단독 실행 8건 54단언 통과. `app/prj001`의 `ruby bin/check.rb`는 22단계 PASS(rails 330 → 338건, 8,475단언). PostgreSQL 5단계는 `DATABASE_URL`이 없어 미실행.
- 되돌림 확인: 시연 모드 검사를 없애면 S0-03이 실패하고, 전역 권한 원복을 없애면 S0-05가 실패했다. 두 경우 모두 원래 코드로 복원한 뒤 통과했다.
- 실제 실행: 임시 SQLite 파일에 `wms:demo:setup`을 실행해 사용자 3명이 출력됐고, 두 번째 실행은 거부됐다. 시연 변수로 서버(포트 3901)를 띄워 `demo-manager` 로그인 302 → 재고 화면 200, 감사 화면 200을 확인했다. 업무일 변수만 넣은 부팅은 `BootRefused`로 거부되고, 시연 모드에서는 `Wms::BusinessDay.current`가 `2026-12-15`였다. 서버는 PID로 종료했고 임시 DB는 지웠다.

## 한계

- 이 PC의 기존 `storage/development.sqlite3`(2026-12-17, 권한 표 없음)는 지우지 않았다. 안내서 1단계에서 사용자가 지운다.
- 쓰기 화면은 아직 없다(S1부터). 시연 업무일은 실습 데이터의 OPEN 업무일과 맞아야 한다.
- 독립 검토는 ADR-DEV-024 M4에 따라 MVP 끝(S5 뒤)에 한 번 한다.
- 반영: [운영지침](../wiki/운영지침.md)·[지식 지도](../wiki/index.md)를 읽고 개발현황, 시험 방법, 변경 기록, 작업 일지, 결정 색인에 반영했다. 결정 색인에 빠져 있던 ADR-DEV-023 행도 함께 추가했다.
