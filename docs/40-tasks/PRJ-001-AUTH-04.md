---
project: PRJ-001
id: AUTH-04
status: ready
date: 2026-12-17
baseline: 9195e67
database: SQLite (PostgreSQL 미실행)
---
# AUTH-04 · 권한 표·ExecutionPolicy·엔진 연결 구현 작업서

[승인 D6~D15](../30-decisions/ADR-DEV-014-AUTH-04.md) · [D1~D5](../30-decisions/ADR-DEV-013-AUTH-Policy.md) · [AUTH-02 물리 설계](../25-model/PRJ-001-AUTH-02.md) · [AUTH-03 엔진 연결 설계](../20-spec/PRJ-001-AUTH-03.md) · [인수 기준 AT01~21](PRJ-001-AUTH-03-tests.md) · [독립 검토 AU-01~10](../70-review/claude/PRJ-001-AUTH-02-Design-Review-001.md) · [DDL 초안과 격리 검사](../../app/labs/auth04/)

목표는 승인된 권한 모델을 SQLite 실행본(`app/prj001`)과 Rails 앱(`app/wms`)에 실제로 넣고, 성공 근거와 업무 변경이 같은 트랜잭션에서 커밋·롤백되는 것을 Ruby 통합 시험으로 증명하는 것이다. 완료 기준은 `ruby bin/check.rb` 통과와 아래 시험 표의 실행 결과다.

## 0. 범위

|포함|제외|
|---|---|
|DDL: `16_auth.sql` 신규, `15_count_evidence.sql`에 D8 열|트리거(D10), Rails migration, A7 엔진 7표·EX-007 시나리오 변경|
|엔진: ExecutionPolicy 호출 지점 5곳, 승인 근거 열 조회·소비|새 업무 시나리오, 승인 YAML·해시 변경|
|Rails: 인증 모드, 검증기 인터페이스와 시험용 검증기, Principal, ExecutionPolicy, 사용자·권한 관리, 증빙 서비스, 최초 관리자 명령|실제 인증기관(AUTH-05), 증빙·관리 HTTP 경로와 화면, AI 연결|
|기존 SQLite 파일 업그레이드 점검·적용 명령|운영 데이터 이관 실행, PostgreSQL(P07·P08)|
|시험: 엔진 `auth_test.rb`, Rails 단위·통합, harness.yml 등록|P09-02 반입 업무 API(별도 작업)|

정책이 이 문서와 ADR에 없으면 구현하지 말고 질문으로 남긴다(예: CHECK_DISPOSE의 PASS·DAMAGE·WRONG_PICK 역할은 아직 없다. user 모드에서는 거절한다).

## 1. 단계와 커밋

단계마다 `ruby bin/check.rb`를 통과시키고 커밋한다. 여러 파일을 한꺼번에 고칠 때는 `PRJ001_HOOK_TESTS=0`으로 편집 훅 시험을 끄고 단계 끝에 전체 검사를 돌린다.

|단계|내용|주요 파일|
|---|---|---|
|A|DDL과 로더|`app/prj001/db/15_count_evidence.sql`, `app/prj001/db/16_auth.sql`(신규), 15를 읽는 모든 로더|
|B|엔진 호출 계약|`app/prj001/lib/business_engine.rb`, `documents.rb`, `receipt_document.rb`, `count_evidence.rb`, `execution_policy.rb`(신규)|
|C|Rails 인증·정책·관리|`app/wms/lib/wms/auth/*`(신규), `execution_policy.rb`, `user_admin.rb`, `evidence_service.rb`, `engine_gateway.rb`, `access_policy.rb`, `error_mapper.rb`, `api/base_controller.rb`, `config/initializers/wms.rb`, `bin/wms_bootstrap`(신규)|
|D|업그레이드 명령|`app/prj001/bin/auth_upgrade.rb`(신규)|
|E|시험·문서|`app/prj001/test/auth_test.rb`, `app/wms/test/**`, `harness.yml`, 결과서·일지·진행 현황·ERD 생성본|

## 2. 단계 A · DDL

### 2.1 `16_auth.sql` 신규

[16_auth.draft.sql](../../app/labs/auth04/16_auth.draft.sql)을 그대로 옮긴다(머리 주석의 Target path 줄만 정리). 내용 요약:

- `wms_user`: PK user_id, UK(issuer, subject), ACTIVE/DISABLED와 disabled_at 정합 CHECK.
- `scope_grant`: 사용자·창고·화주 FK, role_code 대문자·밑줄 1~40자, 자기 부여 금지, 회수 시각·회수자 동시 기록, UK(grant_id, user_id, warehouse_id, owner_id), 부분 UK `uq_grant_open`.
- `auth_audit`: AUTH-02 열 + `doc_request_id`(D7). kind 13종(BOOTSTRAP, USER_CREATED/DISABLED/ENABLED, GRANTED, REVOKED, REGISTERED, CANCELLED, APPROVAL_COMMITTED, APPROVER_RECHECK, COMMAND_COMMITTED, REPLAY_ALLOWED, DENIED). 복합 FK(grant_id, checked_user_id, warehouse_id, owner_id). 성공·재현은 명령·전표 중 정확히 하나. 부분 UK 4개(uq_approval_origin, uq_command_origin, uq_doc_origin, uq_bootstrap)와 조회 인덱스 2개.
- `v_auth_errors`: D10 변경 탐지 뷰 8종. 정상 상태에서는 0행이어야 한다.

### 2.2 `15_count_evidence.sql` 수정(D8)

`approved_by` 다음 줄에 열을, `UNIQUE (issuer,source_ref),` 다음에 제약을 넣는다. 기존 CHECK는 바꾸지 않는다.

```sql
  approved_grant_id INTEGER,
  ...
  FOREIGN KEY (approved_grant_id,approved_by,warehouse_id,owner_id)
    REFERENCES scope_grant(grant_id,user_id,warehouse_id,owner_id),
  CHECK (approved_grant_id IS NULL OR approved_by IS NOT NULL),
```

머리 주석에 `ADR-DEV-014 D8`과 "16_auth.sql과 항상 함께 적재"를 적는다. approved_grant_id NULL 승인은 legacy 행이다. DB는 허용하고 user 모드 정책이 거절한다.

### 2.3 로더

SQLite는 FK 부모 표가 없으면 자식 표에 대한 모든 쓰기를 거절한다(NULL 값이어도 `no such table`, 격리 검사에서 확인). 15를 읽는 곳은 바로 뒤에 16을 읽어야 한다.

- `app/wms/lib/wms/engine_schema.rb` FILES에 `16_auth` 추가
- `app/prj001/test/p06_test.rb`, `outbound_policy_test.rb`, `count_evidence_test.rb`의 적재 목록
- `tools/schema_erd.py` FILES 추가 후 `docs/25-model/PRJ-001-SQLite-Schema-ERD.md` 재생성(`--check` 통과)
- `app/labs/auth02*`, `app/labs/auth03`은 과거 자료다. 고치지 말고 재실행 결과만 결과서에 적는다.

완료 조건: `ruby bin/check.rb` 통과, EX-007 28표·78행 그대로, `SELECT count(*) FROM sqlite_master WHERE type='trigger'`가 0.

## 3. 단계 B · 엔진 호출 계약(D9)

### 3.1 정책 계약 `app/prj001/lib/execution_policy.rb`(신규)

```ruby
module BusinessEngine
  # D9. authorize: 자리에 들어오는 요청 단위 객체의 계약. 엔진은 역할 이름과 인증기관을 모른다.
  # resource는 :command(COMMAND_RECEIPT) 또는 :document(BE_DOC_REQUEST).
  module ExecutionPolicy
    HOOKS = %i[call begin_attempt! authorize_replay! record_replay! record_success!].freeze
    def self.wrap(authorize)            # Executor.call 진입에서 한 번
      return authorize if HOOKS.all? { |m| authorize.respond_to?(m) }
      raise Error, "POLICY" unless authorize.is_a?(Proc)
      Legacy.new(authorize)
    end

    # 기존 lambda 시험과 legacy(공용 토큰) 모드 전용. 추가 검사와 감사가 없다.
    class Legacy
      def initialize(fn) = @fn = fn
      def call(code, scope) = @fn.call(code, scope)
      def begin_attempt!(_code, _resource, _scopes) = nil
      def authorize_replay!(_resource, _row, _scopes) = nil
      def record_replay!(_resource, _row) = nil
      def record_success!(_resource, _row, _scopes) = nil
      def legacy? = true
    end
  end
end
```

`verify_approval!`은 기존 `approval:` 인자로 넘긴다(`approval: policy.method(:verify_approval!)`). 엔진 계약은 바꾸지 않는다.

### 3.2 호출 지점

|위치|변경|
|---|---|
|`Executor.call`|`authorize = ExecutionPolicy.wrap(authorize)` 후 기존 분기. `batch`와 `ReceiptDocument.process`도 같은 객체를 넘긴다. 배치는 문서마다 begin_attempt!가 새 시도 번호를 만든다.|
|`Executor#execute`|아래 순서. 기존 `uid`, 업무일, 잠금, `verify` 순서는 유지|
|`Executor#execute` rescue RecordNotUnique|실패 트랜잭션이 끝난 뒤 **새 트랜잭션**에서 begin_attempt! → authorize_replay! → replay → record_replay!. 요청 UK 충돌이 아니면(기존 행 없음) 재현하지 않고 다시 raise한다.|
|`Documents#transact`|같은 순서, resource `:document`, 행은 BeDocRequest, scopes `[@scope]`|
|`ReceiptDocument`|`execute` 상속. scopes는 `@scopes.uniq`(DOCUMENT_SCOPE로 한 쌍)|
|`approved_actor(facts)`|facts에 `"command_id"=>@cmd&.command_id`를 더해 approval에 넘긴다. 반환값 검사는 그대로|

```ruby
def execute(plan)
  scopes = execution_scopes                      # Executor: [@scope], ReceiptDocument: @scopes.uniq
  ActiveRecord::Base.transaction do
    @policy.begin_attempt!(@code, :command, scopes)          # 현재 사용자·부여를 캐시 없이 다시 읽음
    existing = CommandReceipt.find_by(@key)
    if existing
      @policy.authorize_replay!(:command, existing, scopes)  # 해시 비교 전에 최초 실행자 확인
      result = replay(existing)
      @policy.record_replay!(:command, existing)
      next result
    end
    @cmd = CommandReceipt.create!(**@key, command_id: uid, payload_hash: @hash)
    ...                                                       # 기존 업무 처리와 result_data 저장
    @policy.record_success!(:command, @cmd.reload, scopes)   # 실패하면 예외 → 전체 롤백
    result
  end
rescue ActiveRecord::RecordNotUnique
  replay_after_conflict(CommandReceipt, :command) || (collision if ...; raise)
end
```

`@policy`는 `run`에서 받은 authorize(래핑된 객체)다. 정책 메서드가 거절하면 `Error "DENIED"`를 던진다. 거절 사유(NOT_ORIGIN, GRANT_REVOKED 등)는 정책 객체 안에 남기고 외부 코드는 DENIED 하나로 둔다.

### 3.3 `CountEvidenceStore`

- `approve(id, approver_id:, permission:, grant_id: nil, now_ms:)`: UPDATE에 `approved_grant_id=?`를 같이 쓴다. grant_id 생략은 legacy 경로(기존 시험)다.
- `lookup`: `approved_grant_id: r[:approved_grant_id]` 추가. `stored_count_evidence`의 `ev==stored` 대조는 그대로 둔다.
- `consume!(..., approved_grant_id:)`: WHERE에 `approved_grant_id IS ?`(NULL 안전 비교)를 추가한다. 호출부 두 곳(`restrictions.rb`, `outbound_changes.rb`)은 `ev[:approved_grant_id]`를 넘긴다.
- `allowed?`: `ActiveRecord::ActiveRecordError`는 false로 바꾸지 말고 다시 던진다(AT15, BUSY와 거절 구분). 그 외 예외만 false.

### 3.4 단계 B 시험 `app/prj001/test/auth_test.rb`(신규)

엔진만으로 검증한다. 시험용 정책 객체(기록용 가짜 구현)를 쓰고 Rails를 부르지 않는다. 메모리 SQLite, 15·16 적재.

|ID|시나리오|기대|
|---|---|---|
|EB01|신규 명령 정상|호출 순서 begin_attempt! → record_success! 1회, authorize_replay! 0회|
|EB02|record_success!가 예외|command_receipt·work_event·stock_ledger·stock_slice·count_evidence 변경 0, 예외 전파|
|EB03|완료 명령 재전송|begin_attempt! → authorize_replay! → record_replay!, 재고 변경 0|
|EB04|authorize_replay! 거절 + 다른 본문|DENIED. REQUEST_CONFLICT가 아님(해시 비교 결과 비노출)|
|EB05|RecordNotUnique 경합(두 연결, 파일 DB)|패자 트랜잭션 종료 후 새 트랜잭션에서 authorize_replay! 호출, 감사 UK 충돌은 재현하지 않음|
|EB06|Documents 4종·ReceiptDocument|resource와 scopes가 정확히 전달, 전표 1건당 record_success! 1회|
|EB07|lambda authorize|Legacy로 감싸져 기존 시험과 같은 결과|
|EB08|approved_grant_id 불일치 소비|EVIDENCE_STATE, 소비 0|
|EB09|permission 조회 중 DB 예외|approve가 예외를 다시 던짐(거절로 바꾸지 않음)|

기존 시험(engine, a7, p06 등)은 기대값을 바꾸지 않는다. 적재 목록과 호출 인자 추가만 허용한다.

## 4. 단계 C · Rails

### 4.1 인증 모드와 검증기(D14)

- `config/initializers/wms.rb`: `config.x.wms.auth_mode = ENV.fetch("WMS_AUTH_MODE", "legacy")`(legacy | user). 그 외 값은 기동 실패.
- `Wms::Auth::Verifier` 인터페이스: `verify(token) → {issuer:, subject:, expires_at:}` 또는 `Wms::Auth::Invalid`(401)·`Wms::Auth::Unavailable`(503).
- `Wms::Auth::TestVerifier`: test 환경에서만 생성 가능(다른 환경이면 예외). `ActiveSupport::MessageVerifier`로 서명한 iss·sub·aud·exp 토큰. 외부 gem 추가 없음. 시험 비밀값은 시험 코드 안에서 만들고 저장소·결과서에 쓰지 않는다.
- `Wms::Authenticator.call(request)`: user 모드에서 Bearer를 검증기로 확인 → (issuer, subject)로 ACTIVE `wms_user` 조회 → `Wms::Principal`. 미매핑·중지는 403. 자동 가입 없음.
- `Wms::Principal`: user_id, issuer, subject, channel(API), request_id. 불변. 토큰 원문을 담지 않는다.
- `Api::BaseController#authenticate!`: legacy는 현행 그대로. user는 Authenticator만 쓴다. user 모드에서 검증기가 설정되지 않았으면 503 AUTH_NOT_CONFIGURED. 공용 토큰으로 넘어가는 경로가 없어야 한다(AT02).
- 요청 본문의 actor_id, approver_id, approval, role, user_id 등은 기존 필드 허용 목록으로 400 UNKNOWN_PARAM 처리되는지 확인만 한다.

### 4.2 `Wms::ExecutionPolicy`(D9 구현체)

`Wms::ExecutionPolicy.new(principal:, action:, channel: "API")`. 역할 표는 `Wms::Roles::MAP`(코드, D2) 하나에 둔다.

```ruby
MAP = {
  "INBOUND"=>%w[INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER], "RECEIVER"=>%w[RECEIPT_CONFIRM],
  "RETURNER"=>%w[CUSTODY_RETURN], "COUNTER"=>%w[EVIDENCE_REGISTER], "SUPERVISOR"=>%w[EVIDENCE_APPROVE],
  "CANCELLER"=>%w[EVIDENCE_CANCEL], "COUNT_EXECUTOR"=>%w[SHORTAGE_COUNT], "LOSS_EXECUTOR"=>%w[CHECK_DISPOSE:MISSING],
  "VIEWER"=>%w[STOCK_READ], "AUDITOR"=>%w[LEDGER_READ AUDIT_READ], "USER_ADMIN"=>%w[USER_ADMIN]
}.freeze
POLICY_VERSION = "auth-v1:" + Digest::SHA256.hexdigest(JSON.generate(MAP))[0,12]
```

|메서드|동작|
|---|---|
|`call(code, scope)`|트랜잭션 밖 사전 검사. action과 code 일치, 사용자 ACTIVE, 해당 쌍에 action을 허용하는 미회수 부여 존재. true/false만 반환|
|`begin_attempt!(code, resource, scopes)`|트랜잭션 안. 새 attempt_id(UUID). 사용자 행과 부여 행을 user_id·grant_id 오름차순으로 다시 읽는다. 모든 scope에 대해 부여 1건을 골라 `@grants[pair]`에 고정. 실패 시 DENIED|
|`authorize_replay!(resource, row, scopes)`|user 모드: resource에 맞는 COMMAND_COMMITTED 행(command_id 또는 doc_request_id)을 찾는다. 없으면 NOT_ORIGIN, actor_id≠principal이면 NOT_OWNER, 창고·화주가 scopes와 다르면 SCOPE_CHANGED로 DENIED(D13)|
|`record_replay!(resource, row)`|REPLAY_ALLOWED 1행. 이번 시도 부여 번호|
|`record_success!(resource, row, scopes)`|COMMAND_COMMITTED 1행. actor=checked=principal, grant=이번 시도 부여, command_id 또는 doc_request_id. 같은 연결, 커밋 전|
|`verify_approval!(code, scope, facts)`|facts의 evidence_id로 `CountEvidenceStore.fetch`. approved_grant_id NULL이면 거절(legacy 승인). 그 부여 행이 미회수, 소유자=approved_by, 쌍 일치, 역할 SUPERVISOR, 승인자 ACTIVE인지 확인. D4: approved_by≠principal, approved_by≠counted_by. APPROVER_RECHECK 1행(command_id=facts["command_id"]) 기록 후 approved_by 반환|
|`record_denied!(error)`|Gateway가 엔진 예외 뒤 **새 트랜잭션**에서 DENIED 1행. FK 대상이 실재할 때만 참조. 기록 실패는 `Rails.logger.error` 경보만, 응답은 원래 오류|

CHECK_DISPOSE는 disposition이 MISSING인 호출만 action `CHECK_DISPOSE:MISSING`으로 허용한다. 다른 처분은 user 모드에서 DENIED다.

### 4.3 `Wms::EngineGateway`

- legacy: 현행 그대로(AccessPolicy lambda). user: 시도마다 `Wms::ExecutionPolicy.new(...)`를 새로 만든다(BUSY 재시도 포함, AT14). 업무일과 입력, request_key는 요청 동안 같다.
- user 모드에서 Proc를 엔진에 넘기지 않는다는 단위 시험을 둔다.
- 엔진 예외를 받으면 `record_denied!`(BusinessEngine::Error만) 후 다시 raise. ErrorMapper 매핑은 유지한다.

### 4.4 `Wms::UserAdmin`(D11, D12)

모든 메서드는 `ActiveRecord::Base.transaction` 하나에서 끝나고 행위자는 USER_ADMIN을 가진 ACTIVE 사용자여야 한다. 시각은 서버 현재 UTC 밀리초만 쓴다.

|메서드|처리|
|---|---|
|`create_user!(actor, issuer:, subject:)`|user_id = max(wms_user, count_evidence.counted_by, count_evidence.approved_by)+1. USER_CREATED|
|`grant!(actor, user_id:, warehouse_id:, owner_id:, role:)`|role은 MAP 키만. actor가 그 쌍에 USER_ADMIN. 대상 ACTIVE. 자기 부여 금지. GRANTED|
|`revoke!(actor, grant_id:)`|`WHERE revoked_at IS NULL` 조건부 UPDATE 1행. REVOKED|
|`disable!(actor, user_id:)`|자기 중지 금지. status DISABLED → 미회수 부여 전부 회수 → 부여별 REVOKED → USER_DISABLED. 한 트랜잭션|
|`enable!(actor, user_id:)`|ACTIVE로만 바꾼다. 부여를 되살리지 않는다. USER_ENABLED|

`INSERT OR REPLACE`, `REPLACE INTO`, 권한 3표 DELETE를 앱 코드에 두지 않는다(정적 시험으로 고정).

### 4.5 `Wms::EvidenceService`

등록·승인·취소의 트랜잭션 소유자. CountEvidenceStore를 부르고 같은 트랜잭션에서 감사 행을 쓴다.

- `register(principal, purpose:, issuer:, source_ref:, counted_qty:, hold_id: | check_id:)`: COUNTER 부여 확인, counted_by=principal. 신규면 REGISTERED. 같은 원천 재등록은 새 감사 없음.
- `approve(principal, evidence_id)`: SUPERVISOR 부여를 고르고(여러 개면 grant_id 최소), counted_by≠principal 확인, `CountEvidenceStore.approve(..., grant_id:)`, APPROVAL_COMMITTED(grant_id 동일).
- `cancel(principal, evidence_id, reason:)`: CANCELLER 부여와 사유. CANCELLED. 원 승인 근거는 그대로.

### 4.6 최초 관리자 `bin/wms_bootstrap`(D15)

`RAILS_ENV=... bin/wms_bootstrap --issuer ISS --subject SUB --scope 1:1 [--scope 1:2]`

1. 한 트랜잭션. `wms_user`가 비어 있지 않으면 거절.
2. 시스템 계정(issuer `urn:wms:bootstrap`, DISABLED, created_at=disabled_at)과 관리자 계정을 만든다.
3. 지정 쌍마다 USER_ADMIN 부여(granted_by=시스템 계정)와 GRANTED.
4. BOOTSTRAP 1행(actor=시스템, checked=관리자, channel OPS). `uq_bootstrap`이 두 번째 실행을 막는다.
5. 출력은 user_id와 부여 번호만. issuer·subject 원문은 로그에 남기지 않는다.

관리자 분실 복구는 범위 밖이다. README에 "별도 절차 필요, 미정"으로 적는다.

## 5. 단계 D · 기존 SQLite 파일 업그레이드

`ruby app/prj001/bin/auth_upgrade.rb --check DB파일` / `--apply DB파일`. 시험 DB는 새로 만들므로 필요 없고, 사용자가 로컬에 보관한 기존 DB 파일만 대상이다.

1. `--check`(읽기 전용): 이미 적용됐는지, 미종결 증빙(PENDING·APPROVED) 목록, counted_by·approved_by 숫자 목록, PRAGMA integrity_check·foreign_key_check 결과를 보고한다. 아무것도 쓰지 않는다.
2. `--apply`: `VACUUM INTO`로 백업 파일 생성 → 백업 열기 재확인 → foreign_keys OFF → 트랜잭션 안에서 16 적재, count_evidence 재구성(새 15 정의로 생성 → 열 복사, approved_grant_id NULL → 교체) → foreign_key_check 0행, 행 수 동일, v_auth_errors 0행 확인 → 커밋 → foreign_keys ON.
3. 과거 숫자 행위자를 사용자에 연결하지 않는다. APPROVED 증빙은 NULL 근거로 남아 user 모드에서 소비되지 않는다. 보고서에 "취소 후 새 관측·승인 필요"로 표시한다.
4. 실패하면 롤백하고 백업 경로를 출력한다. 원본 파일을 지우지 않는다.

## 6. 시험(단계 E)

### 6.1 등록

`harness.yml` suites에 엔진 권한 시험을 추가한다. Rails 시험은 기존 `rails` 묶음에 들어간다.

```yaml
  - id: auth
    label: AUTH-04 engine policy hooks, approved_grant_id, rollback (SQLite)
    dir: app/prj001
    command: ["ruby", "-Eutf-8:utf-8", "-rbundler/setup", "test/auth_test.rb", "--seed", "1234"]
    fast: false
    watch: ["app/prj001/lib/", "app/prj001/db/"]
```

### 6.2 Rails 시험과 인수 기준 대응

엔진 호출 시험은 `use_transactional_tests = false`(E2). 각 건에서 증빙·보류·명령·전표 요청·사건·원장·현재고·감사 행의 전후를 비교한다.

|파일(신규)|인수 ID|핵심 단언|
|---|---|---|
|`test/lib/wms/auth/authenticator_test.rb`|AT01·02·03|토큰 없음·만료·위조·iss/aud 불일치 401, 검증기 장애 503, 미매핑·중지 403, 공용 토큰 동시 제공 시 대체 없음, 엔진 호출 0|
|`test/integration/api/v1/receipts_auth_test.rb`|AT04·05·06·10·11·12·14·19|교차 범위 403, 두 상세 중 하나 타 화주면 전체 거절, 사전 허용 후 회수 시 내부 거절, record_success! 실패 롤백, 본인 재전송만 재현·타인 403·다른 본문 409, legacy 모드 SC-04 유지와 user 모드 과거 명령 403, BUSY 후 정책 재생성|
|`test/lib/wms/execution_policy_test.rb`|AT06·13·17·D13|begin_attempt! 재조회, 명령·전표 FK 분리, 전표 4종 감사, NOT_ORIGIN·NOT_OWNER·SCOPE_CHANGED|
|`test/lib/wms/evidence_service_test.rb`|AT07·08·09·15·21|등록자 본인 승인 거절, 승인자 본인 확정 거절, 13 회수→23 재부여 후 501 거절·502 성공, SHORTAGE_COUNT 차이 0과 MISSING 전량, approved_grant_id 불일치·NULL·취소 후 재사용 거절, permission DB 예외 전파|
|`test/lib/wms/user_admin_test.rb`|AT20·D11·D12·D15|중지 시 부여 전부 회수와 감사, 재활성화 후 구 부여 무효, 자기 부여·자기 중지 거절, 회수 시각=서버 시각, bootstrap 1회만|
|`test/lib/wms/auth_integrity_test.rb`|D10|각 시나리오 후 v_auth_errors 0행, 앱 코드에 REPLACE·권한 3표 DELETE 없음(정적 검사), VACUUM INTO 백업을 열어 행 수·v_auth_errors 동일|

AT16(AI)은 연결이 없어 미실행, AT18(PostgreSQL 두 세션)은 P07로 넘긴다. 결과서에 사유를 적는다.

## 7. 완료 기준과 기록

- `ruby bin/check.rb` 전체 통과(기존 9단계 + auth). 기존 엔진 194건과 Rails 46건의 기대값을 바꾸지 않았음을 결과서에 적는다.
- EX-007 28표·78행 유지, 트리거 0개, `python3 -I app/labs/auth04/check.py` 23건 통과.
- `docs/50-results/PRJ-001-AUTH-04-result.md`: 변경 파일, 실행 명령, 시험 ID별 기대·실제, 실행 환경(Ruby·SQLite 버전은 실행 시 출력), 미실행 항목(AT16·AT18, PostgreSQL)과 이유.
- `docs/25-model/PRJ-001-SQLite-Schema-ERD.md` 재생성, 진행 현황·작업 일지 갱신, CLAUDE.md "P09 엔진 연결 규칙"에 E6(정책 객체 필수, user 모드 Proc 금지, 엔진 트랜잭션 안의 성공 근거) 추가.
- 독립 검토 전에 완료를 선언하지 않는다(DP-12). `critical-reviewer`로 diff를 검토하고 결과를 결과서에 링크한다.

## 8. 하지 말 것

- 트리거 추가, Rails migration, A7 엔진 7표·EX-007·승인 YAML·해시·`bin/check.rb` 검사 완화
- 기존 시험의 기대값·허용 오차 변경, 실패 시험 건너뛰기
- 과거 숫자 행위자 자동 매핑, 가상 실행자·소급 감사 행 생성
- 요청 본문에서 사용자·승인자·역할·업무일 받기, user 모드에서 공용 토큰으로 대체
- 증빙·관리 HTTP 경로 추가(별도 작업), PostgreSQL 결과 추정
