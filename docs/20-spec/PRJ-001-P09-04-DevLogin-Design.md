---
project: PRJ-001
id: P09-04-DevLogin-Design
status: approved
date: 2026-12-20
baseline: p09-04-ui-stack (1단계 구현 포함)
---
# P09-04 2단계 설계 메모 · 개발·시연 전용 로그인

[API 계약 6절](PRJ-001-P09-04-API.md)이 "구현 메커니즘 세부는 2단계 첫 설계 메모로 보고하고 승인 뒤 쓴다"고 남긴 부분이다. **2026-12-20 사용자가 5절 L1~L5를 추천안대로 승인했다(A, A, A, A, A).** 구현은 아직 없다. [ADR-DEV-023](../30-decisions/ADR-DEV-023-P09-04-Read-API-Screens.md) Q2-A(개발·시연 전용, 운영 부팅 거부, 운영 인증의 근거로 쓰지 않음)가 전제이다. 운영 verifier(AUTH-05)는 다루지 않는다.

## 1. 풀어야 할 문제

브라우저는 `Authorization: Bearer` 헤더를 붙이지 못한다. 그래서 API가 쓰는 `Wms::Authenticator`(토큰 → verifier → `wms_user` → `Principal`)를 화면에 그대로 쓸 수 없다. 화면은 로그인 뒤 세션으로 같은 `Principal`을 만들고, 이후 권한 판정(`Wms::Grants.open_for`)과 거절 감사는 API와 같은 코드를 쓴다. 이 메모는 "누구로 로그인시키나", "세션을 어디에 두나", "무엇으로 막나"를 정한다.

## 2. 현재 소스에서 확인한 사실

| 사실 | 근거 | 영향 |
|---|---|---|
| `Principal`은 `user_id, issuer, subject, channel, request_id`이고 토큰을 담지 않는다 | [principal.rb](../../app/wms/lib/wms/principal.rb) | 세션 사용자도 같은 객체로 만들면 하위 코드가 바뀌지 않는다 |
| 감사 `channel`은 DDL 제약이 `API·UI·AI·OPS` | [16_auth.sql](../../app/prj001/db/16_auth.sql) 53행 | 화면 요청의 `channel`을 `"UI"`로 쓸 수 있다. DDL 변경 없음 |
| `wms_user`는 `(issuer, subject)`로 유일하고 `status`가 `ACTIVE`·`DISABLED`이다. 자동 가입 없음 | [authenticator.rb](../../app/wms/lib/wms/authenticator.rb) | 화면 로그인도 자동 가입을 하지 않는다 |
| `ApplicationController`는 `ActionController::Base`라 세션·CSRF를 쓸 수 있고 API 컨트롤러는 `ActionController::API`라 세션이 없다 | `app/controllers` | 화면 컨트롤러만 세션을 쓰고 API는 그대로다. 두 경로가 섞이지 않는다 |
| `config.x.wms.verifier`는 운영에서 `nil`이고 user 모드는 verifier가 없으면 503이다 | [wms.rb](../../app/wms/config/initializers/wms.rb) | 개발 로그인은 verifier를 만들지 않는다. API의 503 동작을 바꾸지 않는다 |
| `filter_parameters`에 `:secret`, `:token`이 있다 | filter_parameter_logging.rb | 로그인 비밀을 `dev_secret`처럼 `secret`이 들어간 이름으로 받으면 로그에서 가려진다 |
| 시험 환경의 캐시는 `null_store`이다 | [test.rb](../../app/wms/config/environments/test.rb) | 시도 제한(`rate_limit`)은 시험에서 저장소를 바꿔야 확인된다 |

## 3. 제안 설계

### 3.1 켜짐과 부팅 거부

- 설정: `WMS_DEV_LOGIN=1`이면 `config.x.wms.dev_login = true`. 그 외 값·미설정은 꺼짐.
- 부팅 거부(초기화에서 `raise`): ① `Rails.env.production?`이고 켜짐 ② 켜짐인데 `WMS_AUTH_MODE`가 `user`가 아님(legacy에는 권한 부여가 없어 화면 판정이 불가) ③ 켜짐인데 `WMS_DEV_LOGIN_SECRET`이 16자 미만.
- 라우트는 항상 정의하고 컨트롤러 첫 `before_action`에서 꺼짐이면 404를 낸다(U03). 시험이 실행 중에 설정을 바꿀 수 있고, 꺼진 서버에 로그인 경로가 있다는 사실이 드러나지 않는다.

### 3.2 누구로 로그인하나 (핵심 결정, L1)

- **개발 전용 발급자 `urn:wms:dev`의 `wms_user`만 로그인할 수 있다.** 폼 입력은 사용자 식별자(`subject`)와 개발 비밀 두 가지다. 서버가 `issuer = urn:wms:dev`로 고정해 `wms_user`를 찾는다. 운영 발급자 사용자로는 이 경로로 로그인할 수 없으므로, 개발 로그인이 켜져 있어도 실제 신원 사용자를 사칭하지 못한다.
- 개발 비밀은 서버 설정 `WMS_DEV_LOGIN_SECRET`과 상수 시간 비교한다(`secure_compare` 두 해시). 틀린 비밀과 없는 사용자는 같은 응답(로그인 실패, 같은 문구)으로 구분을 숨긴다. `DISABLED` 사용자는 실패다.
- 자동 가입 없음. 사용자는 기존 도구로 만든다: 첫 관리자 `bin/wms_bootstrap --issuer urn:wms:dev --subject <이름> --scope 1:1`, 이후 `UserAdmin.create_user!`와 `grant!`. **새 시드 도구를 만들지 않는다**(이 단계 범위 밖, 권한 부여는 기존 승인 경로).
- 로그인 성공 시 `Principal.new(user_id:, issuer: "urn:wms:dev", subject:, channel: "UI", request_id:)`를 요청마다 만든다.

### 3.3 세션

- Rails 쿠키 세션을 쓴다(서버 저장소·새 테이블 없음, DDL 변경 없음). 세션에는 `user_id`와 로그인 시각(`issued_at`)만 넣고 신원 원문과 비밀은 넣지 않는다.
- **요청마다 `wms_user`가 `ACTIVE`인지 다시 읽는다.** 사용자를 중지하면 그다음 요청부터 막힌다. 쿠키 값만 믿지 않는다.
- 유휴 30분, 절대 8시간이 지나면 세션을 버리고 로그인으로 보낸다(시각은 서버 `Wms::Clock`).
- 로그인 성공 시 `reset_session` 뒤 값을 넣는다(세션 고정 방지). 로그아웃은 `reset_session`이고 `POST` + CSRF 토큰이다.
- 쿠키: `HttpOnly`(기본), `SameSite=Lax`를 `config/initializers/session_store.rb`에 명시한다(U08). production 부팅이 거부되므로 `Secure`는 이 범위에서 쓰지 않는다.
- CSRF: 화면 컨트롤러는 Rails 기본 보호(`protect_from_forgery with: :exception`)를 유지한다. 시험 환경은 보호를 꺼 두므로 U08은 해당 시험에서만 켠다.

### 3.4 접근 범위와 시도 제한

- 로그인 경로는 기본적으로 **루프백(127.0.0.1, ::1) 요청만** 받는다(L2). 다른 주소는 꺼진 것처럼 404다. 한 대의 PC에서 하는 개발·시연이 대상이며, 같은 망의 다른 PC에 시연하려면 별도 결정이다.
- 로그인 시도는 Rails 8 `rate_limit`으로 분당 10회로 제한한다. 초과는 429. 저장소는 개발·시연에서 메모리 저장소다(L3).

### 3.5 기록

- 로그인 성공·실패는 `auth_audit`에 쓰지 않는다. 기존 `kind` 값에 로그인이 없고, 추가는 DDL 변경이다. 서버 로그에 "결과 + user_id(있을 때)" 한 줄만 남긴다. 비밀·subject 원문·토큰은 남기지 않는다.
- 조회 화면의 권한 거절은 API와 같이 `Wms::ReadRefusal`(계약 4절)이 `channel: "UI"`로 DENIED 1행을 쓴다.

### 3.6 코드 배치와 범위

| 파일(안) | 내용 |
|---|---|
| `config/initializers/wms.rb` 보강 | `dev_login`, `dev_login_secret`, 부팅 거부 3종 |
| `config/initializers/session_store.rb`(신규) | `HttpOnly`, `SameSite=Lax`, 쿠키 이름 |
| `lib/wms/dev_login.rb`(신규) | 비밀 확인, `urn:wms:dev` 사용자 조회, 세션 값 검증(유휴·절대 만료, ACTIVE 재확인) → `Principal` |
| `app/controllers/ui/base_controller.rb`(신규) | 켜짐·루프백 확인, 세션 → `Principal`, 없으면 로그인으로 이동 |
| `app/controllers/ui/sessions_controller.rb`(신규) | 로그인 폼·로그인·로그아웃 |
| 라우트 | `/ui/login`(GET·POST), `/ui/logout`(POST) 추가. 기존 API 라우트 불변 |
| 컴포넌트 | 로그인 폼, 상단 사용자 표시·로그아웃 |

엔진, `app/prj001`, DDL, `harness.yml`은 건드리지 않는다. API 인증 경로(`Api::BaseController`, `Wms::Authenticator`)는 바꾸지 않는다.

## 4. 시험 (시험표에 반영됨)

기존 U02~U04, U08에 이어 [시험표](../40-tasks/PRJ-001-P09-04-tests.md)의 IN04-L01~L11로 반영했다.

|안 ID|기대|
|---|---|
|L01|비밀이 맞고 `urn:wms:dev` 사용자이면 로그인되고 세션 쿠키가 생긴다. 응답·쿠키에 비밀·신원 원문이 없다|
|L02|틀린 비밀, 없는 사용자, `DISABLED` 사용자는 같은 응답이다. 세션이 생기지 않는다|
|L03|다른 발급자의 `wms_user`로는 올바른 비밀로도 로그인되지 않는다|
|L04|로그인 뒤 사용자를 `DISABLED`로 바꾸면 다음 요청이 로그인으로 이동한다|
|L05|유휴 30분·절대 8시간 초과 세션은 거절된다(시계 주입)|
|L06|로그인마다 세션이 새로 만들어진다(`reset_session`)|
|L07|루프백이 아닌 주소의 로그인 요청은 404다|
|L08|분당 10회를 넘으면 429다(시험에서 캐시 저장소 교체)|
|L09|켜짐 + `legacy` 모드, 켜짐 + 비밀 16자 미만은 부팅이 거부된다|
|L10|로그인·로그아웃이 `auth_audit`와 재고 6개 표를 바꾸지 않는다|
|L11|화면에서 만든 `Principal`의 `channel`은 `UI`이고 거절 감사 행도 `UI`다|

## 5. 질문과 추천

| ID | 질문 | 선택지 | 추천 |
|---|---|---|---|
| L1 | 누구로 로그인시키나 | A `urn:wms:dev` 사용자 + 공유 개발 비밀. B 모든 ACTIVE 사용자 목록에서 선택(비밀 없음). C 사용자별 비밀 | **A.** B는 운영 사용자도 사칭할 수 있어 위험하다. C는 비밀 저장 구조가 필요해 DDL 변경이다 |
| L2 | 접근 범위 | A 루프백만. B 어디서나(비밀만) | **A.** 개발·시연은 한 PC이고, 망 시연은 필요할 때 별도로 결정한다 |
| L3 | 시도 제한과 세션 시간 | A 분당 10회, 유휴 30분·절대 8시간. B 제한 없음 | **A** |
| L4 | 로그인 감사 | A 서버 로그 한 줄만(`auth_audit` 불변). B `auth_audit`에 새 kind(DDL 변경) | **A.** B는 영구 구조 변경이라 ADR과 별도 승인이 필요하다 |
| L5 | 개발 사용자 준비 | A 기존 `wms_bootstrap`·`UserAdmin`만 쓰고 README 절차를 적는다. B 시드 rake 작업을 만든다 | **A.** 권한 부여는 기존 승인 경로로 한다. 시험은 시험 코드가 사용자를 만든다 |

## 6. 이 메모가 승인해 주지 않는 것

(L1~L5 승인은 이 메모의 설계 방향이다. 구현 착수는 별도 요청으로 한다.)

운영 로그인, 운영 verifier(AUTH-05), 새 DDL·kind, 쓰기 화면, 망 노출. 승인 결과는 ADR-DEV-023에 덧붙였고 시험 L01~L11은 시험표에 반영했다. 구현 전에는 `app/wms`에 로그인 코드를 쓰지 않는다.
