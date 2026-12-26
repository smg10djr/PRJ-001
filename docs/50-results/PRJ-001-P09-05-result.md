---
project: PRJ-001
id: P09-05-result
status: draft
date: 2026-12-26
baseline: 3971828 (브랜치 p09-05-impl)
database: SQLite
---
# P09-05 · 결과 (중단: Q4 전제 불일치)

[작업서](../40-tasks/PRJ-001-P09-05.md) · [API 계약](../20-spec/PRJ-001-P09-05-API.md) · [ADR-DEV-031](../30-decisions/ADR-DEV-031-P09-05-Write-API.md) · [시험표 IN05](../40-tasks/PRJ-001-P09-05-tests.md)

**HTTP API는 구현하지 않았다.** 구현 순서 1(반례 먼저)에서 승인된 Q4의 전제와 다른 결과가 나와 지시대로 멈췄다. 업무 소스, DDL, 트리거, 역할 표는 바꾸지 않았다.

## 재현 결과

게이트웨이를 user 모드로 직접 호출했다. 호출자는 화주 X의 `PUTAWAY`·`PICKER`(36번은 `OUTBOUND`·`SHIPPER`)이고 화주 Y에는 역할이 없다. 응답은 `ErrorMapper` 변환값이다. 시험: [multi_line_exposure_test.rb](../../app/wms/test/lib/wms/multi_line_exposure_test.rb).

|ID|상황|다른 화주의 번호|없는 번호|판정|
|---|---|---|---|---|
|IN05-33|피킹지시 2줄, 1번 줄 `ASSIGNED_LIMIT`|422 `ASSIGNED_LIMIT`|404 `NOT_FOUND`|예측대로 노출|
|IN05-33|피킹지시 1줄|404|404|같음|
|IN05-34|적치지시 2줄, 1번 줄 자기 `BASIS`|404|422 `BASIS`|예측대로 노출|
|IN05-34|적치지시 1줄|404|404|같음|
|**IN05-35**|**피킹지시 1줄, 이미 쓴 지시번호**|**409 `DOCUMENT_CONFLICT`**|**404 `NOT_FOUND`**|**새 노출. Q4 전제와 다름**|
|IN05-35|적치지시 1줄, 이미 쓴 지시번호|두 응답이 같음|(같음)|같음|
|IN05-36|검수 2줄|404|404|같음|
|IN05-36|출고지시 2줄(상품 번호)|두 응답이 같음|(같음)|같음|

### 새 노출의 원인 (코드 판독)

`Documents#transact`는 참조 잠금(`lock_basis`) 다음에 지시 헤더를 만들고 그다음에 줄을 검사한다. 없는 할당 번호는 `lock_basis`에서 404가 된다. 다른 화주의 번호는 잠금을 통과해 헤더 저장에서 지시번호 유일 제약(409)이 먼저 난다. `HiddenTarget`은 `BusinessEngine::Error`만 가리므로 이 409는 그대로 나간다.

- 조건: 자기 쌍의 `PICKER` 권한과 이미 쓴 지시번호. 드러나는 것은 그 할당 번호가 있는지뿐이다.
- 화면도 같은 게이트웨이를 1줄로 부르므로 같을 것이다. 화면 경로로는 실행하지 않았다.

## 결정이 필요한 것

|선택지|내용|
|---|---|
|A (추천)|1줄 제한은 유지하고, `hidden_target.rb`가 `PICK_TASK_CREATE`의 지시번호 중복도 다른 화주 번호면 404로 가리게 한다. 화면도 함께 고쳐진다. Q4의 "가림 규칙 불변"과 작업서 허용 파일을 바꾼다|
|B|API 컨트롤러가 게이트웨이 전에 할당 번호의 쌍을 확인한다. 권한 판단이 두 곳이 되고 화면은 남는다|
|C|알려진 제한으로 두고 계약 8.1에 예외를 적는다|

A는 아직 구현·시험하지 않았다.

## 실행한 것

|명령|결과|
|---|---|
|`ruby bin/rails test test/lib/wms/multi_line_exposure_test.rb` (app/wms)|7 runs, 15 assertions, 실패 0, 오류 0|
|`ruby bin/check.rb` (app/prj001, 전체)|**FAIL**: `a7` 196건 중 오류 1건(`TZInfo::DataSourceNotFound`, 이 PC의 시간대 데이터). 나머지 SQLite 단계 PASS(rails 661건, mvp_system 3건, 실패 0), PostgreSQL 5묶음 SKIP|
|`RUBYLIB`에 tzinfo-data 지정, `ruby bin/check.rb --only a7`|PASS, 196건 실패 0·오류 0. 전체를 한 번에 통과한 실행은 없다|

## 미실행

API 컨트롤러·경로·오류 분류(Q5)와 IN05-01~32, 40~61. PostgreSQL, 두 연결 동시 호출, 대량 데이터(개발·일반 테스트 뒤), 실행 서버 호출, 독립 검토.
