---
id: PRJ-001-P09-03-result
status: implemented
date: 2026-12-18
database: SQLite
---
# P09-03 실사 증빙 HTTP API·감사 조회 구현 결과

[작업서](../40-tasks/PRJ-001-P09-03.md) · [시험표 IN03](../40-tasks/PRJ-001-P09-03-tests.md) · [API 계약(approved)](../20-spec/PRJ-001-P09-03-API.md) · [ADR-DEV-017](../30-decisions/ADR-DEV-017-P09-03-Evidence-API.md) · 브랜치 `p09-03` (main에 병합하지 않음, 독립 검토 뒤 사용자가 결정)

## 1. 요약

`POST /api/v1/count-evidences`(등록), `POST /api/v1/count-evidences/:id/approve`, `POST /api/v1/count-evidences/:id/cancel`, `GET /api/v1/audit-events` 4개를 추가했다. user 모드에서만 열리며 legacy 모드는 네 경로 모두 403 `FORBIDDEN`이다. 행위자·승인자·취소자·`grant_id`·업무일·창고/화주 쌍은 요청에서 받지 않고 `UNKNOWN_PARAM`으로 거절한다. 엔진(`app/prj001`), DDL, 트리거, 마이그레이션, 승인 YAML·해시, `harness.yml`, CI, `bin/check.rb`, `roles.rb`, `evidence_service.rb`, `execution_policy.rb`, `engine_gateway.rb`, `Wms::Audit`, 인덱스는 바꾸지 않았다(`git diff main -- app/prj001 ...` 비어 있음, IN03-40). SQLite 기능 확인이며 PostgreSQL 잠금·동시성은 판정하지 않았다.

|항목|값|
|---|---|
|기준 SHA|main `489ee16`(ADR-DEV-017 포함)|
|구현 SHA|`c5585ec`(코드·시험). 이 결과서와 문서 갱신은 그 뒤 커밋이다. 브랜치 끝은 `git log p09-03`로 확인|
|환경|Windows 11, Ruby 3.4.8, Rails/Active Record 8.0.2, sqlite3 gem 2.10.2|

## 2. 변경 파일

- 라우트·컨트롤러(`app/wms`): `config/routes.rb`(명시 경로 4개), `app/controllers/api/v1/count_evidences_controller.rb`(register·approve·cancel), `audit_events_controller.rb`, `strict_request.rb`(JSON 객체 파싱, 허용 필드 검사, 엄격 정수 id, user 모드 검사, BUSY 재시도, 5xx 로그에서 예외 메시지 제외). `app/controllers/api/base_controller.rb`는 `rescue_from`에 `Wms::ServiceError` 한 줄만 추가했다.
- `lib/wms`: `error_mapper.rb`(증빙 사유 표, `ServiceError` 분기, `EVIDENCE_REQUIRED`→`NOT_FOUND` 외부 코드), 신규 읽기 전용 객체 `evidence_scope.rb`(대상·증빙 쌍과 역할 보유 확인), `evidence_replay.rb`(Q6-B 재현 판정), `audit_query.rb`(감사 조회 SELECT), 신규 `audit_read_refusal.rb`(거절 DENIED 1행, 유일한 쓰기).
- 시험: `test/support/evidence_api_support.rb`, `test/integration/api/v1/count_evidences_test.rb`(32건), `audit_events_test.rb`(11건), `count_evidences_concurrency_test.rb`(3건), `test/lib/wms/error_mapper_test.rb`(4건 추가). 기존 `test/lib/wms/inbound_documents_lib_test.rb`의 경로 목록 시험 1건을 고쳤다(5절).
- 문서: 이 결과서, `app/wms/README.md`, 작업 일지, Prototype-Progress, Wiki(재고실사·권한관리·개발현황·로드맵·미결사항·log.md).

## 3. 실행한 명령과 결과

|명령(저장소 루트 또는 표시한 폴더)|결과|
|---|---|
|`py -3 tools/inbound.py check` (작업 전)|PASS 11 sources / 8 entities / ERD matches|
|`bin/check.rb` (app/prj001, 작업 전)|10단계 PASS. rails 172건 1716단언, auth 13건 99단언|
|`ruby bin/rails test` (app/wms, 작업 후)|**222건 6195단언 0 failures 0 errors 0 skips** (기준선 172건 + 50건: 증빙 32, 감사 11, 동시성 3, 오류 매핑 4)|
|`ruby bin/check.rb` (app/prj001, 작업 후)|**10단계 PASS**. ex007 28표 78행 불변, invariants, a7 150건 2139단언, precision 5건 184, reservation 7건 62, daily 9건 35, recheck 7건 83, p06 16건 404, rails 222건 6195, auth 13건 99|
|`py -3 tools/inbound.py check` (작업 후)|PASS 11 sources / 8 entities / ERD matches|

EX-007 행 수는 바뀌지 않았다. SQLite 통과이며 PostgreSQL 결과가 아니다.

## 4. 시험 ID별 기대값과 실제값

기대값은 시험표와 API 계약에서 손으로 적었고(`count_evidences_test.rb` 등 각 시험에 단언), 실제값은 위 `ruby bin/rails test` 실행에서 단언이 통과한 값이다. 실제값이 기대값과 달라 고친 시험은 없다. 시험표와 다르게 처리한 것은 "비고"에 적었다.

|ID|기대 → 실제(요약)|비고|
|---|---|---|
|IN03-01|등록·승인 200, 상태 PENDING→APPROVED→CONSUMED, `counted_by`=alice, `approved_by`=bob, `approved_grant_id`=bob의 SUPERVISOR 부여, 감사 REGISTERED·APPROVAL_COMMITTED 각 1행, 소비 사건 1건. 일치|-|
|IN03-02|MISSING 등록(불량 5, 실사 0, `hold_id` NULL)→승인(감모 5000 milli)→소비 `CHECK_DISPOSE:MISSING`. 일치|-|
|IN03-03|PENDING·APPROVED 모두 취소 200 `CANCELLED`, 감사 `reason_code`·`actor_id`·`evidence_id` 일치, 취소분 소비 시도는 엔진이 거절하고 재고·원장 불변. 일치|-|
|IN03-04|dina 조회 200, 쌍 X 행만 `audit_id` 내림차순, 필드 16개 정확히 일치, 기본 `limit` 50. 일치|-|
|IN03-05|`kind`, `evidence_id`, `from`(포함)/`to`(미포함), `limit=2` 커서 끝까지: 중복·누락 없음, 마지막 `next_before_id` null. 일치|`from`만 또는 `to`만 주면 반대쪽을 31일 떨어진 값으로 둔다(6절 해석)|
|IN03-06|`BAD_JSON`(깨진 JSON·배열·빈 본문), 413 `PAYLOAD_TOO_LARGE`, `UNKNOWN_PARAM`(이름만, 25개 보내면 20개), 서버 전용 키 8종 모두 `UNKNOWN_PARAM`, 업무·감사 행 변화 0. 일치|-|
|IN03-07|`FIELDS`/`EVIDENCE_PURPOSE` 12건, 서비스 미호출·변화 0. 일치|-|
|IN03-08|문자열·부동소수·0·음수·19자리·불리언·null·배열 `hold_id`, 경로 `abc 0 01 1.5` 19자리 `-1` 모두 400 `ID`. 서비스 로그 0건. 일치|"서비스 로그에 ID 업무 거절만"은 컨트롤러가 서비스 호출 전에 거절하므로 로그 0건|
|IN03-09|`-1`·`1e2`·`1.2345`·부동소수·13자리·빈 문자열 등 400 `PRECISION`, `"0.001"`·`5`는 200. 일치|-|
|IN03-10|issuer·source_ref 형식·길이 위반 18건 400 `EVIDENCE_REF`, 경계(1자·40자·100자)는 200. 일치|-|
|IN03-11|`REASON` 8건 400, 누락 400 `FIELDS`. 40자는 200. 일치|-|
|IN03-12|`FIELDS`·`ID`·`KIND`·`LIMIT`·`DATE`·`RANGE` 24건, `UNKNOWN_PARAM`, 감사 행 변화 0, 31일 정확히는 200. 일치|-|
|IN03-13|네 경로 × (무토큰·타 검증기 토큰·빈 토큰 401, 미매핑·중지 403 `FORBIDDEN`), 검증기 없음 503 `AUTH_NOT_CONFIGURED`. 변화 0. 일치|-|
|IN03-14|hal·bob·alice·dina의 7건 모두 403 `DENIED`, DENIED 정확히 1행씩(`NO_GRANT`, 쌍 1·1, 증빙이 있으면 그 id), 업무 변화 0. 일치|-|
|IN03-15|fox 자기 승인 403 `SELF_APPROVAL`, DENIED 1행(`SELF_APPROVAL`), PENDING 유지. 일치|-|
|IN03-16|gus·eve의 등록·승인·취소가 없는 id와 상태·본문(바이트) 동일 404 `NOT_FOUND`, 존재하는 대상은 DENIED 1행씩 남음. 일치|-|
|IN03-17|SUPERVISOR 회수(다른 역할 VIEWER 보유) 403 `DENIED`, 중지 403 `FORBIDDEN`. 일치|**시험표를 정정해 일치시킴**(독립 검토 뒤): 역할이 하나뿐인 bob의 회수는 8.1절 규칙대로 404 `NOT_FOUND`이며 DENIED 1행은 남는다. 시험표 "403 DENIED"와 규칙 8.1이 충돌해 규칙을 따랐고 두 경우를 모두 시험했다|
|IN03-18|eve·alice(COUNTER만)·gus(Y만)·dina의 Y 조회·없는 쌍 99:99·hal: 모두 같은 403 `DENIED` 본문, DENIED 행(`AUDIT_READ`, `NO_GRANT`) 1행씩, 없는 쌍은 쌍 NULL. 일치|-|
|IN03-19|legacy 모드에서 네 경로 403 `FORBIDDEN`, 변화 0. 일치|-|
|IN03-20|같은 alice 재등록 200, 같은 id, `count_evidence`·REGISTERED 증가 0. 일치|-|
|IN03-21|내용 변경·다른 등록자(같은 쌍) 409 `EVIDENCE_SOURCE_CONFLICT`, 본문은 코드뿐, 행 변화 0, 업무 로그에 코드 기록. 일치|**대체**: 다른 범위 Y에서 쓴 원천으로 충돌하는 경우는 시험하지 못했다(7절)|
|IN03-22|eve·gus가 이미 쓰인 원천으로 등록한 응답이 쓰이지 않은 원천의 응답과 같음(404). hal은 403. 일치|-|
|IN03-23|bob 재전송 200 `APPROVED`(상태·감사·업무 변화 0), bob2 승인은 409 `EVIDENCE_STATE`(승인자 비공개). 일치|-|
|IN03-24|carl 같은 사유 재전송 200, 다른 사유·carl2 409, 감사 CANCELLED 1행 유지, 다른 사람의 사유 비공개. 일치|-|
|IN03-25|CONSUMED 증빙 승인·취소 409 `EVIDENCE_STATE`, 변화 0. 일치|-|
|IN03-26|소비 뒤 같은 등록 재전송 422(`NOT_OPEN_SHORTAGE` 또는 `EVIDENCE_QTY`), 변화 0. 일치|Q7-A 한계로 수용|
|IN03-27|감사 쓰기 직전·직후 예외 주입: 500 `DB_ERROR`, 승인 롤백(PENDING, `approved_by` NULL), 감사 행 없음, 원인 제거 뒤 같은 요청이 한 번만 성공. 일치|-|
|IN03-28|거절 감사 쓰기 실패: 호출자는 403(또는 404)을 그대로 받고 경보 `DENIED_AUDIT_WRITE_FAILED` 1건, 업무 변화 0. 감사 조회 거절에서도 같음. 일치|-|
|IN03-29|서비스를 외부 트랜잭션 안에서 부르면 `OUTER_TRANSACTION`(500), 증빙·DENIED 0. 감사 조회도 열린 트랜잭션이면 500 `OUTER_TRANSACTION`. 일치|컨트롤러가 트랜잭션을 열지 않는 것은 기존 정적 시험(IN02-14)이 확인|
|IN03-30|BUSY 두 번 뒤 성공(호출 3회), 연속 실패 시 503 `BUSY`(3회, 무변경), 업무 거절은 1회만. **실제 두 연결 시험**: 다른 연결이 쓰기 잠금을 쥔 동안 요청이 503 `BUSY`(재시도 로그 2건), 풀린 뒤 같은 사용자의 재전송이 200 재현. 일치|대체 시험(예외 주입)과 실제 두 연결 시험을 구분했다. SQLite 잠금이며 PostgreSQL이 아니다|
|IN03-31|두 연결 동시 승인: 한쪽 성공, 다른 쪽 `EVIDENCE_STATE`→409, 감사 1행. 승인과 취소 동시: 먼저 커밋된 취소 유지, 승인은 409. 일치|서비스를 두 스레드에서 불렀고 HTTP 계층은 쓰지 않았다. SQLite 쓰기 경합 시험이며 PostgreSQL 행 잠금 검증이 아니다(P07)|
|IN03-32|모든 시험의 오류 본문을 종료 때 검사(`error.code`와 `params`만, `line_no`·SQL·`issuer`·`subject` 없음). 로그에 토큰·issuer·예외 메시지 없음. 일치|새 경로의 5xx 로그는 예외 클래스만 남긴다(6절)|
|IN03-33|응답 키 16개 정확, `attempt_id`·`agent_id`·원천·수량 없음, 쌍 NULL·계정 종류 행 나오지 않음(표에는 NULL 쌍 행이 있음을 확인). 일치|-|
|IN03-34|다른 쌍의 증빙 id 또는 없는 id 조회는 같은 200 빈 목록, 다른 쌍 조회는 403. 일치|-|
|IN03-35|X의 DENIED 행이 있어도 gus의 X 조회는 403이며 본문에 행 없음, Y 조회는 Y 행만. 일치|-|
|IN03-36|gus가 ①열린 보류 ②해제된 보류 ④증빙 ⑤없는 hold·check·증빙 id로 등록·승인·취소: 모두 같은 404 본문, ①②④는 DENIED 1행씩, ⑤는 감사 행 없음. hal은 ①·④에서 403. ③활성 검수(`check_id`)는 별도 시험에서 같은 결과. 일치|해제된 보류는 `RELEASE_HOLD` 직접 호출이 `COUNT_REQUIRED`로 거절돼, 증빙 등록·승인·소비(엔진의 `SHORTAGE_COUNT`)로 만들었다|
|IN03-37|다른 곳의 원천으로 등록: 409, 본문에 id·범위·내용 없음. 같은 사용자의 반복 충돌 5건이 업무 거절 로그에 `EVIDENCE_SOURCE_CONFLICT`로 남음. 일치|IN03-21과 같은 대체 한계|
|IN03-38|성공 조회 3회 전후 `auth_audit` 동일. 일치|-|
|IN03-39|기존 시험 172건 전부 통과(경로 목록 시험 1건은 5절). 기존 `ErrorMapper` 표 시험 통과, 기존 코드의 상태·코드 불변을 시험으로 고정. 일치|-|
|IN03-40|`git diff main -- app/prj001 roles.rb evidence_service.rb execution_policy.rb engine_gateway.rb audit.rb harness.yml .github` 비어 있음. `bin/check.rb` 10단계 PASS, EX-007 28표 78행. 일치|-|
|IN03-41|승인 뒤 SUPERVISOR 회수 후 재전송: 403 `DENIED`(DENIED 1행), 중지 후 403 `FORBIDDEN`, 상태·`approved_by` 불변. 일치|-|
|IN03-42|없는 `hold_id`·`check_id`를 eve·gus·alice가 등록: 모두 404, 서비스 미호출(호출 수 0), 감사 행 없음, 업무 로그 `NOT_FOUND` 6건. 일치|-|
|IN03-43|해제된 보류: gus 404(DENIED 1행), hal 403(DENIED 1행), alice 422 `NOT_OPEN_SHORTAGE`(감사 행 없음, 업무 로그 1건). 일치|-|
|IN03-44|재현 200에도 `EVIDENCE_STATE` 업무 거절 로그 1건(승인·취소 각각), 감사 행 추가 0. 일치|서비스 불변이라 수용|
|IN03-45|`BOOTSTRAP`·`USER_CREATED`·`USER_DISABLED`·`USER_ENABLED` 400 `KIND`, 감사 행 변화 0. 허용 9종은 200. 일치|-|

## 5. 기존 시험을 고친 곳

시험 기대값을 완화하지 않았다. 계약이 요구하는 새 경로 때문에 기존 시험의 목록을 늘렸다.

- `test/lib/wms/inbound_documents_lib_test.rb` "IN02-11": 경로 목록이 "정확히 5개 POST"였다. 승인된 4개 경로(POST 3, GET 1)를 더해 **정확한 목록 일치**를 그대로 단언한다. "경로에 `:`가 없어야 한다"는 단언은 "`:`가 있는 경로는 `/api/v1/count-evidences/:id/approve`와 `/cancel` 두 개뿐"으로 바꿨다(`:id`는 명령이 아니라 증빙 번호이며 명령은 경로로 고정). `*` 와일드카드 금지는 유지했다.
- `test/integration/api/v1/inbound_documents_test.rb` "IN02-14"(컨트롤러 소스에 `transaction` 단어가 없어야 함)는 고치지 않았다. 처음 구현에서 거절 감사 쓰기를 감사 조회 컨트롤러에 두었다가 이 시험이 실패해, 쓰기를 `lib/wms/audit_read_refusal.rb`로 옮겼다. 컨트롤러는 트랜잭션을 열지 않고 이 객체를 부른다.

## 6. 계약과 달라진 점·해석한 점

1. **IN03-17 기대값**: 5절이 아니라 4절 비고대로 규칙 8.1을 따랐다. 독립 검토 뒤 시험표 IN03-17을 "권한 회수 후 다른 역할이 남으면 403, 역할이 없으면 404"로 고쳤고, API 계약 6절에 `from`만·`to`만 준 기간 해석(반대쪽을 31일 떨어진 값으로 둠)을 적었다. 이제 계약·시험표·구현이 일치한다.
2. **`from`만 또는 `to`만 준 경우**: 계약은 "폭은 최대 31일"이라고만 쓴다. 한쪽만 주면 반대쪽을 31일 떨어진 값으로 둬 기간 제한을 지킨다(`from`만: `to=from+31일`, `to`만: `from=to-31일`). 제한 없는 조회는 열지 않는다.
3. **새 경로의 5xx 로그**: 기존 `Api::BaseController#render_engine_failure`는 5xx일 때 예외 **메시지**를 로그에 쓴다. 이 앱의 SQL은 값을 문자열에 넣으므로 DB 오류 메시지에 issuer·subject·원천 번호가 실릴 수 있다. IN03-32(로그에 신원 없음)를 지키려고 새 컨트롤러에서만 예외 클래스만 남기도록 `strict_request.rb`가 이 메서드를 덮어쓴다. **기존 경로(receipts, 문서 4개)는 그대로이며 같은 위험이 있다**. 기존 응답은 바꾸지 않았으므로 후속 작업으로 제안한다.
4. **`EVIDENCE_REQUIRED`**: 계약 7절대로 외부 코드는 `NOT_FOUND`다(`ErrorMapper::EXTERNAL_CODE`). 업무 거절 로그에는 원래 코드가 남는다.
5. **알 수 없는 `ServiceError`**: 표(`REASON` 400, `SELF_APPROVAL` 403)에 없는 코드는 고정 코드 `ENGINE_INVARIANT` 500으로 응답한다. 이 경로에서는 나오지 않는다.
6. **`kind[]=` 같은 배열·해시 쿼리 값**은 문자열이 아니므로 해당 필드 오류(`KIND`·`ID` 등)다.
7. 경로의 `:id`는 `/[^\/]+/`로 받아 형식 오류(`1.5`, `abc`)가 라우팅 404가 아니라 컨트롤러의 400 `ID`가 되게 했다.
8. BUSY 재시도는 `EngineGateway.with_busy_retry`를 그대로 불렀다(게이트웨이 변경 없음). 서비스 `guarded`는 시도마다 `wms.system_fault`를 남긴다(계약 2절이 수용한 동작). IN03-27이 2건을 확인한다.

## 7. 되돌림 확인

핵심 수정을 하나씩 되돌리고(`app/wms` 파일을 임시 수정, 시험 실행, `git`으로 원복) 관련 시험이 실패하는지 확인했다. 원복 뒤 작업 트리는 깨끗하다(`git status` 변경 없음).

|되돌린 수정|실패한 시험(시험 ID 또는 시험 묶음)|
|---|---|
|오류 매핑 표에서 `EVIDENCE_STATE`·`EVIDENCE_SOURCE_CONFLICT`·`SELF_APPROVAL` 제거|IN03-21·23·24·25·30·32·37·44, `error_mapper_test`(7건)|
|"권한 없음 → 404" 변환 제거(항상 403)|IN03-16·17·22·28·36·43(7건)|
|등록 대상 사전 조회 제거|IN03-36·42(3건)|
|재현 판정 제거(승인·취소)|IN03-23·24·44(2건)|
|승인 전 사전 검사 추가(M2 회귀: 해당 역할 없으면 404)|IN03-14·16·17·28·36·41(6건)|
|감사 조회의 쌍 조건 제거|IN03-04·05·33·34·35(5건)|
|허용 목록 제거(`SELECT *`)|IN03-04·33(오류 1건 포함)|
|알 수 없는 키 허용(`UNKNOWN_PARAM` 제거)|IN03-06·12|
|legacy 차단 제거|IN03-19|
|BUSY 재시도 제거|IN03-30|

시험표의 되돌림 목록은 "오류 매핑 제거 → IN03-14·21·24"였다. IN03-14는 이미 있던 `DENIED`→403 표에 의존해 새 표 제거로는 실패하지 않고, 대신 사전 검사 추가(M2)를 되돌림으로 확인했다.

## 8. 미검증

- PostgreSQL 행 잠금, 두 연결 동시 승인·취소의 PostgreSQL 거동(P07). IN03-30·31은 SQLite 쓰기 잠금 시험이다.
- 실제 인증기관(AUTH-05)과 운영 인증. 시험은 `TestVerifier`만 쓴다.
- 운영 알림 채널: `wms.alarm`·`wms.business_rejection`은 이벤트와 로그까지만 확인했다. `EVIDENCE_SOURCE_CONFLICT` 감시 규칙은 구현하지 않았다.
- 다른 범위(Y) 재고로 만든 증빙의 원천 충돌(IN03-21의 세 번째 경우, IN03-37): Y 재고를 엔진으로 만들려면 별도의 전 과정 준비가 필요해 같은 쌍의 다른 등록자·내용 변경으로 대체했다. `same_source!`는 쌍을 따로 비교하지 않고 목적·구획·대상·수량·등록자만 비교한다.
- `EVIDENCE_ID_COLLISION`(500) HTTP 경로, 감사 조회의 대량 데이터 성능(쌍별 인덱스 없음, P08 미결), 시계·시간대 경계의 `occurred_at` 변환 외 사례.
- 컨트롤러 계층의 동시 승인: IN03-31은 서비스를 두 스레드에서 불렀다. HTTP 한쪽·서비스 한쪽의 실제 경합은 IN03-30이 확인한다.

## 9. 후속 제안

- 기존 경로 5xx 로그의 예외 메시지 제거(6절 3).
- 증빙 목록 조회 GET(Q11-B)는 화면 전 다음 작업으로 권고된 그대로 남는다.
- 쌍별 감사 인덱스는 P08 부하 측정에서 판단한다.

Wiki 참조: 운영지침·지식 지도. 갱신: 재고실사·권한관리·개발현황·로드맵·미결사항·log.md.
