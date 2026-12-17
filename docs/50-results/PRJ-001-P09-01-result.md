---
project: PRJ-001
id: P09-01-result
status: generated
date: 2026-12-17
database: SQLite
---
# PRJ-001-P09-01 · Rails 8 앱 골격과 반입확정 API 결과

[작업서](../40-tasks/PRJ-001-P09-01.md) · [P09 규칙 E1~E5](../40-tasks/PRJ-001-P09.md) · [앱](../../app/wms) · 브랜치 `p09/rails-skeleton-receipt-api`

**Rails 8.0.2 앱(`app/wms`)과 `POST /api/v1/receipts` 1개를 만들었다. `ruby bin/check.rb` 9단계가 모두 통과했다(기존 8단계 + `rails` 46건, 검증 183개).** 독립 검토에서 나온 지적을 반영한 뒤의 결과다. SQLite 기능 확인만 했다. PostgreSQL 잠금·동시성, 실제 인증·역할 검사, 화면은 미검증이거나 범위 밖이다.

## 실행 환경과 명령

|항목|값|
|---|---|
|OS / Ruby|Windows 11, Ruby 3.4.8 (x64-mingw-ucrt)|
|Rails / Active Record / sqlite3 gem|8.0.2 / 8.0.2 / 2.10.2|
|공유 gem 버전|엔진 `Gemfile.lock`과 앱이 공통으로 쓰는 gem 18개가 모두 같은 버전(`bigdecimal` 3.1.5 포함). 앱 `Gemfile`에서 9개를 고정했고 `minitest`도 5.25.5로 맞췄다|
|SQLite 라이브러리|3.54.1|
|엔진 변경|없음 (`app/prj001` 파일을 고치지 않음)|

```powershell
cd app/prj001 ; ruby bin/check.rb
```

|단계|결과|
|---|---|
|ex007|PASS, 28 tables / 78 rows|
|invariants|PASS, EX-007 STEP 00~20|
|a7|PASS, 115 runs, 1294 assertions|
|precision|PASS, 5 runs, 184 assertions|
|reservation|PASS, 7 runs, 62 assertions|
|daily|PASS, 9 runs, 35 assertions|
|recheck|PASS, 7 runs, 83 assertions|
|p06|PASS, 8 runs, 317 assertions|
|**rails**|**PASS, 46 runs, 183 assertions, 0 failures, 0 errors**|

`ruby bin/rails test`는 시드 3212, 77, 2026과 무작위 시드에서 같은 46건·183개로 통과했다. 시험은 시험마다 새 SQLite 파일을 만든다(`tmp/test_dbs`, E2).

## 시험별 기대값과 실제값

기대값은 반입확정 규칙에서 손으로 정했다(엔진 출력을 되읽지 않음). 도착 40, 확정 30 기준이다.

|ID|확인|기대|실제|
|---|---|---|---|
|T01|정상 반입확정|200, 명령·전표·상세·사건·원장 각 1행, 보유 30, 원장 +30, 인수 이동 30|일치|
|T02|같은 요청 재전송|같은 응답, 전체 테이블 동일|일치|
|T03|같은 키·수량 31|409 `REQUEST_CONFLICT`, 무변경|일치|
|T04|서버 소유 필드 4종과 `lines[].authorize`|400 `UNKNOWN_PARAM`, 엔진 호출 없음|일치(호출되면 시험이 실패하도록 대체)|
|T04|서버 업무일 2026-12-16, 요청 업무일 2026-12-15|422 `PERIOD_MISMATCH`, 무변경|일치|
|T05|정상 커밋 / 바깥 트랜잭션|200 / `OUTER_TRANSACTION`|일치|
|T06|합격 40에 50 확정|422 `PASS_LIMIT`, `line_no` 1, 무변경|일치|
|T07|없는 도착 상세|404 `NOT_FOUND`, `line_no` 1, 무변경|일치|
|T08|허용 외 창고·화주 / 허용 목록 없음|403 `DENIED`, 무변경|일치|
|T09|실제 SQLite 락 (다른 연결이 `BEGIN IMMEDIATE`), 제한 시간 30ms|503 `BUSY`, 무변경, 락 해제 뒤 같은 키 200|일치|
|T09|대체 시험: BUSY 2회 뒤 성공 / 계속 BUSY / 업무 오류|호출 3회 / 3회 후 중단 / 1회|일치|
|T10|호출 뒤 `v_invariant_errors`, `v_restriction_errors`, `v_inbound_errors`, `v_ship_errors`|모두 0행|일치|
|T11|토큰 없음·틀림 / 미설정|401 / 503, 엔진 호출 없음|일치|
|입력 형태|깨진 JSON, 배열 본문, 필드 누락, 소수 4자리|400 `BAD_JSON` / `BAD_JSON` / `FIELDS` / `PRECISION`+`line_no`|일치|
|다중 줄|2줄 전표(30+25), 줄 2가 합격량 초과(26>25)|200 보유 55, 전표 1·상세 2 / 422 `PASS_LIMIT` `line_no` 2, 줄 1도 무변경|일치|
|누적 한도|합격 40 중 30 확정 뒤 11 / 10 추가|422 `PASS_LIMIT` / 200, 보유 40|일치|
|source_id 중복|같은 `source_id`, 다른 `request_key`(같은 내용 / 다른 내용)|409 `DUPLICATE_EVENT` / 409 `EVENT_CONFLICT`, 무변경|일치|
|줄 수|101줄, 0줄|400 `LINES`|일치|
|업무일|미래 `effective_date`, 마감된 기간의 새 전표, 마감 뒤 이전 요청 재전송|422 `PERIOD_MISMATCH` / 422 `CLOSED` + 무변경 / 200 같은 응답|일치|
|업무일 출처|기본 제공자의 경계: Seoul 23:59(15일), 00:00 이후(16일). 입력의 `business_day`를 게이트웨이가 무시하는지|`2026-12-15`, `2026-12-16` / 서버 값 유지|일치(변이로 시험이 실패함을 확인)|
|요청 경계|1MB 초과 본문, 토큰이 짧음(16자 미만), 잘못된 UTF-8|413 `PAYLOAD_TOO_LARGE`(엔진 호출 없음) / 503 `AUTH_NOT_CONFIGURED` / 400(Rails 기본 HTML, 무변경)|일치|
|오류 변환|엔진 내부 정합성 코드 10개, `receipt_document.rb`의 모든 사유 코드|500 `ENGINE_INVARIANT` / 전부 매핑됨|일치|

## E5: SQLite 설정 기록

Rails 8.0.2 SQLite 어댑터가 실제로 쓰는 값이다. `database.yml`에는 `timeout`과 `default_transaction_mode`를 명시했다.

|항목|값|출처|
|---|---|---|
|`journal_mode`|`wal`|어댑터 기본 PRAGMA(`DEFAULT_PRAGMAS`)|
|`synchronous`|1 (NORMAL)|어댑터 기본|
|`foreign_keys`|1 (ON)|어댑터 기본|
|`mmap_size` / `journal_size_limit` / `cache_size`|134217728 / 67108864 / 2000|어댑터 기본|
|busy 대기|`timeout: 5000` ms. 어댑터가 자체 busy handler를 쓰므로 `PRAGMA busy_timeout`은 0으로 읽힌다|`database.yml`|
|트랜잭션 시작|`BEGIN IMMEDIATE` (`default_transaction_mode: immediate`)|`database.yml`과 어댑터 기본. 시험 `transactions start with BEGIN IMMEDIATE`가 동작으로 확인|
|풀 크기|5|`database.yml`|

쓰기 경합이 계속되면 한 요청이 최대 약 15초(시도당 5초 대기 × 3회 + 재시도 간격 0.15초) 서버 스레드를 잡는다. 쓰기는 한 번에 하나라는 SQLite의 제약을 전제로 한다. 위 값은 시연·기능 확인 조건을 기록한 것이며 **동시성·성능 통과를 뜻하지 않는다**(P07·P08, PostgreSQL).

## Active Record 설정 차이와 조치

`load_defaults 8.0`은 Active Record 기본값을 바꾼다. 엔진은 순수 Active Record 8.0.2에서 검증됐으므로 같은 프로세스에서 실행하는 이 앱에서 값을 비교했다. 처음에는 `arrival.arrived_at NOT NULL` 오류로 시험이 깨졌다(`partial_inserts=false`가 `DEFAULT current_timestamp` 컬럼에 NULL을 넣음).

|설정|엔진(순수 AR)|Rails 기본|조치|
|---|---|---|---|
|`partial_inserts`|true|false|**true로 복원** (위 오류의 원인)|
|`belongs_to_required_by_default`|nil|true|false로 복원|
|`belongs_to_required_validates_foreign_key`|true|false|true로 복원|
|`has_many_inversing`, `automatic_scope_inversing`|false|true|false로 복원|
|`before_committed_on_all_records`|false|true|false로 복원|
|`run_after_transaction_callbacks_in_order_defined`|false|true|false로 복원|
|`run_commit_callbacks_on_first_saved_instances_in_transaction`|true|false|true로 복원|
|`raise_on_assign_to_attr_readonly`|false|true|false로 복원|
|`time_zone_aware_attributes`|false|true|false로 복원|
|`sqlite3_adapter_strict_strings_by_default`|false|true|false로 복원|
|`cache_versioning`, `collection_cache_versioning`, `generate_secure_token_on`, `default_column_serializer`, `validate_migration_timestamps`|-|-|엔진이 쓰지 않아 Rails 값 유지 (`serialize`, `has_secure_token`, 캐시 키 사용 0건)|

값은 `test/lib/wms/sqlite_settings_test.rb`가 고정한다. `load_defaults`를 올리면 이 시험이 먼저 깨진다.

## 변경 파일

- 추가: `app/wms/**` (Rails 골격, `lib/wms/*` 6개, `Api::BaseController`, `Api::V1::ReceiptsController`, 시험 7개 파일), `docs/40-tasks/PRJ-001-P09-01.md`, 이 문서.
- 수정: `harness.yml`(`rails` 시험 묶음 등록), 작업 일지, 진행 현황.
- 엔진 소스, `app/prj001/db/*.sql`, `approved.json`, CI 워크플로는 바꾸지 않았다. CI는 `harness.yml`을 읽어 Gemfile을 설치하므로 워크플로 수정이 필요 없었다.

## 계획과 달라진 점

- 성공 응답은 첫 요청과 재전송 모두 200이다. 계획의 201은 엔진이 재생 여부를 알려 주지 않아 구분할 수 없어 쓰지 않았다.
- `~> 8.0.2`로는 `8.0.5.2`가 설치돼 엔진의 8.0.2와 어긋났다. `8.0.2`로 정확히 고정했다.
- `load_defaults`가 바꾸는 Active Record 설정은 계획 단계에서 예상하지 못했다. 위 표대로 조치했다.
- 시험은 `test-writer` 서브에이전트가 아니라 직접 작성했다. 독립성은 아래 독립 검토로 보완했다.
- 독립 검토 뒤에 gem 고정, 오류 변환, 인증 최소 길이, 본문 크기 제한을 추가했다(아래).

## 독립 검토 (critical-reviewer 지침, 읽기 전용)

개발과 별개의 검토자가 커밋 `cc69118`(기준 `5566a56`)을 읽기 전용으로 검토했다. 엔진 변경 0, 트리거·DDL·`approved.json` 변경 0, 비밀 커밋 0, 검산·기대값 완화 없음, 검토자가 돌린 `bin/check.rb`와 `rails` 시험 통과를 확인했다. E1 우회(중복 JSON 키, 비Hash `lines`, 키 변형 등)는 찾지 못했다. Critical·High는 없었고 Medium 4건과 Low를 받았다.

|지적|등급|조치|
|---|---|---|
|1 엔진과 앱의 공유 gem 버전 불일치(`bigdecimal` 3.1.5 대 4.1.4 등 10개)|Medium|앱 `Gemfile`에서 엔진 lock과 같은 버전으로 고정. 공통 gem 18개가 모두 일치. 검토자가 앱 번들로 엔진 시험을 돌렸을 때도 통과했지만 고정으로 같은 조건을 보장|
|2 엔진 내부 정합성 코드 10개가 422로 노출됨|Medium|500 `ENGINE_INVARIANT`로 통일하고 `error` 로그. `receipt_document.rb`의 모든 사유가 매핑됐는지 보는 완전성 시험 추가|
|3 시험 공백(다중 줄 롤백, source_id 중복, 한도, 마감·미래일, 기본 업무일, 입력의 `business_day`)|Medium|위 표의 시험으로 추가. 변이로 `business_day` 시험이 실제로 실패함을 확인|
|4 결과 문서·일지가 커밋에 없음|Medium|이 문서와 함께 커밋|
|7 BUSY 판별과 최대 점유 시간|Low|`ActiveRecord::StatementTimeout`도 BUSY로 판별. 최대 점유 약 15초는 E5에 기록|
|9 토큰 길이·공백 검사 없음|Low|16자 미만이면 미설정(503)으로 처리|
|10 본문 크기 제한 없음, 잘못된 UTF-8|Low|1MB 초과 413 추가. 잘못된 UTF-8은 Rails가 컨트롤러 이전에 HTML 400으로 답하는 한계로 기록(상태 코드만 계약)|
|11 `bin/setup`의 `db:prepare`|Low|제거하고 `wms:db:setup_lab` 안내로 교체|
|8 시간대·타임스탬프|Low|저장은 UTC, 앱 시간대는 Seoul임을 시험으로 고정|

받아들이고 조치하지 않은 것:

- `request_key`가 로그에서 `[FILTERED]`가 된다(Rails 기본 `:_key` 필터). 제외하려면 필터 목록 전체를 바꿔야 해서 두었다. 문제 추적은 응답과 DB의 `command_receipt`로 한다.
- 허용 범위 밖 창고의 ID는 404와 403의 차이로 존재 여부가 드러난다. 토큰 1개짜리 자리표시라 영향이 작고 실제 인증 단계에서 다룬다.
- 503 `AUTH_NOT_CONFIGURED`가 설정 상태를 알린다. 인증 실패 횟수 제한과 `WWW-Authenticate` 헤더도 없다. 실제 인증 단계의 과제다.
- T09 실제 락 시험은 시도 횟수를 단언하지 않는다(대체 시험이 3회를 단언).
- 같은 `request_key`·`source_id`의 **동시** 요청은 검토자가 임시 사본에서 확인했다(같은 키 6스레드: 모두 같은 `receipt_id`, 행 1세트 / 같은 `source_id` 4스레드: 1건 성공, 나머지 `DUPLICATE_EVENT`). 이 저장소의 시험으로는 넣지 않았다(SQLite 스레드 시험은 불안정하고 PostgreSQL에서 다시 확인해야 함).
- CI(Ruby 3.3, 앱 번들 설치)는 첫 PR에서 확인해야 한다. 이 PC에서는 실행하지 못했다.

## 미검증과 남은 위험

- **PostgreSQL 잠금·동시성·성능은 미검증.** SQLite 통과는 운영 동시성 통과가 아니다.
- 인증은 환경변수 토큰 1개, 권한은 창고:화주 허용 목록이다. 실제 역할·증빙 검사 연결 전의 자리표시이며 실제 서비스 정책으로 쓰지 않는다.
- `WMS_ALLOWED_SCOPES`가 비면 모든 호출이 403이고 `WMS_API_TOKEN`이 비면 503이다(닫힌 기본값).
- 같은 `request_key`·`source_id`의 동시 요청은 이 저장소의 시험으로 검증하지 않았다(검토자의 임시 사본 실험만 있음, SQLite 쓰기 직렬화에 의존, PostgreSQL에서 재확인).
- 서버 업무일은 Seoul 달력일이다. 자정을 넘기는 야간 작업이나 POL-07 마감 시각과의 관계는 정하지 않았다. 자정을 넘긴 미전송 요청은 `effective_date` 불일치(422)로 거절된다.
- CI 실행(Ruby 3.3)은 미확인이다.
- 도착·검수를 만드는 API가 아직 없어서 개발 DB로 직접 호출해 보려면 엔진 문서 Action으로 데이터를 먼저 등록해야 한다(`prepare_receipt_basis` 참고).
- `config/credentials.yml.enc`는 골격이 만든 것으로, 키(`master.key`)는 커밋하지 않았고 이 단계에서는 쓰지 않는다.

## 다음 작업 1개

P09-02: 도착·검수 등록 API 1개로 개발 DB에서 반입 흐름(등록 → 도착 → 검수 → 확정)을 API만으로 재현.
