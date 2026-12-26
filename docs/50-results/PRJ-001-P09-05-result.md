---
project: PRJ-001
id: P09-05-result
status: implemented
date: 2026-12-26
baseline: 472745c (브랜치 p09-05-impl)
database: SQLite
---
# P09-05 · 적치·출고·보류 HTTP 쓰기 API 결과

[작업서](../40-tasks/PRJ-001-P09-05.md) · [API 계약](../20-spec/PRJ-001-P09-05-API.md) · [ADR-DEV-031](../30-decisions/ADR-DEV-031-P09-05-Write-API.md) · [시험표 IN05](../40-tasks/PRJ-001-P09-05-tests.md)

고정 POST 11개를 user 모드 전용으로 열었다. 성공 호출은 자동 시험(`TestVerifier`)으로만 확인했다. 실행 서버에는 검증기가 없어 호출할 수 없다. 엔진, DDL, 트리거, 역할 표, 승인 YAML, `harness.yml`, CI, `bin/check.rb`는 바꾸지 않았다.

## 구현

|구분|내용|
|---|---|
|경로|`/api/v1/` `putaway-tasks`, `putaways`, `outbound-orders`, `reservations`, `allocations`, `pick-tasks`, `picks`, `outbound-checks`, `shipments`, `stock-holds`, `hold-releases`|
|컨트롤러|`write_controller.rb`(user 모드 확인, 정수 상한, 줄 수 제한)와 경로별 컨트롤러 11개. 기존 `DocumentsController`는 바꾸지 않았다|
|오류 분류(Q5)|계약 7.1의 검산 코드 23개와 `DISPOSAL_LEG`(2026-12-26 추가 승인)를 500 `ENGINE_INVARIANT`, `STALE_TASK`·`STALE_HOLD`를 409로. 화면 응답도 같이 바뀐다. 검산과 차단 시점은 그대로다|
|가림(A안)|`hidden_target.rb`: `PICK_TASK_CREATE`의 지시번호 중복(409)도 다른 화주의 할당이면 404. 새 SQL 없음(기존 `CLAIM` 조회를 409일 때 1회 더 실행). SQL 수·읽기량은 측정하지 않았다|
|기존 시험|경로 목록 고정값만 갱신(S06: API 25→36, POST 12→23, IN02-11: 11개 추가). 다른 기대값은 바꾸지 않았다|

화면(계약 작성 때 게이트웨이를 1줄로 부르는 경로)은 코드를 바꾸지 않았고 가림이 게이트웨이에서 함께 적용된다.

## 번호 노출

### 처음 재현 (2026-12-26, 구현 전)

|ID|상황|다른 화주의 번호|없는 번호|처리|
|---|---|---|---|---|
|IN05-33|피킹지시 2줄, 1번 줄 `ASSIGNED_LIMIT`|422|404|API는 1줄 제한|
|IN05-34|적치지시 2줄, 1번 줄 `BASIS`|404|422|API는 1줄 제한|
|IN05-35|피킹지시 1줄, 이미 쓴 지시번호|409 `DOCUMENT_CONFLICT`|404|A안으로 404|

원인: `Documents#transact`는 참조 잠금 뒤 헤더를 만든다. 없는 할당 번호는 잠금에서 404가 되고, 다른 화주의 번호는 잠금을 지나 지시번호 유일 제약이 먼저 났다. 화면 경로도 수정 전에 409가 나는 것을 시험(IN05-38)으로 확인했다.

게이트웨이의 여러 줄 동작(IN05-33·34)은 바꾸지 않았다. 화면은 1줄만 보내고 API는 2줄을 400 `LINES`로 거절한다.

### 같은 유형이 다른 명령에 있는가

구현 때는 이미 쓴 전표·문서 번호 조합만 살펴 "외부 경로는 찾지 못했다"고 적었다. **이는 틀렸다.** 독립 검토(`051c9ee`, 조건부)가 큰 정수를 통한 경로를 찾았다(아래). 다음 표는 전표·문서 번호 조합에 한정한 확인이다.

|대상|확인 방법|결과|
|---|---|---|
|번호에서 창고·화주를 읽는 명령(`TARGETS`)|코드 판독, 기존 `hidden_target_test.rb`|권한 판정이 전표 번호 검사보다 앞선다|
|`SHIP_CONFIRM`, `PICK_SHORTAGE`, `PICK_TASK_CANCEL`, `CHECK_DISPOSE`(`check_id`), `RECEIPT_CONFIRM`(`inspection_id`), `ARRIVAL_REGISTER` + 쓴 전표·문서 번호|IN05-37|같음|
|`PUTAWAY_TASK_CREATE`, `OUTBOUND_CHECK`, `OUTBOUND_REGISTER`|IN05-35·36|같음|
|`SHORTAGE_COUNT`(`evidence_id`)|코드 판독|전표 번호 검사가 증빙 조회보다 앞서고 증빙 거절 사유는 이미 가려진다. 쓴 `source_id` 조합은 실행하지 않았다|

**이 명령의 API를 열 때 재확인 (2026-12-26 결정, 코드 수정 없음. 시험하지 않음, 코드 판독).** 게이트웨이에 `CHECK_DISPOSE`를 직접 부르면 `evidence_id`가 다른 화주의 증빙일 때와 없는 번호일 때 사유가 다를 수 있다. 지금은 외부에서 닿지 않는다: API 경로가 없고, 화면의 일반 처분은 `evidence_id`를 서버가 `check_id`로 정하며, 분실 처분은 저장된 증빙의 창고·화주로 먼저 가린다.

### 독립 검토에서 나온 큰 정수 노출 (High, 수정함)

`assigned_user_id`에 2^63을 보낸 수정 전 응답이다(`051c9ee`에서 재현).

|경로|없는 번호|다른 화주의 번호|자기 화주의 번호|
|---|---|---|---|
|`pick-tasks`|404 `NOT_FOUND`|`ActiveModel::RangeError`(500)|`ActiveModel::RangeError`(500)|
|`putaway-tasks`|500|500|500|

엔진의 번호 검사는 10^19 미만을 받고, DB가 담지 못하는 값은 참조 조회 뒤 헤더 저장에서 실패한다. `WriteController`가 머리·줄의 정수가 2^63-1을 넘으면 게이트웨이 호출 전에 400 `RANGE`로 거절하게 고쳤다. 지금은 세 경우의 본문이 같다. 엔진 소스는 바꾸지 않았고 `ErrorMapper`에서 `RangeError`만 바꾸는 방식은 400·404 구별이 남아 쓰지 않았다.

범위 밖: 기존 반입 API(P09-02, 반입확정)와 MCP 제안 경로에는 이 상한 검사가 없으며, 큰 정수의 응답은 확인하지 않았다.

## 시험 (시험 ID별)

|ID|기대|실제|
|---|---|---|
|IN05-01~04|11경로 200, 계약 키, 감사 `API`·호출자, 잔량 60·할당 50|같음. `reserved_qty` `"80.0"`, `short_qty` `"0.0"`|
|IN05-05|EX-007 STEP 01~20을 HTTP만으로, 28표 78행, `WORK_EVENT` 11, `STOCK_LEDGER` 14|같음(반입확정 `lines` 결과는 S5 시험처럼 1줄 형태로 펴서 비교)|
|IN05-10, 12~15|401·403·503, legacy 403, `DENIED`, 가림 404|같음|
|IN05-11|MCP 자격 403|기존 T12(경로 자동 수집)가 rails 단계에서 통과|
|IN05-16, 17|섞은 번호는 없는 번호와 같음, 서버 값은 400|같음. `product_id` 혼합은 게이트웨이 시험 IN05-36으로 확인|
|IN05-19|2^63 정수는 400 `RANGE`, 없는·다른 화주·자기 번호의 본문이 같음|같음. 수정 전에는 시험 2건 실패|
|IN05-18|오류 본문은 `code`·`line_no`·`params`만|거절 시험의 공통 확인으로 같음|
|IN05-20~26|입력·줄 수·날짜·업무 사유|같음. `shipments`의 대표 사유는 `PICKED_LIMIT`로 했다(그 상태에서는 `PASS_SHORTAGE`가 나지 않는다)|
|IN05-33~38|위 노출 절|같음|
|IN05-40~48|재현·충돌·마감·실패 주입·BUSY|같음. 마감 뒤 새 요청은 422 `CLOSED`. IN05-47은 검토 지적(Low)에 따라 주입 지점을 원장 기록 전에서 `record_success!` 뒤로 옮겼고, 500 뒤 원장·잔액·할당·사건·영수증·감사가 그대로다|
|IN05-50, 51|오류 분류, 원장 불일치 500·변화 0|같음|
|IN05-60, 61|경로 목록, `check.rb`|아래|

새 시험 파일: `write_api_test.rb`, `write_api_ex007_test.rb`(`test/integration/api/v1/`), `used_number_exposure_test.rb`, `ui/pick_task_exposure_screen_test.rb`, `test/lib/wms/multi_line_exposure_test.rb`, `test/support/outbound_chain.rb`.

### 되돌림 확인

|되돌린 것|실패한 시험|
|---|---|
|피킹지시 409 가림|IN05-35(피킹), IN05-38|
|user 모드 확인|IN05-12|
|1줄 제한|IN05-23|
|오류 분류|IN05-50, IN05-51|

## 실행한 것

|명령|결과|
|---|---|
|`ruby bin/check.rb` (app/prj001, 전체)|**FAIL**: `a7` 196건 중 오류 1건(`TZInfo::DataSourceNotFound`, 이 PC의 시간대 데이터, 기존 문제). 나머지 SQLite 단계 PASS(rails 682건, mvp_system 3건, 실패 0), PostgreSQL 5묶음 SKIP|
|`RUBYLIB`에 tzinfo-data 지정, `ruby bin/check.rb --only a7`|PASS, 196건 실패 0·오류 0. 환경을 지정하지 않고 전체를 한 번에 통과한 로컬 실행은 없다|
|`DISPOSAL_LEG` 추가 뒤 `ruby bin/rails test`(`error_mapper_test.rb`, 예외 처리 화면 시험 2개)|49 runs, 실패 0·오류 0. 로컬 `check.rb` 전체는 다시 돌리지 않았다|
|검토 지적 수정 뒤 `ruby bin/rails test`(`write_api_test.rb`, `write_api_ex007_test.rb`, `used_number_exposure_test.rb`)|25 runs, 실패 0·오류 0. 로컬 `check.rb` 전체는 다시 돌리지 않았다|
|CI(PR #125, 커밋 `8266fc6`)|SQLite 작업 PASS(4분 8초), PostgreSQL 16 작업 PASS(1분 23초)|

## 미실행·미검증

PostgreSQL에서의 새 경로(CI의 PostgreSQL 작업은 기존 `pg_engine`·`pg_rails`만 실행한다), 두 연결 동시 호출, 대량 데이터(개발·일반 테스트 뒤), 실행 서버 호출, 실제 인증기관, 검토 지적 반영분의 독립 재확인.

## 남은 항목

1. `CHECK_DISPOSE`의 API를 열 때 `evidence_id`의 번호 노출을 재확인한다(위 번호 노출 절).
2. 독립 검토(`051c9ee`)는 조건부였고 지적(High 1, Low 2)을 반영했다. 반영분의 재확인과 병합은 미정이다.
3. 기존 반입 API의 큰 정수 응답은 확인하지 않았다.

`DISPOSAL_LEG` 분류는 2026-12-26 승인으로 더했다. `error_mapper_test.rb` IN05-50이 500 `ENGINE_INVARIANT`를 확인한다.
