---
project: PRJ-001
id: P09-03-tests
status: ready
date: 2026-12-18
revised: 2026-12-18 (PR 18 독립 검토 반영: IN03-14·16·36 정정, IN03-41~45 추가)
baseline: 827c033
database: SQLite
---
# P09-03 · 시험표 IN03

[작업서](PRJ-001-P09-03.md) · [API 계약 초안](../20-spec/PRJ-001-P09-03-API.md) · [P09-02 시험표(형식 참고)](PRJ-001-P09-02-tests.md)

2026-12-18 · **구현 전이며 시험은 아직 없다.** 모든 기대값은 [API 계약](../20-spec/PRJ-001-P09-03-API.md)의 추천안(Q1-A, Q2-A, Q3-A, Q4-A, Q5-C, Q6-B, Q7-A, Q8-A, Q9-A, Q10-A, Q11-A, Q12-A)이며 사용자가 그대로 승인했다([ADR-DEV-017](../30-decisions/ADR-DEV-017-P09-03-Evidence-API.md)). 기존 시험과 중복 집계하지 않는다. 서비스 수준 시험(`evidence_service_test.rb`, `refusal_audit_test.rb`)이 이미 검증한 규칙은 HTTP로 다시 확인하되 서비스 시험을 대체하지 않는다.

## 준비

- user 모드, 시험용 검증기. 격리된 시험 DB에 창고 1, 화주 2(X=(1,1), Y=(1,2)), 상품·구획·재고를 기존 엔진 호출로 만든다. 부족 보류(`PICK_SHORTAGE`)와 반출검수 불합격은 기존 엔진 경로로 만든다. 업무 행을 직접 삽입하지 않는다.
- 사용자와 부여: `alice` X의 COUNTER, `bob` X의 SUPERVISOR, `carl` X의 CANCELLER, `dina` X의 AUDITOR, `eve` 부여 없음, `fox` X의 COUNTER와 SUPERVISOR 둘 다(자기 승인 시험), `gus` Y의 COUNTER·SUPERVISOR·CANCELLER·AUDITOR, `hal` X의 INBOUND만(다른 역할 보유).
- 호출은 모두 HTTP 요청으로 한다. 토큰은 시험용 검증기 설정에서만 읽는다. `use_transactional_tests = false`.
- **거절 시험 공통 확인**: 요청 직전·직후 `count_evidence`와 `auth_audit`의 정렬된 원본 행을 비교한다. 거절 후 `count_evidence` 변화 0, `auth_audit`는 문서가 말한 DENIED 행 외 변화 0. 성공은 응답과 DB를 각각 기대값에 대조한다.
- 응답 확인 함수는 본문이 `{"error":{"code":...}}` 또는 허용 필드뿐인지, `line_no`·메시지·SQL·토큰·issuer·subject가 없는지 함께 본다.

## 정상

|ID|검증 조건|기대 결과|질문|
|---|---|---|---|
|IN03-01|alice가 X의 열린 부족 보류에 `SHORTAGE_COUNT` 등록(장부 20, 실사 15) → bob 승인 → 엔진 `SHORTAGE_COUNT`(게이트웨이)로 소비|각각 200. 등록 응답 `{"evidence_id":n}`, 승인 응답 `status APPROVED`. DB 상태 PENDING → APPROVED → CONSUMED, `counted_by`=alice, `approved_by`=bob, `approved_grant_id`=bob의 SUPERVISOR 부여. 감사 REGISTERED·APPROVAL_COMMITTED 각 1행, 소비는 부모 사건에 1회 연결|-|
|IN03-02|`MISSING` 증빙 등록(불량 잔량 5, 실사 0, `check_id`) → 승인 → 소비|위와 같다. `hold_id`는 NULL, `check_id` 연결. 장부 불량 잔량 기준 감모 5|-|
|IN03-03|carl이 PENDING 증빙 취소, 다른 증빙은 APPROVED 상태에서 취소|둘 다 200 `CANCELLED`. 감사 CANCELLED 행의 `reason_code`가 요청 `reason`, `actor_id`=carl. 취소된 증빙으로 소비 시도는 거절(`EVIDENCE_STATE`), 재고·원장 변화 0|-|
|IN03-04|dina가 X의 감사 조회(기본 파라미터)|200. IN03-01~03에서 생긴 행이 `audit_id` 내림차순으로 나오고 모든 행의 쌍이 X. 응답 필드가 계약 6절의 16개와 정확히 같음|Q1·Q9|
|IN03-05|`kind`, `evidence_id`, `from`/`to`, `limit`, `before_id` 조합 조회와 페이지 넘김|필터가 AND로 적용됨. `limit=2`로 끝까지 따라가면 중복·누락 없이 전체와 같음. 마지막 페이지의 `next_before_id`는 null|Q2|

## 입력 검증(서비스 호출 전 거절, 감사 행 없음)

|ID|검증 조건|기대 결과|질문|
|---|---|---|---|
|IN03-06|잘못된 JSON, 객체 아님(배열), 1 MiB 초과, 알 수 없는 키, 서버 전용 키(`counted_by`, `approved_by`, `actor_id`, `grant_id`, `business_day`, `status`, `warehouse_id`, `owner_id`)|400 `BAD_JSON`, 400 `BAD_JSON`, 413 `PAYLOAD_TOO_LARGE`, 400 `UNKNOWN_PARAM`(이름만, 최대 20개). 서버 전용 키 값을 바꿔 보내도 DB의 `counted_by`·`approved_by`는 인증된 사용자. 업무 행·감사 행 변화 0|-|
|IN03-07|`purpose` 누락·미등록 값, `hold_id`와 `check_id` 동시 지정, SHORTAGE_COUNT에 `check_id`만, MISSING에 `hold_id`만|400 `FIELDS` 또는 `EVIDENCE_PURPOSE`. 서비스 미호출|-|
|IN03-08|`hold_id`를 문자열 `"77"`, 부동소수 `77.0`, 0, 음수, 19자리, 불리언으로. 경로 `:id`를 `abc`, `0`, `01`, `1.5`, 19자리로|400 `ID`. 감사 행·업무 행 변화 0. 서비스 로그에 `ID` 업무 거절만|-|
|IN03-09|`counted_qty`를 `-1`, `1e2`, `1.2345`, 부동소수 JSON, 13자리 정수부, 빈 문자열|400 `PRECISION`. 문자열 `"0.001"`과 정수 `5`는 성공 경로로 통과|-|
|IN03-10|`issuer`·`source_ref`가 빈 문자열, 공백만, 41자·101자, 허용 밖 문자(공백·`/`·제어문자)|400 `EVIDENCE_REF`. 유효 경계(1자·40자·100자)는 통과|Q3|
|IN03-11|취소 `reason`을 소문자, 빈 문자열, 41자, 숫자 시작, 누락, 문자열 아님|400 `REASON`(누락은 `FIELDS`). 업무 행 변화 0|-|
|IN03-12|감사 조회에서 `warehouse_id`·`owner_id` 누락, 문자열, 알 수 없는 `kind`, `limit=0`·201, `from>=to`, 기간 31일 초과, 알 수 없는 파라미터|400 `FIELDS`/`ID`/`KIND`/`LIMIT`/`RANGE`/`DATE`/`UNKNOWN_PARAM`. 거절 감사 행 없음|Q2|

## 권한 거절

|ID|검증 조건|기대 결과|질문|
|---|---|---|---|
|IN03-13|인증 없음·오류 토큰, 미매핑·중지 사용자, 인증 설정 누락. 네 경로 모두|401 `UNAUTHORIZED`, 403 `FORBIDDEN`, 503 `AUTH_NOT_CONFIGURED`. 업무 행·감사 행 변화 0|-|
|IN03-14|hal(X의 다른 역할)이 등록·승인·취소, bob이 등록·취소, alice가 승인, dina가 등록. 모두 X에 존재하는 대상|403 `DENIED`. `auth_audit` DENIED 정확히 1행(`reason_code` `NO_GRANT`, 쌍 X, 증빙이 이미 있으면 그 id). `count_evidence` 변화 0. hal은 SUPERVISOR·CANCELLER가 어느 쌍에도 없지만 서비스 전 사전 검사가 없으므로 404가 아니라 403이다(M2)|Q5|
|IN03-15|fox가 자기가 등록한 증빙을 승인|403 `SELF_APPROVAL`. DENIED 1행(`SELF_APPROVAL`). 상태 PENDING 유지, `approved_by` NULL|-|
|IN03-16|gus(Y의 모든 역할)와 eve(부여 없음)가 X에 존재하는 보류·증빙에 대해 등록·승인·취소|그 쌍에 아무 권한이 없으므로 404 `NOT_FOUND`(Q5-C). DENIED 감사 1행(`NO_GRANT`, 쌍 X)은 남는다. 응답은 없는 id와 바이트 단위로 같다. Q5-A면 403 `DENIED`|Q5|
|IN03-17|권한 회수·사용자 중지 뒤 승인 시도, 같은 사용자의 다음 요청|권한 회수 후 다른 역할이 남으면 403 `DENIED`, 역할이 없으면 404 `NOT_FOUND`(8.1절, DENIED 감사 1행은 남음). 사용자 중지는 403 `FORBIDDEN`. 이미 PENDING 증빙은 그대로|-|
|IN03-18|감사 조회: eve(부여 없음), alice(COUNTER만), Y의 dina가 아닌 사용자가 X 조회, 존재하지 않는 쌍(99:99)|모두 403 `DENIED`로 **같은 응답**(쌍 존재 여부 구분 없음). DENIED 감사 행(`AUDIT_READ`)은 실제 쌍일 때만 쌍을 기록, 없는 쌍은 쌍 NULL(Q8-A). 응답에 행 없음|Q1·Q8|
|IN03-19|user 모드가 아닌 legacy 모드로 네 경로 호출|403 `FORBIDDEN`. 업무 행·감사 행 변화 0. 공용 토큰으로는 어떤 증빙도 만들 수 없음|Q4|

## 재전송과 같은 키

|ID|검증 조건|기대 결과|질문|
|---|---|---|---|
|IN03-20|같은 alice, 같은 `(issuer,source_ref)`·같은 내용으로 등록 2회|둘 다 200, 같은 `evidence_id`. `count_evidence` +1행, REGISTERED 감사 +1행(재전송은 새 행 없음)|-|
|IN03-21|같은 원천, 내용만 변경(수량·대상·목적) / 다른 사용자(같은 쌍 COUNTER 둘째 사용자) / 다른 범위 Y의 gus가 이미 쓴 원천을 alice가 사용|409 `EVIDENCE_SOURCE_CONFLICT`. 본문은 코드뿐(기존 id·범위·수량·등록자 없음). 감사 행 추가 0, 업무 로그에 `EVIDENCE_SOURCE_CONFLICT` 기록. 새 행 0|Q3|
|IN03-22|권한 없는 eve와 다른 쌍의 사용자가 이미 있는 원천으로 등록|IN03-14·16과 같은 응답. 원천이 있는지 알 수 없다(응답이 원천이 없을 때와 동일)|Q5|
|IN03-23|승인 응답을 잃은 bob이 같은 승인 재전송|200 `APPROVED`(Q6-B). 상태·감사 행 추가 0. 다른 사용자가 먼저 승인한 증빙을 bob이 승인하면 409 `EVIDENCE_STATE`(승인자 비공개). Q6-A면 둘 다 409|Q6|
|IN03-24|취소 재전송: 같은 carl·같은 `reason` / 같은 carl·다른 `reason` / 다른 사용자가 취소한 증빙|200 재현 / 409 `EVIDENCE_STATE` / 409 `EVIDENCE_STATE`. 감사 CANCELLED 행 추가 0, 다른 사용자의 사유 비공개|Q6|
|IN03-25|이미 CONSUMED 증빙의 승인·취소|409 `EVIDENCE_STATE`. 소비 기록·재고·원장 변화 0. 취소가 소비된 증빙을 덮어쓰지 않음|-|
|IN03-26|등록 후 승인·소비가 끝난 뒤 같은 등록 요청 재전송|서비스 현재값 재검사로 422 `NOT_OPEN_SHORTAGE` 또는 `EVIDENCE_QTY`(Q7-A 수용). 업무 행 변화 0. 이 한계를 결과서에 기록하고 시험으로 고정|Q7|

## 롤백과 정합

|ID|검증 조건|기대 결과|질문|
|---|---|---|---|
|IN03-27|승인 중 감사 쓰기 직후·직전에 시험용 예외 주입|승인 롤백(상태 PENDING, `approved_by` NULL), 감사 행 없음, 500. 원인 제거 뒤 같은 요청이 한 번만 성공. 트리거 추가 금지|-|
|IN03-28|거절 감사 쓰기 실패 주입(`DENIED_AUDIT_WRITE_FAILED`)|호출자는 최초 거절(403 등)을 그대로 받음. 경보 1건. 업무 행 변화 0|-|
|IN03-29|외부 트랜잭션 안에서 서비스를 부르는 경로(시험 전용 래퍼)|`OUTER_TRANSACTION`, 컨트롤러 경로에서는 트랜잭션이 열리지 않으므로 정상 호출은 영향 없음. 증빙 0건, DENIED 0행|-|
|IN03-30|BUSY 두 번 뒤 성공 / 연속 실패|BUSY는 서비스 호출을 한 번도 부분 반영하지 않음. 소진 시 503 `BUSY`, 무변경. 업무 거절은 재시도하지 않음. 실제 두 연결 시험과 대체 시험을 구분해 기록|-|
|IN03-31|SQLite 두 연결 동시 승인 / 동시 승인과 취소|한 쪽만 성공, 다른 쪽은 409 `EVIDENCE_STATE`. 상태 덮어쓰기 없음. SQLite 쓰기 경합 시험이며 PostgreSQL 행 잠금 검증이 아니다(P07)|-|

## 정보 노출

|ID|검증 조건|기대 결과|질문|
|---|---|---|---|
|IN03-32|모든 오류 응답 본문 검사(전 경로, 위 시험에서 수집)|`error.code`와 허용된 `params`뿐. 예외 메시지·SQL·스택·토큰·issuer·subject·`line_no`·기존 증빙 id 없음. `Rails.logger`에 토큰·issuer·subject 없음|-|
|IN03-33|감사 조회 응답 허용 목록 검사|각 행의 키가 계약 6절의 16개와 정확히 같음. `attempt_id`·`agent_id`·원천 `issuer`·`source_ref`·수량·`wms_user` 열 없음. 쌍 NULL 행(`USER_CREATED`, `BOOTSTRAP`, 쌍 불명 `DENIED`)은 나오지 않음|Q9·Q10|
|IN03-34|X의 dina가 Y의 `evidence_id`로 조회, Y의 쌍으로 조회|`evidence_id` 조회는 200 빈 목록(없는 id와 구분 없음). Y 쌍은 IN03-18과 같은 403|Q1|
|IN03-35|X의 등록·승인에 대한 DENIED 행이 있는 상태에서 Y의 gus가 X를 조회|403, 응답에 X의 행 없음|-|
|IN03-36|L1 유형: X에 역할이 없는 gus가 ① X의 열린 보류 `hold_id`, ② X의 해제된 보류, ③ X의 활성 `check_id`, ④ X의 `evidence_id`, ⑤ 존재하지 않는 `hold_id`·`check_id`·`evidence_id`로 등록·승인·취소|①~⑤ 모두 404 `NOT_FOUND`, 상태·본문 동일. ①~④는 DENIED 1행, ⑤는 감사 행 없음(권한 거절이 아님). 등록 ⑤는 서비스를 부르지 않는다(대상 사전 조회). 같은 쌍의 다른 역할 사용자(hal)는 ①·④에서 403 `DENIED`|Q5|
|IN03-37|L2 유형: 허용된 등록자가 다른 범위가 쓴 `(issuer,source_ref)`로 등록|409 `EVIDENCE_SOURCE_CONFLICT`. 어느 범위인지·id·내용 없음. 응답 시간은 확인하지 않는다. 같은 사용자의 반복 충돌이 업무 거절 로그에 코드로 남음|Q3|
|IN03-38|성공 조회는 감사에 기록되지 않음|감사 조회 전후 `auth_audit` 행 수 동일(Q8-A, AU-07)|Q8|

## PR 18 독립 검토에서 추가한 시험

|ID|검증 조건|기대 결과|질문|
|---|---|---|---|
|IN03-41|bob이 승인한 뒤 응답을 잃은 상태에서 bob의 SUPERVISOR가 회수(또는 bob 중지)되고 같은 승인을 재전송|200 재현이 아니라 403 `DENIED`(회수, DENIED 1행) / 403 `FORBIDDEN`(중지). 서비스가 권한을 먼저 판정하므로 재현 판정까지 가지 않는다. 상태·`approved_by` 불변|Q6|
|IN03-42|쌍을 모르는 등록 대상(없는 `hold_id`·`check_id`): ① COUNTER가 어느 쌍에도 없는 eve, ② Y에만 COUNTER가 있는 gus, ③ X의 COUNTER alice|①②③ 모두 404 `NOT_FOUND`, 서비스 미호출, 감사 행 없음, 운영 로그 `NOT_FOUND`. 현재 서비스의 `any_open?` 경로(422 `NOT_OPEN_SHORTAGE`)가 외부에 나오지 않음|Q5|
|IN03-43|X의 해제된 부족 보류에 대한 등록: ① 쌍 밖 gus, ② X의 다른 역할 hal, ③ X의 COUNTER alice|① 404(DENIED 1행), ② 403 `DENIED`(DENIED 1행), ③ 422 `NOT_OPEN_SHORTAGE`(감사 행 없음, 업무 거절 로그). 업무 행 변화 0|Q5·Q12|
|IN03-44|승인·취소 재현 200(IN03-23·24 첫 경우) 때의 운영 로그|서비스가 낸 `EVIDENCE_STATE`가 `wms.business_rejection`에 1건 남고 응답은 200. 결과서에 "재현 200에도 업무 거절 로그 1건"으로 기록(서비스 불변이라 수용). 감사 행 추가 0|Q6|
|IN03-45|감사 조회에서 쌍 없는 종류 `kind=BOOTSTRAP`·`USER_CREATED`·`USER_DISABLED`·`USER_ENABLED`|400 `KIND`(허용 목록 밖). 빈 목록이 아니라 형식 오류이며 쌍 없는 행이 나오지 않음. 거절 감사 행 없음|Q10|

## 회귀

|ID|검증 조건|기대 결과|
|---|---|---|
|IN03-39|기존 P09-01·P09-02·AUTH-04 시험, `ErrorMapper` 기존 시험|전부 통과. 기존 오류 응답 변화 0. `ServiceError`·`rescue_from` 추가가 기존 컨트롤러 응답을 바꾸지 않음|
|IN03-40|엔진·DDL·역할 표 불변|`app/prj001` `bin/check.rb` 10단계 통과, EX-007 28표 78행 불변, `roles.rb`·`evidence_service.rb`·`app/prj001/lib`·`db/*.sql`의 diff 없음|

## 되돌림 확인(작업서 완료 기준)

핵심 수정만 되돌렸을 때 실패해야 하는 시험을 결과서에 적는다: 오류 매핑 제거 → IN03-14·21·24(상태 코드), Q5 변환 제거 → IN03-16·36·42·43, 등록 대상 사전 조회 제거 → IN03-36⑤·42, 재현 판정 제거 → IN03-23·24·44, 승인·취소 사전 검사 추가(M2 회귀) → IN03-14, 감사 조회의 쌍 조건 제거 → IN03-34·35, 허용 목록 제거 → IN03-33.

## 구현자가 실행할 명령

저장소 루트 PowerShell에서 실행한다. 개발 DB를 초기화하지 않는다.

```powershell
py -3 tools/inbound.py check
Push-Location app/wms
ruby bin/rails test
Pop-Location
Push-Location app/prj001
ruby bin/check.rb
Pop-Location
py -3 tools/inbound.py check
```

실패 응답의 HTTP 상태·사유와 실제 SQL 원복 증거, 재처리 결과를 시험 ID별로 기록한다. 기존 기준선은 `app/wms` 172건 1716단언, `bin/check.rb` 10단계다. PostgreSQL 다중 세션 경합과 운영 인증은 별도 시험이다.
