---
project: PRJ-001
id: P09-04-S2-login-result
status: implemented
date: 2026-12-20
---
# P09-04 2단계 결과 · 개발·시연 로그인

[설계 메모](../20-spec/PRJ-001-P09-04-DevLogin-Design.md)(L1~L5 승인) · [시험표 IN04-L](../40-tasks/PRJ-001-P09-04-tests.md). 브랜치 `p09-04-ui-stack`. 2단계의 첫 조각이며 조회 API·화면·AG Grid는 이 결과에 포함되지 않는다. 개발·시연 전용이며 운영 인증(AUTH-05)의 근거가 아니다.

## 구현

| 파일 | 내용 |
|---|---|
| [dev_login.rb](../../app/wms/lib/wms/dev_login.rb) | 부팅 검사(`validate!`), 루프백 판정(원본 소켓 주소), 비밀·사용자 확인(`urn:wms:dev`, 실패 응답 동일), 세션 값 시작·종료, 세션 → `Principal`(채널 `UI`, 유휴 30분·절대 8시간, 요청마다 `ACTIVE` 재확인) |
| [wms.rb](../../app/wms/config/initializers/wms.rb) | `WMS_DEV_LOGIN`, `WMS_DEV_LOGIN_SECRET`, 부팅 직후 검사 |
| [session_store.rb](../../app/wms/config/initializers/session_store.rb) | 쿠키 `HttpOnly`, `SameSite=Lax` |
| `app/controllers/ui/` | `BaseController`(꺼짐·비루프백 404, 세션 없으면 로그인으로), `SessionsController`(로그인·로그아웃, 분당 10회 제한), `HomeController`(`/ui`, 로그인한 사용자와 로그아웃 단추만) |
| 컴포넌트·뷰 | `LoginFormComponent`, `UserBarComponent`, 로그인·홈 뷰 |
| [routes.rb](../../app/wms/config/routes.rb) | `/ui/login`(GET·POST), `/ui/logout`, `/ui` 추가. API 라우트 불변 |

엔진, `app/prj001`, DDL, `harness.yml`, CI, API 인증 경로는 바뀌지 않았다(diff 없음). 로그인·로그아웃은 `auth_audit`와 모든 표를 바꾸지 않는다(L4).

## 시험 결과 (2026-12-20, Windows, SQLite)

| ID | 결과 | 비고 |
|---|---|---|
| L01 | 통과 | 쿠키·본문에 비밀과 사용자 이름 원문 없음 |
| L02 | 통과 | 틀린 비밀·없는 사용자·DISABLED·빈 비밀이 같은 상태·같은 본문(422), 세션 없음 |
| L03 | 통과 | 다른 발급자 사용자는 올바른 비밀로도 거절 |
| L04 | 통과 | 로그인 뒤 DISABLED 처리하면 다음 요청이 로그인으로 이동 |
| L05 | 통과 | 시계 주입: 29분 유지·31분 만료, 25분 간격 활동도 8시간 초과 시 만료 |
| L06 | 통과 | 로그인 전후 세션 id가 다름 |
| L07 | 통과 | `10.0.0.5` 404, `X-Forwarded-For: 127.0.0.1`로도 우회 불가, `::1` 허용 |
| L08 | 통과 | 10회 실패 뒤 11번째는 올바른 비밀이어도 429 |
| L09 | 통과 | 켜짐+legacy, 켜짐+비밀 15자·공백·nil 모두 부팅 거부, 꺼짐은 항상 통과 |
| L10 | 통과 | 로그인·로그아웃·실패 전후 전체 표 스냅샷 동일 |
| L11 | **일부** | `Principal` 채널 `UI`와 발급자는 통과. 거절 감사 행의 `UI` 채널은 거절 경로(`Wms::ReadRefusal`)가 생기는 조회 구현에서 확인한다 |
| U02·U03·U04·U08 | 통과 | 미로그인 → 로그인 이동·JSON 아님, 꺼짐 404, production 거부, CSRF 토큰 필요·쿠키 속성 |

되돌림 확인(시험이 실제로 잡는지): ACTIVE 재확인 제거 → L04 실패, 발급자 조건 제거 → L03 실패, 루프백 확인 제거 → L07 실패, `reset_session` 제거 → L06 실패, 제한 상향 → L08 실패, 유휴 검사 제거 → L05 실패. 복원 뒤 전부 통과.

전체: `app/wms` `bin/rails test` 233 → 257건·6364단언 통과(신규 24건), `app/prj001` `ruby bin/check.rb` CHECK PASS(15단계), PostgreSQL `pg_rails` 20건 통과.

## 한계·미검증

- 브라우저 실제 조작(Turbo 폼 제출, 화면 모양)은 시험하지 않았다. 요청 수준의 통합 시험이다.
- 시도 제한 저장소는 프로세스 메모리다. 서버를 다시 시작하면 초기화되고 여러 프로세스 사이에 공유되지 않는다(개발·시연 전제).
- 로그인 비밀은 서버 설정 하나를 모두가 공유한다(L1-A). 사용자별 인증이 아니다.
- 사용자는 기존 `bin/wms_bootstrap --issuer urn:wms:dev ...`와 `UserAdmin`으로 만든다(L5-A). 새 도구 없음.
- 조회 API 3개, 화면 3개, AG Grid, 거절 감사(`ReadRefusal`)는 다음 조각이다.
