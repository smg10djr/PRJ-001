---
project: PRJ-001
id: P09-05-tests
status: done
date: 2026-12-26
baseline: 293fdc7
database: SQLite
---
# P09-05 · 시험표 IN05

[작업서](PRJ-001-P09-05.md) · [API 계약 초안](../20-spec/PRJ-001-P09-05-API.md) · [P09-03 시험표(형식 참고)](PRJ-001-P09-03-tests.md)

**결과는 [결과서](../50-results/PRJ-001-P09-05-result.md)에 있다.** 기대값은 [ADR-DEV-031](../30-decisions/ADR-DEV-031-P09-05-Write-API.md)의 결정 기준이다.

## 준비

- user 모드, `Wms::Auth::TestVerifier`. 업무일 `2026-12-15`. 격리한 시험 DB, `use_transactional_tests = false`.
- 창고 1, 화주 X=(1,1), Y=(1,2). 업무 데이터는 엔진·API 호출로만 만든다.
- 사용자: `op`(X의 PUTAWAY·OUTBOUND·PICKER·SHIPPER·HOLDER), `op2`(같은 역할, 재전송 소유자 확인), `view`(X의 VIEWER만), `gus`(Y의 같은 역할), `none`(부여 없음).
- **거절 공통 확인**: 요청 전후 업무 표 전체 행 비교 변화 0, `auth_audit`는 문서가 말한 DENIED 1행 외 변화 0, 응답 본문은 허용 키뿐, `v_invariant_errors` 등 오류 뷰 0행.

## 정상

|ID|검증 조건|기대 결과|
|---|---|---|
|IN05-01|적치지시 → 적치 60, 30(반입은 기존 API)|200. 응답 키가 계약 5.1·5.2와 같음. 감사 `COMMAND_COMMITTED` 각 1행, `channel=API`, 행위자 `op`|
|IN05-02|출고지시 80 → 예약 80 → 할당 80|200. `commitment_id` 응답, `reserved_qty` 80·`short_qty` 0(문자열 형식을 여기서 고정)|
|IN05-03|피킹지시 → 피킹 50 → 검수 50 → 반출확정 30|200. 피킹 응답의 `commitment_id`를 검수·확정에 사용|
|IN05-04|보류 5 → 해제|200. `hold_id` 일치, 가용 수량 원복|
|IN05-05|EX-007 STEP 01~20을 HTTP만으로(반입 5 + 신규 11 경로)|단계마다 기준 수량 일치, 종료 후 28표 78행, `WORK_EVENT` 11, `STOCK_LEDGER` 14, 오류 뷰 0행|

## 인증·권한·정보 노출

|ID|검증 조건|기대 결과|
|---|---|---|
|IN05-10|11개 경로: 토큰 없음·틀림 / 미매핑 / 검증기 `nil`|401 / 403 `FORBIDDEN` / 503 `AUTH_NOT_CONFIGURED`. 업무 행 0|
|IN05-11|11개 경로: MCP 자격 토큰|403 `FORBIDDEN`(기존 T12가 경로를 자동 수집해 함께 확인)|
|IN05-12|11개 경로: legacy 모드, 유효한 공용 토큰, 존재하는 번호와 없는 번호|둘 다 403 `FORBIDDEN`. 엔진 호출 0|
|IN05-13|`view`가 11개 경로 호출|403 `DENIED`, DENIED 감사 1행|
|IN05-14|`none`·`gus`가 번호 대상 명령형 7개에 X의 번호와 없는 번호|본문·상태 동일한 404 `NOT_FOUND`. X 번호 쪽은 DENIED 감사 1행|
|IN05-15|문서형 4개에 `gus`가 X의 창고·화주를 지정|403 `DENIED`|
|IN05-16|`gus`(Y 권한)가 Y 요청에 X의 `receipt_line_id`, `commitment_id`, `from_slice_id`, `slice_id`, `product_id`를 섞음|없는 번호와 같은 응답|
|IN05-17|서버 값(`business_day`, `authorize`, `approval`, `partial_policy`, `actor_id`, `user_id`, `grant_id`, `channel`, 명령 코드)을 본문에 추가|400 `UNKNOWN_PARAM`, `params`에 이름만. 감사 행 0|
|IN05-18|모든 오류 응답|SQL·스택·토큰·issuer·subject·기존 번호 없음|

## 입력

|ID|검증 조건|기대 결과|
|---|---|---|
|IN05-20|JSON 아님, 배열 본문, 1 MiB 초과|400 `BAD_JSON`, 400 `BAD_JSON`, 413|
|IN05-21|필수 필드 누락, 문자열 id, 부동소수·음수·소수 4자리 수량, 0 수량|`FIELDS`, `ID`, `PRECISION`, `PRECISION`, `QTY`(모두 400)|
|IN05-22|명령형 경로에 `lines` 배열을 보냄|400 `UNKNOWN_PARAM`(500 아님)|
|IN05-23|`putaway-tasks`·`pick-tasks`에 2줄|400 `LINES`, 업무 행 0|
|IN05-24|`outbound-orders` 2줄, `outbound-checks` 2줄, 한 줄 위반|정상은 200. 위반이면 문서 전체 롤백|
|IN05-25|`effective_date` 업무일과 다름 / 문서형 3개에 `effective_date`|422 `PERIOD_MISMATCH` / 400 `UNKNOWN_PARAM`|
|IN05-26|경로별 업무 사유 대표 1건(계약 5절)|표의 코드와 422, 업무 행 0|

|ID|검증 조건|기대 결과|
|---|---|---|
|IN05-19|머리·줄의 정수 2^63. 적치·피킹지시에 담당자 번호를 2^63으로 두고 없는 번호·다른 화주 번호·자기 번호, 11개 경로의 모든 정수 필드|400 `RANGE`, 세 응답 본문이 같음, 업무 행 0|

## 여러 줄 노출 반례 (구현 전에 먼저 실행)

|ID|검증 조건|기대 결과|
|---|---|---|
|IN05-33|게이트웨이에 `PICK_TASK_CREATE` 2줄: 1번 `ASSIGNED_LIMIT`, 2번에 다른 화주 `commitment_id` / 없는 번호|현행: 422 / 404로 **다르게** 나올 것으로 예상(코드 판독). 결과를 기록. API는 IN05-23으로 막힘|
|IN05-34|게이트웨이에 `PUTAWAY_TASK_CREATE` 2줄: 1번 자기 화주 `BASIS`, 2번에 다른 화주 `receipt_line_id` / 없는 번호|현행: 404 / 422 예상. 위와 같음|
|IN05-35|1줄 적치·피킹지시에 이미 쓴 지시번호와 다른 화주 번호 / 없는 번호|둘 다 같음(피킹은 404). 자기 화주·역할 있는 쌍은 409 유지, 정당한 재전송 200|
|IN05-36|검수·출고지시 2줄에 다른 화주 번호 / 없는 번호|같음|
|IN05-37|이미 쓴 `source_id`·문서 번호와 함께 다른 화주 번호 / 없는 번호(확정·피킹 부족·지시 취소·처분·반입확정·도착)|같음|
|IN05-38|화면의 피킹지시: 이미 쓴 지시번호|API와 같음(404). 자기 화주 409, 재전송 유지|

## 재전송·롤백

|ID|검증 조건|기대 결과|
|---|---|---|
|IN05-40|11개 경로 각각 같은 키·본문 재전송|200, 같은 본문. 업무 행 변화 0, `REPLAY_ALLOWED` 1행|
|IN05-41|같은 키·다른 수량 / 같은 키를 같은 저장소의 다른 경로에(문서형끼리, 명령형끼리)|409 `REQUEST_CONFLICT`, 변화 0|
|IN05-42|`op2`가 `op`의 키·본문 재전송|403 `DENIED`, 변화 0|
|IN05-43|권한 회수 뒤 재전송|403(역할이 하나도 없으면 명령형 404)|
|IN05-44|새 키·쓴 `source_id`(명령형 사이, 반입확정의 `source_id` 포함)|409 `SOURCE_CONFLICT`, 번호·`line_no` 없음|
|IN05-45|업무일 마감 뒤 성공했던 요청 재전송 / 새 요청|200 재현 / 422 `CLOSED`|
|IN05-46|새 키·같은 `task_no`, 같은 출고 번호·분할|409 `DOCUMENT_CONFLICT`, 부분 행 0|
|IN05-47|원장·할당·사건·영수증·성공 감사를 쓴 뒤(`record_success!`) 저장 실패 주입|500, 원장·잔액·할당·사건·영수증·감사 모두 그대로. 같은 키 재전송 성공|
|IN05-48|SQLite BUSY(다른 연결이 쓰기 잠금)|최대 3회 뒤 503 `BUSY`, 잠금 해제 뒤 같은 키 200, 반영 1회|

## 오류 분류 (Q5-A)

|ID|검증 조건|기대 결과|
|---|---|---|
|IN05-50|계약 7.1의 각 코드를 `ErrorMapper`에 입력|검산 코드 500 `ENGINE_INVARIANT`, `STALE_TASK`·`STALE_HOLD` 409. 응답에 내부 이름 없음|
|IN05-51|원장 이력을 어긋나게 한 시험 DB에서 API 호출(엔진 검산 발동)|500, 업무 행 변화 0(차단 시점 불변)|

## 회귀

|ID|검증 조건|기대 결과|
|---|---|---|
|IN05-60|경로 목록(S06, IN02-11 갱신)|API POST 23, GET 13. 동적 명령 경로 없음|
|IN05-61|`app/prj001`에서 `ruby bin/check.rb`|전 단계 통과|

두 연결의 동시 호출 승패, PostgreSQL, 대량 데이터는 이 시험표 밖이며 미검증으로 적는다.
