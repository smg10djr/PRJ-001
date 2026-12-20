---
project: PRJ-001
id: P09-04-S2-screens-result
status: implemented
date: 2026-12-21
---
# P09-04 2단계 결과 · 조회 화면 3개와 AG Grid

[API 계약 6절](../20-spec/PRJ-001-P09-04-API.md) · [시험표 IN04-U](../40-tasks/PRJ-001-P09-04-tests.md) · [ADR-DEV-023](../30-decisions/ADR-DEV-023-P09-04-Read-API-Screens.md). 브랜치 `p09-04-ui-stack`. 로그인([결과서](PRJ-001-P09-04-S2-login-result.md))과 조회 API([결과서](PRJ-001-P09-04-S2-api-result.md))의 뒤를 잇는다. 읽기 전용이며 엔진·DDL·`harness.yml`·CI는 바뀌지 않았다.

## 구현

| 화면 | 경로 | 권한(user 모드, 개발 로그인 사용자) | 읽는 객체 |
|---|---|---|---|
| S1 재고·가용량 | `GET /ui/stock` | `STOCK_READ`(VIEWER) | `Wms::StockQuery.slices`, `.availability`(상품을 넣었을 때) |
| S2 실사 증빙 | `GET /ui/count-evidences` | 증빙 역할 3개 또는 `AUDIT_READ` | `Wms::EvidenceListQuery` |
| S3 감사 이벤트 | `GET /ui/audit-events` | `AUDIT_READ` | `Wms::AuditQuery` |

- **JSON API와 같은 객체를 쓴다(Q7).** 쿼리 읽기를 `Wms::ReadParams`로, 권한·거절 감사를 `Wms::ReadAccess`로 옮겨 API 컨트롤러 4개(감사 조회 포함)와 화면 3개가 한 곳을 쓴다. 이 정리는 동작을 바꾸지 않았다(API 시험 270건 통과).
- 화면 흐름 `Ui::ReadScreen`: 처음(조건 없음) → 안내, 잘못된 입력 → 400과 고정 문구, 권한 없음 → 403과 거절 감사 1행(채널 `UI`), 결과 없음, 목록, 다음 쪽(조건 유지 + `before_id`), 서버 오류 → 500과 고정 문구(예외 문구·SQL 비노출). 빈 칸은 "입력 안 함"으로 본다.
- 컴포넌트: `ScreenStateComponent`, `QueryFormComponent`(라벨·필수 표시·`aria-describedby`), `ResultTableComponent`(캡션·`scope`·숫자 오른쪽 정렬), `PagerComponent`, `AvailabilityComponent`, 상단 `UserBarComponent`(화면 이동 링크).
- **AG Grid Community 37.0.0**(MIT, 단일 UMD 파일)을 `vendor/javascript/`에 넣고 S1에서만 `<script>`로 읽는다. `ag-grid` Stimulus 컨트롤러가 서버가 그린 `<table>`을 그리드로 바꾸고, 라이브러리가 없으면 표가 남는다. `connect`는 이미 그리드가 있으면 새로 만들지 않고 `disconnect`는 그리드를 파괴하고 표를 되돌린다. 수량 열은 문자열("12.500")을 숫자로 정렬·필터한다.
- S2·S3는 일반 표다(승인·취소 등 쓰기 단추 없음, S2는 표시 전용).

## 시험 결과 (2026-12-21, Windows, SQLite)

| ID | 결과 | 근거 |
|---|---|---|
| U01 | 통과 | S1·S2·S3의 처음·목록·다음 쪽·잘못된 입력(`ID`·`FIELDS`·`LIMIT`·`UNKNOWN_PARAM`·`STATUS`·`KIND`·`DATE`)·권한 없음·결과 없음, S1 서버 오류. 컴포넌트 단위 시험(상태·문구 전부) 포함 |
| U02·U05 | 통과 | 세션 없음, 공용 API 토큰, 일반 사용자 토큰 모두 로그인으로 이동, 본문에 데이터 없음 |
| U06 | 통과 | 같은 조건에서 화면 표와 JSON API가 같은 행(S1·S2·S3) |
| U07 | 통과 | 화면마다 폼은 조회(GET)와 로그아웃(POST) 둘뿐, 단추는 "조회"·"로그아웃"뿐 |
| U09 | 통과 | 5개 조건 × 3화면에서 `issuer`·`source_ref`·`urn:`·`Bearer`·비밀·토큰·`CNT`·증빙 참조 문자열 없음 |
| U10 | 통과(자동 확인 범위) | 모든 입력에 라벨, 표 캡션, `th scope`, 이름 있는 `nav`, `lang=ko`, 오류 문구와 입력 연결 |
| L11 나머지 | 통과 | S1·S2·S3 거절이 채널 `UI`의 DENIED 1행(동작 `STOCK_READ`·`EVIDENCE_LIST`·`AUDIT_READ`) |
| U03·U04·U08, L01~L10 | 로그인 결과서 참조 | 이전 조각에서 통과 |

건수: `app/wms` 296 → 324건·8395단언 통과(신규 28건: 화면 19, 컴포넌트 9), 실패 0. `app/prj001`의 `ruby bin/check.rb` 15단계 통과, PostgreSQL `pg_rails` 20건 통과(화면은 SQLite에서만 시험). 되돌림 확인: 권한 판정 우회(4건 실패), 빈 칸 제거 안 함, 다음 쪽 링크가 조건 상실, `th scope` 제거, 거절 감사 쓰기 제거 — 모두 대응 시험이 실패했다.

### 실제 브라우저 확인 (Playwright, Chromium, 로컬 서버 + 임시 DB)

시험 외에 서버를 띄우고 실제로 조작했다(임시 DB는 삭제, 서버는 PID로 종료).

- 로그인 → 메뉴 → S1: Turbo 이동으로 그리드가 한 개 생기고 3행·머리글 8개·가용량 0.000이 보인다. 표는 숨겨진다.
- 다음 쪽 이동 → 브라우저 뒤로·앞으로·뒤로를 반복해도 `.ag-root-wrapper`는 항상 1개(중복 인스턴스 없음), 행도 쪽에 맞다.
- 보유량 머리글 클릭으로 오름·내림 정렬이 동작한다.
- VIEWER로 S3 → 403 화면, 감사 이벤트(AUDITOR)에 그 거절이 채널 `UI` 행으로 보인다. 콘솔 오류는 `favicon.ico` 404 한 건뿐이다.
- 이 확인에서 **빌드된 CSS가 오래돼 일부 클래스가 빠진 것**을 발견했다(화면이 어긋남). `bin/rails tailwindcss:build`로 해결했고, 시험 준비(`test/support/ui_build.rb`)가 소스가 더 새로우면 다시 빌드하도록 고쳤다.

## 발견 사항 (이번 범위 밖, 수정하지 않음)

`Wms::Sql.insert`는 SQLite에서 `exec_update` 뒤에 `SELECT last_insert_rowid()`를 읽는데, Active Record 쿼리 캐시가 켜진 범위(예: `rails runner`)에서는 두 번째 이후 INSERT가 **첫 번째 INSERT의 id를 돌려준다**(`exec_update`가 캐시를 비우지 않아 같은 SQL이 캐시에서 나옴). `Wms::Bootstrap`이 `rails runner`에서 `granted_by<>user_id` 제약으로 실패하는 것으로 확인했다. 웹 요청과 시험에서는 반환 id를 쓰지 않아 지금은 영향이 없고 `bin/wms_bootstrap`은 영향을 받지 않는다. 반환 id를 쓰는 코드가 생기면 `conn.uncached { }`로 감싸야 한다. 사용자 결정이 필요한 별도 수정 항목이다.

## 한계·미검증

- 화면 시험은 요청 수준과 컴포넌트 수준이다. 브라우저 확인은 수동 1회이고 자동 브라우저 시험(system test)은 없다.
- AG Grid는 현재 쪽의 행만 정렬·필터한다(서버는 `before_id` 커서로 쪽을 나눈다). 전체 정렬이 필요하면 서버 정렬 설계가 따로 필요하다.
- 접근성은 자동으로 볼 수 있는 항목(라벨·캡션·`scope`·연결)만 확인했다. 스크린리더·키보드만으로의 조작은 사람이 확인하지 않았다(U10 나머지).
- 규모별 지연, PostgreSQL 계획, 동시 접속은 측정하지 않았다(조회 API 결과서와 같음).
- 화면에는 로그인한 개발 사용자 이름이 표시된다(설계 메모에서 승인한 범위). 운영 인증의 근거가 아니다.
