---
project: PRJ-001
id: P09-04-S1-result
status: implemented
date: 2026-12-20
---
# P09-04 1단계 결과 · UI 스택 도입

[작업서](../40-tasks/PRJ-001-P09-04.md) · [시험표 IN04-S](../40-tasks/PRJ-001-P09-04-tests.md) · [ADR-DEV-023](../30-decisions/ADR-DEV-023-P09-04-Read-API-Screens.md) Q3-A. 브랜치 `p09-04-ui-stack`(기준 `sv-balance-design` 31f4af6). 업무 기능과 라우트는 추가하지 않았다.

## 도입 내용

| 구성 | 선택 | 근거 |
|---|---|---|
| 자산 | propshaft 1.3.2 + importmap-rails 2.2.3 | Node 없이 Windows에서 동작 |
| Hotwire | turbo-rails 2.0.23, stimulus-rails 1.3.4 | ADR-DEV-020 |
| CSS | tailwindcss-rails 4.7.0(Tailwind 4.3.5 독립 실행 파일) + daisyUI 5.8.3 번들 | npm 없이 `@plugin "./daisyui.mjs"`. 번들 두 파일을 `app/assets/tailwind/`에 포함 |
| 컴포넌트 | view_component 4.25.0, 예시 `NoticeComponent`(빈·일반·오류) | 첫 공통 화면부터 ViewComponent |
| 레이아웃 | `app/views/layouts/application.html.erb` | 빈 레이아웃. 화면·라우트 없음 |

AG Grid Community는 첫 그리드가 필요한 2단계에서 추가한다(미사용 자산을 먼저 들이지 않음). 빌드 산출물 `app/assets/builds/tailwind.css`는 git 제외이고, `bin/rails test`가 파일이 없으면 시험 준비 단계(`test/support/ui_build.rb`)에서 빌드한다.

## 시험 결과 (2026-12-20, Windows, SQLite)

| ID | 결과 | 근거 |
|---|---|---|
| S01 | 통과 | `app/wms` `bin/rails test`: 도입 전 225건·6208단언 → 233건·6241단언(신규 8건 33단언), 실패 0 |
| S02 | 통과 | `app/prj001`에서 `ruby bin/check.rb` CHECK PASS(15단계, ex007 28표 78행, a7 154건, rails 233건). `harness.yml`·CI 변경 없음 |
| S03 | 통과 | `bundle install` 해결. Gemfile.lock은 28줄 추가뿐이며 `rails`·`activerecord 8.0.2`, `bigdecimal 3.1.5` 등 핀한 버전 변경 없음 |
| S04 | 통과 | 레이아웃이 lang·stylesheet·importmap 태그와 함께 렌더, `tailwind.css`(daisyUI `.btn` 포함)와 `application.js`·`turbo.min.js`·`stimulus.min.js`·`controllers/index.js`가 200 |
| S05 | 통과 | `NoticeComponentTest` 5건: 빈·일반·오류, 메시지 이스케이프, 알 수 없는 상태 거절 |
| S06 | 통과 | `app/prj001`·`harness.yml`·`.github` diff 없음, `db/*.sql` 변경 없음, API 라우트 9개(POST 8·GET 1)와 `GET /up` 유지, 기존 시험 전부 통과 |

추가로 `DATABASE_URL=postgres://postgres@localhost:5433/postgres`로 `pg_rails` 단계 통과(20건·170단언).

## 미검증·미결

- 브라우저 실제 화면, Turbo·Stimulus 동작은 시험하지 않았다. 레이아웃·자산 응답 수준이며 화면 시험은 2단계(IN04-U)이다.
- CI(Linux)에서의 `bundle install`·빌드는 아직 돌리지 않았다. Gemfile.lock에 `tailwindcss-ruby` Linux 플랫폼이 들어 있다. PR의 CI 결과로 확인한다.
- daisyUI 번들은 `releases/latest` 시점(5.8.3)의 파일을 고정했다. 갱신은 파일 교체와 이 문서의 버전 수정으로 한다.
- 개발·시연 로그인 메커니즘, AG Grid, 조회 API·화면은 2단계이다.
