---
id: ADR-DEV-025
project: PRJ-001
status: approved
date: 2026-12-22
scope: LLM-01 도착 등록 제안 서버의 저장·인증·정책·오류 (2026-12-22 승인)
---
# LLM 제안은 기존 DB의 제안 표 1개에 두고, 제안 전용 정책이 엔진 트랜잭션 안에서 한 번만 소비한다

**2026-12-22 사용자가 결정 카드에서 "둘 다 승인하고 LLM-01 시작"을 골라 승인했다.** 범위는 A1~A9와 아래 DDL 1개 파일의 추가·적용이다. [결정 001](PRJ-001-LLM-Input-Decision-001.md)에서 승인된 설계 5건을 실제 코드에 맞춰 구체화했다. 이번에 새로 승인된 것은 물리 스키마, 적용 방법과 아래 A1~A9의 세부 규칙이다. 근거는 [설계서 §9](../20-spec/PRJ-001-LLM-Input-Plan.md), [작업서](../40-tasks/PRJ-001-LLM-Plan.md), [LLM-00 결과서](../50-results/PRJ-001-LLM-00-result.md)다. 범위는 SQLite, 합성 데이터 시연, 도착 등록(`ARRIVAL_REGISTER`) 한 Action이며 복잡도는 LEVEL 1이다.

## 결정

|번호|결정|기각한 대안과 이유|
|---|---|---|
|A1 저장 위치|`app/prj001/db/17_llm_proposal.sql` 파일 1개를 새로 만들고 `Wms::EngineSchema::FILES` 끝에 넣는다. 표 1개, 인덱스 3개, 트리거 없음|WMS 쪽 별도 폴더: 같은 DB의 `be_doc_request`·`wms_user`를 참조하는데 DDL 기준이 둘로 나뉜다. `16_auth`도 같은 위치에 있다|
|A2 인스턴스 식별|서버가 기동할 때마다 새 `instance_id`(UUID)를 만들어 제안에 적는다. 값이 현재 서버와 다른 대기 제안은 실행할 수 없다|설정으로 정하는 환경 ID: DB를 설정과 함께 복사하면 구분하지 못하고, 끄기→켜기 때 과거 제안이 되살아난다|
|A3 자격 종류|`Principal`에 필수 항목 `credential`(`SESSION`·`API`·`MCP`)을 넣는다. 기본값이 없어 빠뜨리면 예외가 난다|`channel`로 구분: 감사 채널과 인증 수단은 뜻이 다르다|
|A4 공통 거절|`Api::BaseController`가 인증 직후 `API`만 허용한다. MCP 전용 컨트롤러만 `MCP`를 허용한다. 엔진 게이트웨이도 `MCP`를 거절한다|경로마다 검사: 새 경로에서 빠뜨리면 열린다|
|A5 시연 검증기|환경변수에 토큰의 SHA-256만 두는 로컬 검증기를 쓴다. 이 검증기는 `MCP` 자격만 만든다|공유 토큰: 제안자를 구분할 수 없다. `TestVerifier`: 시험 환경 전용이다|
|A6 소비|`Wms::ProposalExecutionPolicy`가 `begin_attempt!`에서 검토값을 다시 비교하고 `record_success!`에서 1건만 갱신한 뒤 상위 감사를 호출한다|엔진 분기 추가: 훅으로 충분하다. 트랜잭션 밖 비교: 결정 001과 R17에서 기각했다|
|A7 만료·무효화|청소 작업 없이 시각과 `instance_id`로 유효 상태를 계산하고, 다음 쓰기 때 행에 반영한다|주기 작업·기동 시 일괄 갱신: 콘솔이나 rake 실행도 대기 건을 지우게 된다|
|A8 DB 한정|제안 기능은 SQLite에서만 켜진다. PostgreSQL이면 기동을 거부한다|PostgreSQL 동시 지원: 비교 뒤 다른 거래가 커밋되는 틈을 막는 잠금 설계가 따로 필요하다|
|A9 로그|제안 기능이 켜지면 로그 수준을 `info` 이상으로 올린다|현행 유지: 개발 환경의 debug SQL 로그에는 요청키와 입력이 그대로 남는다|

결정 001에 따라 이미 기각된 안도 유지한다. 무상태 서명 토큰은 개별 취소와 대기 상한을 보장하지 못한다. `agent_id`에 제안자를 넣는 안은 대행자와 제안자의 뜻이 달라 쓰지 않는다. 완료 추적은 결과 ID로 충분하므로 새 감사 `kind`도 만들지 않는다.

## 물리 스키마

아래는 `17_llm_proposal.sql`에 그대로 옮긴 원문이다.

```sql
-- PRJ-001 LLM-01 | ADR-DEV-025. SQLite STRICT. Loaded right after 16_auth.sql. No trigger (ADR-DEV-004).
-- *_at = integer UTC milliseconds. TTL (30 min), pending limit (20) and the basis re-check live in the WMS services.
CREATE TABLE llm_proposal (
 proposal_id TEXT NOT NULL PRIMARY KEY CHECK(length(proposal_id)=34 AND substr(proposal_id,1,2)='p_' AND substr(proposal_id,3) NOT GLOB '*[^0-9a-f]*'),
 instance_id TEXT NOT NULL CHECK(length(instance_id)=36),
 proposer_id INTEGER NOT NULL REFERENCES wms_user(user_id),
 warehouse_id INTEGER NOT NULL REFERENCES warehouse(warehouse_id),
 owner_id INTEGER NOT NULL REFERENCES party(party_id),
 action_code TEXT NOT NULL CHECK(action_code IN ('INBOUND_REGISTER','ARRIVAL_REGISTER','INSPECTION_REGISTER','RECEIPT_CONFIRM')),
 proposal_channel TEXT NOT NULL CHECK(proposal_channel='MCP'),
 submission_id TEXT NOT NULL CHECK(length(submission_id) BETWEEN 1 AND 100 AND submission_id NOT GLOB '*[^A-Za-z0-9_-]*'),
 request_key TEXT NOT NULL UNIQUE CHECK(length(request_key) BETWEEN 1 AND 100 AND request_key NOT GLOB '*[^A-Za-z0-9_-]*'),
 input_version INTEGER NOT NULL CHECK(input_version>0),
 input_json TEXT NOT NULL CHECK(json_valid(input_json)),
 preview_json TEXT NOT NULL CHECK(json_valid(preview_json)),
 business_day TEXT NOT NULL CHECK(business_day GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
 status TEXT NOT NULL CHECK(status IN ('PENDING','CONFIRMED','CANCELLED','EXPIRED')),
 created_at INTEGER NOT NULL CHECK(created_at>0),
 expires_at INTEGER NOT NULL,
 processed_at INTEGER,
 processed_by INTEGER REFERENCES wms_user(user_id),
 reason_code TEXT CHECK(reason_code IN ('USER_CANCEL','BASIS_CHANGED','INSTANCE_ENDED','TTL')),
 doc_request_id INTEGER REFERENCES be_doc_request(request_id),
 command_id INTEGER REFERENCES command_receipt(command_id),
 UNIQUE(proposer_id,submission_id),
 CHECK(expires_at>created_at),
 CHECK(processed_at IS NULL OR processed_at>=created_at),
 CHECK((status='PENDING')=(processed_at IS NULL)),
 -- only the proposer confirms or cancels; system transitions carry no user
 CHECK((processed_by IS NOT NULL)=(status='CONFIRMED' OR (status='CANCELLED' AND reason_code IS 'USER_CANCEL'))),
 CHECK(processed_by IS NULL OR processed_by=proposer_id),
 CHECK((status IN ('CANCELLED','EXPIRED'))=(reason_code IS NOT NULL)),
 CHECK((status='EXPIRED')=(reason_code IS 'TTL')),
 CHECK(status<>'EXPIRED' OR processed_at>=expires_at),
 CHECK(status<>'CONFIRMED' OR processed_at<expires_at),
 -- a confirmed row names exactly one result, of the kind its action creates
 CHECK((doc_request_id IS NOT NULL)=(status='CONFIRMED' AND action_code<>'RECEIPT_CONFIRM')),
 CHECK((command_id IS NOT NULL)=(status='CONFIRMED' AND action_code='RECEIPT_CONFIRM'))
) STRICT;
CREATE UNIQUE INDEX uq_llm_proposal_doc ON llm_proposal(doc_request_id) WHERE doc_request_id IS NOT NULL;
CREATE UNIQUE INDEX uq_llm_proposal_command ON llm_proposal(command_id) WHERE command_id IS NOT NULL;
CREATE INDEX ix_llm_proposal_pending ON llm_proposal(proposer_id,status,expires_at);
```

- `action_code`는 승인된 반입 4종(Q6)을 모두 허용한다. SQLite는 CHECK만 바꿀 수 없어 LLM-04 때 표를 다시 만들어야 하기 때문이다. 실제로 여는 Action은 서비스의 고정 목록이 정하며 LLM-01은 `ARRIVAL_REGISTER`뿐이다.
- 작업서 §4.1의 `environment_id`는 뺐다. A2의 `instance_id`가 다른 서버로 복사된 대기 제안까지 막고, 운영 환경은 기동 단계에서 거부한다.
- 작업서 §4.1의 `client_label`도 뺐다. 검증할 출처가 없는 값이고 화면과 판정에 쓰지 않는다.
- 메일 원문은 저장하지 않는다. AI 메모 열은 LLM-02의 화면 범위에서 필요성을 다시 판단한다.

### 모델 영향

|대상|영향|
|---|---|
|EX-007 28표 78행|변화 없음. 엔진 시험은 DDL 파일 이름을 직접 나열하며 17번을 읽지 않는다|
|통합 ERD|구현 때 WMS 서비스 표 1개를 추가로 기록한다. 업무 엔터티 28개는 그대로다|
|기존 표·열·인덱스|변경 없음|
|PostgreSQL `db_pg`|이번에는 번역본을 만들지 않는다(A8). `PgBundle::ENGINE`이 `EngineSchema::FILES`와 같은 구성이라는 주석은 구현 때 차이를 적어 고친다|

## 적용과 되돌리기

|대상|방법|
|---|---|
|새 시연 DB, 시험 DB|`EngineSchema.load!`가 16번 다음에 17번을 읽는다. 별도 작업이 없다|
|기존 시연 DB|새 rake 작업 `wms:llm:install`을 한 번 실행한다. 표가 이미 있으면 아무것도 하지 않는다. 없으면 `VACUUM INTO`로 백업하고, 한 트랜잭션에서 17번만 실행한 뒤 외래키, 무결성, 기존 표의 행 수를 대조한다. 실패하면 전체를 롤백한다|
|데이터가 있는 DB|01~16번 초기화 파일을 다시 실행하지 않는다|
|되돌리기|먼저 `WMS_LLM_PROPOSE`를 끄고 재기동한다. 표는 남겨 두어도 기존 기능에 영향이 없다. 확정 행이 있으면 감사 연결이 사라지므로 표를 지우지 않는다. 확정 행이 없을 때만 사용자 확인 뒤 표를 제거한다|

`auth_upgrade.rb`와 같은 백업·검증 절차를 따르지만, 새 표만 추가하므로 기존 표를 다시 만들지 않는다.

## 인증과 기동 조건

1. `WMS_LLM_PROPOSE=1`일 때만 켜진다. 다음 중 하나라도 어기면 서버가 뜨지 않는다. 환경이 development 또는 test, `WMS_AUTH_MODE=user`, `WMS_DEV_LOGIN=1`, SQLite, 올바른 토큰 매핑. 운영 환경에 `WMS_LLM_PROPOSE=1`이나 토큰 매핑이 있으면 기동을 거부한다.
2. `WMS_LLM_TOKENS`는 `{"demo-operator": "<토큰의 SHA-256 16진수 64자>"}` 형식의 JSON이다. 빈 값, 형식 오류, 중복 사용자, 중복 해시는 거부한다. 서버 설정에는 토큰 원문이 없다. rake 작업 `wms:llm:token`이 무작위 토큰과 해시를 한 번 출력하며 파일로 저장하지 않는다. 원문은 MCP 설정의 환경변수에만 둔다.
3. 폐기는 매핑에서 지우고 재기동하는 것이다. 사용자 비활성과 권한 회수는 매 요청 DB에서 확인하므로 즉시 적용된다. 토큰 자체의 유효기간은 두지 않는다.
4. 검증기는 발급자를 `urn:wms:dev`로 고정하고 `MCP` 자격만 돌려준다. `Authenticator`는 `API`와 `MCP`만 받아들이며 종류가 없거나 모르는 값이면 401이다. `SESSION`은 `DevLogin.principal_for`에서만 만든다.
5. MCP 경로는 `request.remote_addr`가 루프백일 때만 열리며 그 밖에는 404다. 기능이 꺼져 있을 때도 404다.
6. 시연 DB라는 별도 표식은 없다. 개발 환경, 개발 로그인, `urn:wms:dev` 발급자의 활성 사용자라는 세 조건으로 대신한다.

## 발행

1. MCP 자격, 허용 필드, 자료형, 중복 JSON 키를 검사한다. `request_key`, `business_day` 등 서버 값이 들어오면 `UNKNOWN_PARAM`이다. 예정행이 null이면 `PLAN_REQUIRED`다.
2. `ExecutionPolicy#call`로 해당 창고·화주의 `ARRIVAL_REGISTER` 권한을 확인한다. 권한이 없으면 기존 `record_denied!`로 `DENIED` 1건을 남긴다(채널 API).
3. 한 트랜잭션에서 순서대로 처리한다. 같은 `submission_id`를 먼저 찾고, 만료·종료된 대기 행을 정리하고, 유효 대기가 20건이면 `PROPOSAL_LIMIT`로 거절한다. 그다음 검토값을 계산해 저장한다. BUSY면 전체를 다시 한다.
4. 같은 `submission_id`에 같은 정규화 입력이면 기존 상태를 200으로 돌려주고, 다르면 `REQUEST_CONFLICT`다. 만료 시각은 늘리지 않는다.
5. 검토값에는 업무일, 도크 번호·유형, 행별 상품번호·상품코드·상품명·기준단위, LOT 번호, 예정행의 개정 번호와 예정·누계·이번·잔량이 들어간다. 같은 예정행의 줄은 합산한다. 수량은 소수 3자리로 반올림한 십진 문자열이다(ADR-DEV-005).

## 확정과 취소

1. `POST /ui/proposals/:id/confirm`과 `/cancel`은 `Ui::BaseController` 아래에 둔다. 본인 세션과 CSRF가 필요하며, `Authorization` 헤더가 함께 오면 403으로 거절한다. 타인 제안은 404다. 폼의 다른 값은 읽지 않는다.
2. LLM-01에는 제안 화면이 없으므로 성공하면 기존 `/ui/inbound`로 303 이동하고 결과 문구를 보인다. 실패하면 고정 코드와 문구를 최소 응답으로 돌려준다. 결과 화면은 LLM-02에서 바꾼다.
3. 게이트웨이의 `arrival_register`에 서버가 만든 제안 문맥을 넘긴다. user 모드가 아니거나 자격이 `SESSION`이 아니면 엔진 호출 전에 중단한다(N1). BUSY 재시도마다 정책을 새로 만든다(E6).

|훅|제안 정책이 하는 일|
|---|---|
|`call`|상위 권한 판정만 한다. 제안을 읽거나 바꾸지 않는다(N2)|
|`begin_attempt!`|상위 검사 뒤 같은 연결에서 제안 행을 읽는다. 제안자, 범위, Action, 요청키, 저장 입력이 맞아야 한다. 대기 행이면 만료·인스턴스를 확인하고 검토값을 다시 계산해 저장값과 전체를 비교한다. 확정 행이면 원본 결과가 있는지 확인하고 재현 후보로 둔다|
|`authorize_replay!`|상위 검사 뒤 확정 상태와 결과 종류·ID가 정확히 같은지 확인한다. 대기인데 결과가 있으면 내부 불일치로 중단한다|
|`record_replay!`|상위 그대로 쓴다|
|`record_success!`|대기·미만료·같은 인스턴스·같은 제안자·같은 요청키 조건으로 `CONFIRMED`와 결과 ID를 갱신한다. 정확히 1건이 아니면 예외를 내고, 1건이면 상위 `record_success!`를 한 번 호출한다|

4. `PROPOSAL_CHANGED`로 롤백된 뒤에는 별도 트랜잭션에서 대기 행만 `CANCELLED / BASIS_CHANGED`로 바꾼다. 값이 우연히 되돌아와도 과거 제안을 쓸 수 없게 하기 위해서다. 롤백과 이 갱신 사이에 같은 사용자가 다시 확정하면 검토값 비교를 한 번 더 거친다.
5. 취소는 엔진을 부르지 않는 조건부 갱신 1건이다. 같은 취소를 다시 보내면 기존 결과를 알린다. 취소 이력은 제안 행의 처리자, 시각, 사유로 남긴다.
6. 확정된 제안의 결과 재현에는 `instance_id`와 만료를 검사하지 않는다. 새 업무가 생기지 않으며, 재기동 뒤에도 응답 유실을 복구해야 하기 때문이다. 현재 권한과 최초 실행자 검사는 그대로 적용한다.

## 오류

신규 예외 `Wms::ProposalError`는 `BusinessEngine::Error`를 상속한다. 그래야 게이트웨이가 시스템 장애로 오분류하지 않는다. `RecordNotUnique`와 `ActiveRecord::Rollback`은 쓰지 않는다.

|코드|HTTP|뜻|
|---|---:|---|
|`PROPOSAL_CHANGED`|409|제안 뒤 검토값이나 업무일이 바뀜. 다시 제안|
|`PROPOSAL_CANCELLED`|409|본인 취소, 기준 변경 또는 서버 재기동으로 종료됨|
|`PROPOSAL_CONFIRMED`|409|이미 확정된 제안을 취소하려 함|
|`PROPOSAL_EXPIRED`|410|발행 후 30분 경과|
|`PROPOSAL_LIMIT`|409|유효 대기 20건|
|`REQUEST_CONFLICT`|409|같은 `submission_id`에 다른 내용(기존 코드)|
|`PROPOSAL_BROKEN`|500|제안과 결과의 불일치, 잘못된 정책 주입. 외부에는 기존 고정 코드 `ENGINE_INVARIANT`|

그 밖의 업무 오류는 엔진의 기존 코드와 상태를 그대로 쓴다.

## 바뀌지 않는 것

- 엔진 소스 `app/prj001/lib`를 고치지 않는다. 훅 5개와 호출 순서로 요구를 모두 충족한다.
- 기존 DDL 01~16번, EX-007 기준값, 실시간 검산, `Roles::MAP`과 정책 버전, 감사 조회 응답을 유지한다.
- 이 ADR은 LLM-02 이후, 운영 인증(AUTH-05), PostgreSQL 적용을 승인하지 않는다.

## 경계 / 알려진 결과

- 서버를 재기동하면 대기 제안이 모두 무효가 된다. 30분짜리 시연 제안이라 다시 제안하는 비용이 작다고 보았다. Puma를 여러 프로세스로 띄우면 프로세스마다 인스턴스가 달라 확정이 거절될 수 있으므로 현재 설정인 단일 프로세스를 전제로 한다.
- SQLite 설정은 `default_transaction_mode: immediate`다. 엔진 트랜잭션이 쓰기 잠금을 얻고 시작하므로 `begin_attempt!`의 비교 뒤 커밋까지 다른 쓰기가 끼어들지 못한다. 이 성질은 PostgreSQL에 적용되지 않는다. PostgreSQL에서는 비교와 `inbound_line` 행 잠금 사이가 비므로 잠금 순서(업무일 → 예정행)와 함께 다시 설계한다.
- 도크 이름 열은 현행 스키마에 없다. 위치 유형과 번호로 "입고장 1"처럼 표시한다. 단위 환산표도 없으므로 상자를 낱개로 바꾸는 제안은 받지 않고 기준단위 수량만 받는다.
- 서버는 유효하지만 틀린 상품·LOT 선택을 알아낼 수 없다. 사람이 확정 화면에서 원문과 대조한다(T18).
- 로그인된 브라우저를 다른 자동화 도구가 조작하면 사람의 확정을 보장할 수 없다. 시연 전에 그런 도구를 끈다.
- 제안 행은 감사 행을 보존하는 동안 함께 보존한다. 자동 삭제는 만들지 않는다.

## 승인 기록

|번호|질문|답(2026-12-22)|
|---|---|---|
|1|ADR-DEV-025의 A1~A9를 승인하는가(재기동 시 대기 제안 무효 포함)|승인|
|2|DDL을 `app/prj001/db/17_llm_proposal.sql`로 추가하고 새 DB와 기존 시연 DB에 적용하는 것을 승인하는가|승인|

## 추가 결정 (2026-12-23, 사용자 "둘 다 보완")

위 승인 내용은 그대로 두고 두 가지를 더한다. 근거와 시험은 [후속 보완 결과](../50-results/PRJ-001-LLM-05-Safeguard-result.md)에 있다.

1. 도착 제안의 예정행에 이미 도착이 있으면 확정 때 사람의 확인을 한 번 더 받는다. 확정 경로는 이 확인란(`rechecked`) 하나만 폼에서 더 읽는다. 확인이 없으면 `RECHECK_REQUIRED`(422)로 멈추고 제안은 대기로 둔다. 업무 규칙의 거절이 아니며 DB 변경은 없다.
2. MCP 안내와 조회 도구 설명에 메일 속 조회 지시를 따르지 말고 먼저 물으라고 적는다. 이 문구는 권한 검사를 대신하지 않는다.

## 추가 결정 (2026-12-23, 남은 차단 항목)

사용자가 "미결사항 중 쉬운 것부터 해결"을 요청하고 다른 단위는 "서버가 거절"을 선택했다. 세부 방식은 구현하며 정했다. 근거와 시험은 [LLM-06 결과](../50-results/PRJ-001-LLM-06-result.md)에 있다. DB 변경은 없다.

1. 똑같은 행, LOT가 있는 상품의 LOT 없는 도착 줄, 상품·수량이 모두 같은 기존 예정도 위 1번처럼 사람의 확인을 받는다. 확인란(`rechecked`)의 값은 화면에 보인 경고의 지문이며, 지금 경고와 다르면 `RECHECK_REQUIRED`로 멈춘다.
2. 제안의 행은 원문 단위(`source_unit`)를 함께 받는다. 기준단위와 다르면 `UNIT_MISMATCH`(422), 형식이 틀리면 `UNIT`(400)으로 거절하고 저장하지 않는다. "개"는 EA로 본다. 원문에 단위가 없으면 null이며 거절하지 않는다. 이 값은 저장하지 않는다.

## 추가 결정 (2026-12-23, 두 번째 미결사항 정리)

사용자가 결정 카드에서 선택했다. 근거와 시험은 [OPEN-01 결과](../50-results/PRJ-001-OPEN-01-result.md)에 있다. DB 변경은 없다.

1. 원문에 단위가 없다고(`source_unit` null) 보낸 줄도 확정 전에 사람의 확인을 받는다. 바로 위 2번의 "저장하지 않는다"에 예외를 둔다. 그런 줄의 번호만 `input_json`의 `no_unit`에 남기고 엔진에는 넘기지 않는다. 항목을 아예 보내지 않은 API 호출은 경고하지 않는다. MCP 도구에서는 필수 항목이다.
2. 다른 창고·화주의 번호는 없는 번호와 똑같이 404 `NOT_FOUND`로 답한다.
3. 같은 예정을 찾는 기간은 제한하지 않고, LOT 경고는 상품 기준으로 두며, 상품·거래처·LOT를 정확히 일치하는 값으로 찾는 조회를 유지한다.
