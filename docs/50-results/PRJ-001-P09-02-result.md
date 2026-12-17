---
id: PRJ-001-P09-02-result
status: implemented
date: 2026-12-17
database: SQLite
---
# P09-02 반입 업무 API 구현 결과

[작업서](../40-tasks/PRJ-001-P09-02.md) · [인수 시험표](../40-tasks/PRJ-001-P09-02-tests.md) · [API 계약(draft)](../20-spec/PRJ-001-P09-02-API.md) · [설계 검증 기록](PRJ-001-P09-02-design.md) · 브랜치 `p09-02` (main에 병합하지 않음, 독립 검토 뒤 사용자가 결정)

## 1. 요약

`POST /api/v1/inbound-orders`(INBOUND_REGISTER), `/arrivals`(ARRIVAL_REGISTER), `/inbound-inspections`(INSPECTION_REGISTER), `/custody-returns`(CUSTODY_RETURN) 4개를 추가했다. 명령명은 경로별로 서버가 고정하며 동적 경로·임의 Action은 없다. 기존 `/api/v1/receipts`의 요청·응답 계약, 엔진(`app/prj001`), DDL, 트리거, 승인 YAML·해시, CI, `harness.yml`, 기존 시험 기대값은 바꾸지 않았다. 시험표 IN02-01~14를 구현했고 모두 통과했다. SQLite 기능 확인이며 PostgreSQL 잠금·동시성은 판정하지 않았다.

|항목|값|
|---|---|
|기준 SHA|`50eeaf7`(main, PR 16 병합 뒤). 작업서의 설계 기준은 `5e5ce88`|
|구현 완료 SHA|`3f18c6f`(코드·시험). 이 결과서와 문서 갱신은 그 뒤 커밋이다. 브랜치 끝은 `git log p09-02`로 확인|
|환경|Windows 11, Ruby 3.4.8, Rails/Active Record 8.0.2, sqlite3 gem 2.10.2. 설계 기록의 환경(Ruby 3.3.14)과 다르다|

## 2. 설계 기준 5e5ce88과 현재 main의 차이

작업서는 5e5ce88 기준으로 쓰였다. 이후 AUTH-04(PR 14·16)가 `app/wms`와 엔진 일부를 바꿨고, 아래 차이를 반영해 구현했다. `git diff --stat 5e5ce88 50eeaf7`는 `app/wms`의 인증·감사·시험 파일 다수와 엔진 `lib` 8개 파일의 변경을 보인다.

|영역|5e5ce88 (작업서·계약 기준)|현재 main|구현에서의 처리|
|---|---|---|---|
|엔진 `documents.rb`|`authorize.call`만 호출|`ExecutionPolicy.wrap`으로 훅 5개(`call`, `begin_attempt!`, `authorize_replay!`, `record_success!`, `record_replay!`)를 부른다. 재현은 새 트랜잭션에서 `replay_after_conflict`|엔진 변경 없이 활용. 훅 호출과 `auth_audit.doc_request_id` 연결을 시험으로 확인(6절)|
|인증|공용 토큰만|`WMS_AUTH_MODE` legacy/user. user는 `Wms::Authenticator`, `Principal`|컨트롤러가 `principal`을 게이트웨이에 넘긴다(수신 컨트롤러와 동일)|
|`EngineGateway`|`authorize: AccessPolicy.authorizer` 고정|요청·시도마다 새 `ExecutionPolicy`(E6), BUSY 재시도도 새 객체, 시도 단위 거절·업무 거절·장애 분류(D18~D19)|새 진입점 4개가 같은 `execute`를 쓴다. 정책 객체 생성 경로는 그대로|
|`ErrorMapper`|SOURCE_CONFLICT 없음|user 모드 SOURCE_CONFLICT, `system_code?`, L3의 `RecordNotFound` 업무 거절|새 사유 코드 추가 외에 기존 동작은 그대로. `RecordNotUnique` 분기 추가|
|역할 표|—|`roles.rb`에 INBOUND(예정·도착·검수), RETURNER(반송)이 이미 있음|표와 `POLICY_VERSION` 산식 변경 없음(시험으로 고정)|
|시험 기준|Rails 46건|Rails 140건 1012단언(기준선, 이번 작업 전 `bin/rails test`)|기존 시험 변경 없음|
|환경|Ruby 3.3.14|Ruby 3.4.8|결과에 환경을 적음. CI(Ruby 3.3)는 PR 17에서 통과(5절)|

## 3. 변경 파일

- 라우트·컨트롤러: `app/wms/config/routes.rb`, `app/controllers/api/v1/documents_controller.rb`(공통), `inbound_orders_controller.rb`, `arrivals_controller.rb`, `inbound_inspections_controller.rb`, `custody_returns_controller.rb`(각각 허용 필드·게이트웨이 메서드 상수만 정의). `ReceiptsController`와 `Api::BaseController`는 수정하지 않았다.
- 권한·게이트웨이·오류: `lib/wms/access_policy.rb`(legacy 허용 코드 4개 명시), `lib/wms/engine_gateway.rb`(진입점 4개, PLAN_REQUIRED 선검사, DOCUMENT_CONFLICT 업무 거절 분류), `lib/wms/error_mapper.rb`(새 사유와 `RecordNotUnique`).
- 시험(신규 4개): `test/support/inbound_support.rb`, `test/integration/api/v1/inbound_documents_test.rb`(legacy, 15건), `inbound_documents_auth_test.rb`(user, 9건), `test/lib/wms/inbound_documents_lib_test.rb`(6건).
- 문서: 이 결과서, API 계약(draft)의 차이·user 모드 절, `app/wms/README.md`, Wiki 5개 페이지와 `log.md`, 작업 일지, Prototype-Progress.

## 4. 구현 내용

- **컨트롤러(E1·E2·E3)**: `BaseController`의 인증, 1 MiB 선언 길이 제한, JSON 객체 파싱을 그대로 쓴다. 경로별 허용 필드 밖(서버 전용 `authorize`·`business_day`·`approval`·`partial_policy` 등과 도착·검수·반송의 `effective_date`)은 엔진 호출 전에 400 `UNKNOWN_PARAM`이다. 값 검증은 엔진이 한다. 컨트롤러·게이트웨이는 `transaction`을 열지 않는다(시험이 소스를 검사).
- **legacy**: `AccessPolicy::ALLOWED_CODES`에 4개를 명시했다. 창고·화주 검사(`WMS_ALLOWED_SCOPES`)는 그대로다.
- **user**: 게이트웨이가 요청(시도)마다 `Wms::ExecutionPolicy`를 만들어 `authorize:`로 넘긴다. Proc은 넘기지 않는다. INBOUND와 RETURNER 역할 매핑은 이미 `roles.rb`에 있어 표를 고치지 않았다.
- **오류 분류(E4)**: PLAN_REQUIRED, DOCK, LOT, PRODUCT_MISMATCH, PLAN_LIMIT, INSPECTION_LIMIT, FAIL_LIMIT은 422, SCOPE는 403, LINE_FIELDS·DOC_NO는 400으로 등록했다. 엔진의 설정·정합성 사유(`RETURN_BALANCE`, `PROFILE`, `DOCUMENT`, `TYPE`, `HEADER`, `WRITE_CONTRACT`, `UNKNOWN_CODE`, `UNAPPROVED`, `ACTION`)는 500 `ENGINE_INVARIANT`(이름 비공개)와 시스템 장애로 둔다. `RecordNotUnique`는 예정(창고·화주·번호), 도착(창고·번호), 활성 검수 차수, 검수 (도착 상세·차수·개정)만 409 `DOCUMENT_CONFLICT`이고 나머지는 500 `DB_ERROR`다. 줄 번호는 엔진이 알려 줄 때만 쓰며 문서 경로 오류에는 `line_no`가 없다.
- **사용자 확인 후 구현(계약의 제안 사항)**: PLAN_REQUIRED 거절, DOCUMENT_CONFLICT 409, SCOPE 403은 API 계약의 제안대로 구현했다. 모두 **사용자 확인 후 구현**한 항목이며 확인 결과에 따라 바뀔 수 있다. 계약 상태는 draft로 두었다.
- **PLAN_REQUIRED의 위치**: 엔진은 예정 연결 null 도착을 허용한다(변경하지 않음). API는 엔진 호출 직전 게이트웨이에서 `inbound_line_id`가 null인 줄이 있으면 거절한다. 권한 없는 호출자는 이 검사를 통과하지 못하고 엔진이 DENIED를 기록하도록, 정책의 `call`이 통과를 확인한 호출자에게만 PLAN_REQUIRED를 답한다. 값이 잘못된 요청의 우선순위는 엔진의 검증 순서와 다를 수 있다(null이 있으면 PLAN_REQUIRED가 먼저).
- **감사·거절(D18~D21)**: 엔진 문서 경로는 훅 5개를 모두 부르고, 성공은 `COMMAND_COMMITTED`, 재현은 `REPLAY_ALLOWED`로 `doc_request_id`에 연결된다(`command_id`는 null). 권한 거절만 DENIED 1행이며 PLAN_LIMIT·SCOPE·DOCUMENT_CONFLICT·PLAN_REQUIRED·NOT_FOUND는 `wms.business_rejection`, 주입한 DB 오류는 `wms.system_fault`로만 남는다.

## 5. 실행 명령과 결과

|명령|결과|
|---|---|
|`python3 tools/inbound.py check` (작업 전)|PASS 11 sources / 8 entities / ERD matches|
|`cd app/wms && ruby bin/rails test` (작업 전)|140 runs, 1012 assertions, 0 failures|
|`cd app/wms && ruby bin/rails test` (작업 후)|**170 runs, 1701 assertions, 0 failures, 0 errors, 0 skips**. 신규 30건 680단언. 나머지 +9단언은 기존 `error_mapper_test`가 `INTERNAL` 목록을 순회해 새 사유 9개를 세기 때문이다. 기존 기대값은 변경 없음|
|신규 3개 파일만|legacy 15건 432단언, user 9건 141단언, lib 6건 107단언 (합 30건 680단언)|
|`cd app/prj001 && PRJ001_HOOK_TESTS=0 ruby bin/check.rb`|**CHECK PASS 10단계**: ex007 28표 78행, invariants, a7 150건 2139단언, precision 5건 184, reservation 7건 62, daily 9건 35, recheck 7건 83, p06 16건 404, rails 170건 1701, auth 13건 99|
|`python3 tools/inbound.py check` (작업 후)|PASS 11 sources / 8 entities / ERD matches|
|`python3 tools/schema_erd.py --check`|ERD up to date|
|GitHub Actions `bin/check.rb (SQLite)` · [PR 17](https://github.com/smg10djr/PRJ-001/pull/17), 커밋 `90d2ad7`|**성공**(Ruby 3.3, [실행 기록](https://github.com/smg10djr/PRJ-001/actions/runs/50084632619)). 이 결과서를 갱신하는 커밋의 CI는 별도 실행이다|

시험 하나를 바꾼 변이 검사: `plan_required!` 호출을 지우면 시험 2건이 실패했고, 복원 뒤 통과했다.

## 6. 시험 ID별 기대값과 실제값

기대값은 반입 규칙에서 손으로 정했다. 성공 경로의 업무 행은 모두 API로 만들었고, 직접 넣은 것은 기준정보(공급처·화주 2~4, 상품 2, LOT 2, 열린 미래일 기간)뿐이다. 거절 시험은 거절 직전·직후의 전 테이블 행을 비교한다(user 모드는 감사 표 제외).

|ID|파일 · 시험|기대|실제|
|---|---|---|---|
|IN02-01|legacy 시험 1|5호출 모두 200, 도크 미인수 0, 확정 보유 90, 가용 0, 사건·원장 각 1, 반송 수불 없음|일치|
|IN02-02|legacy|도착 40+60 누적 100, 검수 30+30 누적 60, 추가 0.001은 PLAN_LIMIT, INSPECTION_LIMIT(422)|일치|
|IN02-03|legacy|한 예정의 두 도착 상세 30·40을 한 전표로 확정: 명령·전표 1, 상세·사건·원장 2, 인수 70. 예정 혼합은 MIXED_PLAN, 무변경|일치|
|IN02-04|legacy|없는 상품 404 NOT_FOUND, 도크 부적격 DOCK, 상품 불일치 PRODUCT_MISMATCH, 다른 상품 LOT, 연결 null PLAN_REQUIRED(422). 두 번째 줄 실패 시 첫 줄과 헤더도 없음|일치(문서 표 행 수로도 확인)|
|IN02-05|legacy|예정번호·도착번호·활성 검수 차수 중복은 409 DOCUMENT_CONFLICT. 다른 화주의 같은 번호, 다른 차수는 200|일치|
|IN02-06|legacy|검수 0+0 INSPECTION_LIMIT, 인수 60+30 후 0.001 PASS_LIMIT, 다른 도착의 검수 ID BASIS, 인수 90 보존|일치|
|IN02-07|legacy|반송 4+6은 RETURN 2행 합 10, 재고·원장·사건 0. 4 반송 뒤 6.001은 FAIL_LIMIT, 잔여 6 유지(그 뒤 6 성공)|일치|
|IN02-08|legacy|5단계 모두 같은 키 재전송은 첫 응답·행 무변경, 같은 키 다른 내용은 409 REQUEST_CONFLICT. 새 키·같은 source_id는 DUPLICATE_EVENT|일치|
|IN02-09|legacy|두 번째 줄 한도 위반과 두 번째 이력 삽입 직후 주입한 DB 오류 모두 전표 전체 롤백. 원인 제거 뒤 같은 키가 한 번만 성공. 트리거 없음|일치. 확정 쪽의 원장 삽입 직후 주입은 새로 만들지 않았다(미실행, 7절)|
|IN02-10|legacy 시험 + auth 시험 9건 중 8건|아래 7행|일치|
|IN02-11|legacy, lib|BAD_JSON, UNKNOWN_PARAM(서버 전용·미등록 키 8종, 줄 키), FIELDS, LINE_FIELDS, LINES(0·101), PRECISION(소수 4자리·음수·부동소수·지수), QTY, 413은 400대 오류와 무변경. 1·100줄과 "0.001" 성공. 경로 4개와 동적 경로 없음|일치|
|IN02-12|legacy|CLOSING·CLOSED 신규 4종 422 CLOSED, 마감 전 성공 재전송은 같은 응답, 열린 미래일 예정 200, 미래일 확정 PERIOD_MISMATCH, 기간 없는 날 PERIOD_MISSING|일치|
|IN02-13|legacy 2건|실제 두 연결 시험과 대체 시험은 8절에 구분|일치|
|IN02-14|legacy, 전체 묶음|검산 뷰 4개 0행, `PRAGMA foreign_key_check` 0행, 외부 트랜잭션은 `OUTER_TRANSACTION`, 컨트롤러·게이트웨이에 `transaction` 없음, 수신 컨트롤러 계약 불변, 기존 시험 전부 통과|일치|

IN02-10 세부(legacy): 인증 없음·오류 401, 설정 누락 503, 허용 외 화주 4경로 403 DENIED·무변경, 다른 쌍 참조는 도착·검수·반송 모두 403 SCOPE, 허용 범위를 철회한 뒤 같은 키는 `{"error":{"code":"DENIED"}}`뿐이며 저장 결과가 없다.
IN02-10 세부(user): 역할 없음·다른 역할·다른 쌍·타인 실행자에 대해 4경로와 8경우에서 403, DENIED 정확히 1행씩(NO_GRANT), 업무 행 0. 권한 철회 뒤 같은 키 재전송은 403, DENIED +1, 저장 결과 없음. 같은 쌍·같은 역할의 타인이 최초 실행자의 키를 보내면 본문이 같든 다르든 403, DENIED(NOT_OWNER) 행 증가, REPLAY_ALLOWED 0. 업무 실패·장애는 DENIED 0이다. 성공은 `COMMAND_COMMITTED` 4행이 각각 `doc_request_id`에 연결되고(`command_id` null), 재현은 `REPLAY_ALLOWED` 1행, `v_auth_errors`는 0행이다. 5개 훅이 모두 호출되고 요청마다 새 정책 객체이며 BUSY 재시도도 3회 새 객체다.

## 7. 미실행·제외·한계

- PostgreSQL, 실제 인증기관, 운영 알림 채널은 범위 밖이라 실행하지 않았다. `DOCUMENT_CONFLICT` 분류는 SQLite의 제약 오류 문구에 의존한다. PostgreSQL 전환(P07) 때 제약명 기준으로 다시 확인해야 한다.
- 확정(`receipts`) 쪽의 "원장 삽입 직후" 예외 주입 시험은 새로 만들지 않았다. 기존 P09-01 시험(두 번째 줄 PASS_LIMIT 롤백)과 이번 문서 경로 주입으로 갈음한다.
- 문서 경로의 같은 키 **동시** 경합(두 연결이 동시에 같은 키로 쓰기)은 시험하지 않았다. F19는 영수증 경로만 시험했다. 대체: 엔진의 `replay_after_conflict`는 기존 코드이며 훅 5개 시험은 순차 호출이다.
- GitHub Actions(Ruby 3.3)는 이 PC에서 실행할 수 없어 PR 17에서 확인했고 통과했다(5절).
- 증빙 HTTP API, 적치, 출고, 실사, 미예정 도착 승인, 화면은 범위 밖이다.

## 8. IN02-13: 실제 두 연결 시험과 대체 시험

|구분|내용|판정 범위|
|---|---|---|
|실제 두 연결|두 번째 SQLite 연결이 `BEGIN IMMEDIATE`로 쓰기 잠금을 쥔 채 요청(제한 시간 30ms) → 503 `BUSY`, 전 테이블 무변경. 잠금 해제 뒤 같은 키로 200 한 건|실제 락 대기와 BUSY 응답. 두 쓰기가 동시에 경쟁하는 상황은 아니다|
|대체(스크립트)|엔진 호출을 가로채 BUSY 2회 뒤 성공: 호출 3회, 같은 `request_key`·업무일. 4회 연속 BUSY: 3회 시도 뒤 503, 무변경. 업무 거절(없는 참조)은 1회만 호출. user 모드에서는 시도마다 새 정책 객체 3개|재시도 횟수·입력 고정·분류. 실제 경합이 아니다|

최대 시도는 3회, 대기는 50ms, 100ms(`EngineGateway::MAX_ATTEMPTS`, 대기 시간은 시험에서 제거)다. SQLite 결과는 PostgreSQL 잠금을 판정하지 않는다.

## 9. 범위 밖에서 발견한 것(고치지 않음)

- 엔진의 문서 경로는 예정 연결 null을 허용하는데 API 계약은 PLAN_REQUIRED로 거절한다. 게이트웨이에서만 막았으므로 엔진을 직접 부르는 코드(예: 엔진 시험)는 영향이 없다. 미예정 도착 승인 절차가 정해지면 위치를 다시 정한다.
- 문서 경로 사유 코드에는 `line_no`가 없다. 계약과 일치하지만 사용자는 어느 줄이 틀렸는지 알 수 없다.
- 설계 기록의 엔진 환경(Ruby 3.3.14)과 현재 작업 환경(Ruby 3.4.8)이 다르다.
- `UserAdmin.revoke!`의 문자열 `grant_id`는 AUTH-04 후속에서 이미 보고된 범위 밖 항목이며 이번에도 고치지 않았다.

## 10. 사용자 확인이 필요한 제안

1. PLAN_REQUIRED 거절(예정 연결 null 도착을 API에서 막음)과 그 위치(게이트웨이)
2. DOCUMENT_CONFLICT 409(예정번호·도착번호·활성 검수 차수 중복)
3. SCOPE 403(다른 창고·화주 참조)

세 항목은 계약의 제안대로 구현했고 **사용자 확인 후 구현** 항목으로 표시한다. 확인되지 않으면 해당 분기만 되돌릴 수 있도록 각각 `error_mapper.rb`, `engine_gateway.rb`의 한 곳에 모았다. 이 결과는 승인 상태를 바꾸지 않는다.

## 11. Wiki 참조와 갱신

참조: [운영지침](../wiki/운영지침.md), [지식 지도](../wiki/index.md), [개발현황](../wiki/프로젝트관리/개발현황.md), [로드맵](../wiki/프로젝트관리/로드맵.md), [미결사항](../wiki/프로젝트관리/미결사항.md), [반입](../wiki/업무/반입.md), [권한관리](../wiki/업무/권한관리.md). 갱신: 반입, 권한관리, 개발현황(AUTH-04 행의 L1~L3 문구를 "PR 16에서 해결"로, P09-02 행을 구현 결과로), 로드맵, 미결사항, [변경 기록](../wiki/log.md)(끝에 1건). 새 페이지와 지도 링크 변경은 없다. 변경한 파일의 링크 대상 존재만 확인했고 Wiki 전체 점검은 하지 않았다.


## 12. 후속 수정 (PR 17 독립 검토 반영)

같은 브랜치 `p09-02`에서 PR 17에 커밋을 추가했다. 엔진(app/prj001)·DDL·트리거·승인 YAML·CI·harness.yml·roles.rb·기존 시험 기대값은 바꾸지 않았다.

### 12.1 지적별 처리

|지적|처리|내용|
|---|---|---|
|M1 (medium)|수정|`engine_gateway.rb`의 `plan_required!`가 `BeDocRequest`에 (WMS, request_key)가 이미 있으면 선검사를 건너뛰고 엔진의 재현 정책에 맡긴다. 키가 없을 때의 동작(권한 선확인 뒤 PLAN_REQUIRED)은 그대로다.|
|L4|수정(문서)|Wiki 개발현황·미결사항·로드맵·log.md의 "사용자 확인 대기"를 "사용자 확인 후 구현"(사용자 동의)으로 맞췄다.|
|L5|수정(시험)|`inbound_documents_test.rb`, `inbound_documents_auth_test.rb`의 항상 참인 `assert_not_equal stored, json`과 쓰이지 않게 된 `stored`를 지웠다. 바로 앞 단언이 본문을 `{"error":{"code":"DENIED"}}`로 고정하므로 약해지지 않는다.|
|L1|기록만|다른 화주 예정 상세 ID는 403 SCOPE, 없는 ID는 404라 존재가 드러남. Wiki 미결사항에 정책 질문으로 추가.|
|L2|기록만|`unique(warehouse_id, doc_no)`에 화주가 없어 다른 화주의 번호 사용이 409로 드러남. DDL 변경이라 별도 승인 필요. 미결사항에 추가.|
|L3|기록만|ErrorMapper의 전역 `"SCOPE" => 403`과 엔진 restrictions.rb:82, :93 내부 정합성 SCOPE. 해당 명령을 열 때 재검토. 미결사항에 추가.|

### 12.2 변경 파일

- app/wms/lib/wms/engine_gateway.rb
- app/wms/test/integration/api/v1/inbound_documents_auth_test.rb (시험 2건 추가, L5)
- app/wms/test/integration/api/v1/inbound_documents_test.rb (L5)
- docs/wiki/log.md, 프로젝트관리/개발현황·로드맵·미결사항, 이 결과서, 작업 일지

### 12.3 추가 시험

- (a) bob이 같은 키로 예정 연결 null을 보냄 → 403 DENIED, DENIED 행 1건(사유 NOT_OWNER, actor=bob), 업무 거절 로그 없음.
- (b) 최초 실행자 alice가 같은 키로 예정 연결 null을 보냄 → 409 REQUEST_CONFLICT, DENIED 0건, 업무 거절 로그 REQUEST_CONFLICT 1건.
- 두 시험 모두 `assert_rejected`로 업무 행이 바뀌지 않음도 확인한다.

### 12.4 시험 결과

- `app/wms`: `ruby bin/rails test` 172건, 1716단언, 실패·오류·건너뜀 0 (이전 170건 1701단언에서 시험 2건 추가, L5 단언 2개 제거).
- `app/prj001`: `PRJ001_HOOK_TESTS=0 ruby bin/check.rb` 10단계 통과(ex007, invariants, a7 150건 2139단언, precision, reservation, daily, recheck, p06, rails 172건 1716단언, auth 13건 99단언). SQLite만 확인했으며 PostgreSQL 잠금·동시성은 미검증이다.
- PR 17 GitHub Actions `bin/check.rb (SQLite)`: 커밋 616fcb9에서 통과(1분 35초, [실행](https://github.com/smg10djr/PRJ-001/actions/runs/50088946219/job/154429629978)). 이 CI도 SQLite만 확인한다.

### 12.5 변이 확인

`engine_gateway.rb`의 수정만 되돌리고(시험은 유지) `inbound_documents_auth_test.rb`를 실행했다. 11건 중 새 시험 2건만 실패했다: (a) "expected 403 DENIED, got 422 PLAN_REQUIRED", (b) "expected 409 REQUEST_CONFLICT, got 422 PLAN_REQUIRED". 수정을 복원하자 전체가 통과했다. 따라서 두 시험은 수정을 실제로 검증한다.

### 12.6 Wiki 참조와 갱신

참조: 운영지침, 지식 지도, 개발현황, 로드맵, 미결사항. 갱신: 개발현황·로드맵·미결사항·log.md. 새 페이지와 지도 링크 변경 없음.
