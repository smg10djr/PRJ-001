---
id: PRJ-001-AUTH-03
status: review
date: 2026-12-17
baseline: 9667064
---
# AUTH-03 · 사용자 인증에서 공통 업무 엔진까지

[정책 D1~D5](../30-decisions/ADR-DEV-013-AUTH-Policy.md) · [물리 후보](../25-model/PRJ-001-AUTH-02.md) · [P09 연결 규약](../40-tasks/PRJ-001-P09.md) · [인수 시험](../40-tasks/PRJ-001-AUTH-03-tests.md) · [실험](../50-results/PRJ-001-AUTH-03-result.md)

**설계안** · 로그인한 사람의 신원은 Rails가 검증하고, 달라질 수 있는 권한은 업무를 커밋할 트랜잭션에서 다시 읽는다. 엔진은 일관된 검증 시점을 제공하고, 역할과 감사 저장 방식은 WMS가 맡는다. 이번 문서는 구현 계약 초안이다. 기존 배포 코드와 이관 절차는 변경하지 않았다.

## 1. 실제 연결 경로

|현재 위치|확인한 동작|제안하는 변경|
|---|---|---|
|[Api::BaseController#authenticate!](../../app/wms/app/controllers/api/base_controller.rb)|공용 Bearer 토큰 검사|검증한 사용자만 요청 전용 Principal에 담는다.|
|[ReceiptsController#create](../../app/wms/app/controllers/api/v1/receipts_controller.rb)|본문·상세 키를 제한하고 Gateway 호출|업무 입력과 principal을 별도 인자로 넘긴다. 허용 목록 유지|
|[EngineGateway.receipt_confirm](../../app/wms/lib/wms/engine_gateway.rb)|AccessPolicy.authorizer와 업무일을 만든 후 BUSY 재시도|각 시도마다 새 검증 객체를 생성한다. 업무일·입력·요청키는 같은 요청 동안 유지|
|[AccessPolicy.authorizer](../../app/wms/lib/wms/access_policy.rb)|RECEIPT_CONFIRM 및 환경 설정의 창고·화주 쌍만 확인|사용자 상태, 역할 버전, 한 부여 행의 정확한 창고·화주 쌍을 확인|
|[Executor.call / run / execute](../../app/prj001/lib/business_engine.rb)|분기, 사전 authorize, 명령 트랜잭션 및 결과 저장|신규 실행과 재현 모두 트랜잭션 내부에서 최종 검사하고 성공 근거를 저장|
|[ReceiptDocument](../../app/prj001/lib/receipt_document.rb)|상세별 scope, 동일 창고·화주, 상품순 잠금. execute는 상속|상세별 서버 범위를 다시 확인하고 전체 명령당 최초 성공 감사 한 행|
|[Documents#transact](../../app/prj001/lib/documents.rb)|BE_DOC_REQUEST를 별도로 관리|전표 요청의 소유권과 성공 근거도 독립적으로 기록|
|[CountEvidenceStore](../../app/prj001/lib/count_evidence.rb)|등록·승인·취소와 저장 증빙 제공|등록자 인증, 자기 승인 차단, 최초 승인 근거를 상태 전이와 함께 저장|

현재 업무 HTTP 라우트는 POST /api/v1/receipts다. 다른 시나리오는 엔진 경로와 예정된 API를 구분한다. fb4d334에서 [실사](../../app/prj001/lib/restrictions.rb)와 [감모](../../app/prj001/lib/outbound_changes.rb)는 저장소의 영속 증빙과 콜백 값을 대조한다. 저장 증빙 검증은 유지하고 서버 주체와 과거 승인 근거를 연결한다.

## 2. 로그인과 요청 신원

초기 제안은 외부 인증기관이 발급한 사용자용 OAuth 액세스 토큰이다. 발급기관은 미선정이다. 클라이언트는 로그인 후 WMS용 액세스 토큰을 TLS로 보낸다. RFC 9068 프로파일을 채택하면 typ, 고정 허용 알고리즘, 서명, 신뢰하는 iss, WMS aud, 필수 클레임과 만료·유효시간을 검증한다. ID 토큰과 무인 서비스 토큰을 사용자 토큰으로 허용하지 않는다. OAuth scope는 추가 상한이며 로컬 권한을 대체하지 않는다. 검증 키는 배포 설정에 등록한 발급자에서만 가져오고, 외부 갱신은 엔진 트랜잭션 밖에서 끝낸다.

Wms::Authenticator.call은 검증된 (iss, sub)를 WMS_USER의 (issuer, subject)에 매핑한다. 신규 사용자 자동 등록을 금지한다. 신원 하나에 여러 계정을 연결하는 경우 별도 동일인 정책이 정해지기 전 승인 업무를 열지 않는다. 공용 WMS_API_TOKEN과 WMS_ALLOWED_SCOPES는 격리 시험용으로 분리하고 운영 인증 실패 시 대체 경로로 쓰지 않는다.

Wms::Principal은 user_id, 유효기한, 허용된 채널·토큰 범위, 서버 요청 추적 번호를 담은 불변 객체다. 원문 토큰, 비밀번호, 영구 허용 여부를 보관하지 않는다. 사용자·승인자·역할·콜백·업무일은 본문에서 받지 않는다. 토큰 만료와 비활성은 재시도 때도 확인한다. 웹 세션과 모바일 인증 방식은 별도 계약이다.

## 3. 책임과 호출 순서

```mermaid
sequenceDiagram
    participant R as Rails
    participant G as Gateway
    participant E as Executor
    participant P as WMS 권한 검사
    participant D as DB
    R->>G: 검증한 사용자와 업무 입력
    G->>E: 서버가 정한 코드와 검사 객체
    E->>P: 상세별 사전 검사
    E->>D: 업무 트랜잭션 시작
    E->>P: 현재 실행권과 범위 재확인
    E->>D: 기존 요청 조회
    alt 완료 요청
        E->>P: 최초 실행자와 현재 접근권 확인
        E->>D: 본문 일치 확인 후 재현 감사
    else 신규 요청
        E->>D: 명령 등록 및 업무 대상 잠금
        E->>P: 실제 범위와 필요한 승인 근거 검증
        E->>D: 업무 변경과 결과 저장
        E->>P: 최초 성공 근거 저장
    end
    E->>D: 커밋
    E-->>G: 완료 결과
    G-->>R: HTTP 응답
```

예외 시 명령·증빙 소비·수불·현재고·성공 감사는 함께 롤백한다. 롤백이 끝난 후 거절 내역을 별도 기록한다. 거절 기록 장애는 운영 경보로 남기고 성공으로 변환하지 않는다. 트랜잭션 커밋이 확인되기 전에는 응답하지 않는다.

### 제안 인터페이스

기존 authorize 인자에 메서드가 있는 요청 전용 Wms::ExecutionPolicy를 주입하는 방안이다. 엔진에는 특정 역할 이름과 인증기관 의존성을 두지 않는다. 기존 lambda만 넘기는 실험은 별도 명시적 시험 어댑터로 이전한다. 운영에서 추가 메서드 누락을 허용하는 기본 구현을 두지 않는다.

|메서드|호출 시점과 계약|
|---|---|
|call(code, scope)|기존 authorize.call 사전 검사. 성공은 true만 허용한다. 여러 상세를 빠짐없이 확인한다.|
|begin_attempt!(code, scopes, resource)|엔진 트랜잭션 안에서 사용자·현재 부여·범위 검증. resource는 COMMAND 또는 DOCUMENT. 부여 번호를 이번 시도에 한정한다.|
|authorize_replay!(resource, row, scopes)|범위·업무·최초 실행자를 검증한다. 근거 누락, 다른 사용자 또는 다른 범위면 결과·해시 비교 결과를 노출하지 않는다.|
|verify_approval!(code, scope, facts)|현재 approval 콜백 어댑터. 승인 주체와 원래 부여 번호를 재검증하고 양의 정수 승인자 ID를 반환한다.|
|record_replay!(resource, row)|기존 replay의 해시 일치 및 결과 파싱 이후에만 REPLAY_ALLOWED 저장|
|record_success!(resource, row)|실제 결과 저장 후 커밋 전 같은 DB 연결에서 성공 근거를 저장한다. 실패하면 예외를 전파한다.|

```ruby
# 제안 호출 모양. 현재 Gateway에 아직 없는 인터페이스다.
with_busy_retry do
  policy = Wms::ExecutionPolicy.new(principal:, action:, attempt_id: SecureRandom.uuid)
  BusinessEngine::Executor.call(
    code, input, authorize: policy, business_day: day,
    approval: policy.method(:verify_approval!),
    evidence: BusinessEngine::CountEvidenceStore.source
  )
end
```

위 예시는 증빙 소비 업무용이다. code와 action은 서버 라우트와 허용된 처분 값에서 결정한다. CHECK_DISPOSE는 action을 MISSING으로 제한한 호출에서만 LOSS_EXECUTOR를 적용한다. 분기 후 정규화된 disposition과 일치하는지 확인한다. PASS·DAMAGE·WRONG_PICK의 별도 승인 규칙을 유지한다. 배치는 문서별 시도 객체를 새로 생성한다. 기존 Executor.batch는 approval/evidence를 전달하지 않으므로 연결 전 증빙 소비 일괄 실행을 열지 않는다.

### 트랜잭션 경계

- E2를 지켜 Controller와 Gateway는 Executor를 transaction으로 감싸지 않는다. Executor#execute와 Documents#transact 두 곳에 같은 계약을 적용한다. 재고 경로는 @scope, 전표 반입확정은 @scopes 전체, 일반 문서는 정규화한 요청 범위와 서버에서 읽은 원천 상세를 대조한다. 신규 문서는 기준 행 잠금 후 다시 검사한다.
- 현행 사전 검사는 트랜잭션 밖이다. 실제 쓰기 권한 검사는 같은 연결에서 캐시 없이 다시 읽는다. 기존 업무일·K=(창고, 화주, 상품) 잠금과 상세 재조회는 유지한다. 범위가 바뀌면 전체 거절한다. 잠금을 잡기 전에 알아낸 승인자와 잠금 후 승인자가 다르면 중단한다.
- [현재 Rails 구성](../../app/wms/config/database.yml)의 default_transaction_mode: immediate를 유지하고 실제 SQL 로그로 BEGIN IMMEDIATE를 검증한다. 지연 트랜잭션의 BUSY_SNAPSHOT은 비교 실험으로, 발생 시 전체 롤백 후 다시 읽는다. Rails 연결 안에 중첩 BEGIN을 추가하지 않는다. 게이트웨이의 BUSY 최대 총 3회 정책을 유지하고 이전 권한 판정은 폐기한다. COMMIT 후 응답 유실은 원래 키로 재현한다.
- P07 후보 순서는 사용자 ID 오름차순 → 부여 ID 오름차순 → 기존 업무일과 K 순서 → 전표·증빙 행이다. 회수·승인·소비가 같은 사용자와 부여 행을 잠가야 한다. 회수 선커밋은 거절, 소비 선커밋은 이력 보존이다. PostgreSQL 두 세션에서 검증 전 확정하지 않는다.

## 4. 증빙 등록·승인·취소와 소비

등록·승인·취소는 Executor를 호출하지 않는 Wms::EvidenceService에서 로컬 트랜잭션을 소유한다. register 내부 transaction은 같은 연결에 참여해야 한다. approve/cancel의 조건부 갱신과 감사 INSERT를 묶는다.

|업무|서버 처리|감사 근거|
|---|---|---|
|등록|COUNTER 확인, hold_id 또는 check_id에서 범위 도출, counted_by는 로그인 사용자. 같은 issuer·source_ref는 원본과 등록자가 같을 때만 기존 ID 반환|신규만 REGISTERED. 중복 등록을 신규로 기록하지 않는다.|
|승인|SUPERVISOR와 원본 counted_by 불일치 확인. approve의 permission(:approve, actor, scope)에서 동일 주체·범위 검증|APPROVAL_COMMITTED에 실제 사용한 grant_id와 evidence_id 저장|
|취소|CANCELLER와 사유 확인. PENDING 또는 APPROVED만 허용|CANCELLED 저장, 원승인 보존|
|실사 확정|COUNT_EXECUTOR, SHORTAGE_COUNT 목적, 승인자 분리, 보류와 수량·원장 재확인|부모 사건 1회 소비, APPROVER_RECHECK와 COMMAND_COMMITTED|
|감모 처분|LOSS_EXECUTOR, MISSING 목적, 불합격 잔량과 승인량 확인|CHECK_DISPOSE 사건에 소비, 동일한 승인 근거 보존|

CountEvidenceStore.lookup 결과에는 counted_by가 없다. 승인과 소비 시 fetch로 원본을 확인한다. permission에는 원본 실사자가 전달되지 않으므로 서비스에서 자기 승인 검사를 별도로 한다. allowed?는 예외를 false로 처리한다. DB 장애와 거절을 분리하려면 승인·취소 경로에서 재시도 가능한 DB 예외를 다시 전파하는 변경이 필요하다. 콜백은 외부 인증 서버를 호출하지 않는다.

**증빙 501 예시** · 사용자 2의 부여 13으로 승인 → 13 회수 → 같은 역할 23 부여. 사용자 1이 확정해도 원래 13이 종료되어 거절한다. 501을 취소하고 새 관측 502를 23으로 승인하면 사용자 1이 등록자 겸 실행자로 확정할 수 있다. 승인자 2 본인의 실행은 금지한다. 신규 소비 시 find by grant_id=23을 사용하고 사용자 상태·범위·현 정책도 다시 본다. 같은 역할 중 임의의 한 행으로 대체하지 않는다.

## 5. 재전송 계약과 AUTH-02 보완안

|업무|실행 경로|최초 근거 키|
|---|---|---|
|반입확정, 실사 확정, 감모|Executor#execute, ReceiptDocument 포함|command_id → COMMAND_RECEIPT.command_id|
|반입예정, 도착, 검수, 미인수 반송|Documents#transact|doc_request_id → BE_DOC_REQUEST.request_id 제안|

두 저장소 모두 (source_system, request_key) UK를 내부적으로 사용한다. 전역 단일 키로 간주하지 않는다. 재전송 판정은 경로별 저장소 → 같은 업무·현재 권한·원래 사용자·범위 → 기존 해시와 결과 확인 → 재현 감사 순으로 한다. 결과 조회 전에는 신규 증빙 소비 검사를 돌리지 않는다. 이미 소비한 승인 권한이 나중에 회수되어도 현재 요청자에게 결과 열람을 허용할지는 이 절차대로 최초 실행자와 현재 실행권을 요구하는 안이다. 사용자 식별자를 UK나 업무 해시에 임의 추가하지 않는다.

**중복 경쟁 예외** · 현재 두 경로는 RecordNotUnique 뒤 기존 행을 찾아 replay를 직접 호출한다. 실패한 트랜잭션을 완전히 종료한 후 전용 재현 트랜잭션을 열어 동일 검사를 반복한다. 요청 UK 충돌임이 확인되는 경우에만 재현한다. 감사 UK·원천 사건 충돌이나 다른 무결성 오류를 성공으로 바꾸지 않는다. 과거 키는 재실행하지 않는다. 소유자 근거가 없을 때의 결과 공개는 7절 전환 정책을 따르는 제안이다.

**물리 변경 제안** · [현행 후보](../../app/labs/auth02/auth02.draft.sql)에 선택 FK doc_request_id 한 개와 전표 최초 성공 부분 UK를 추가한다. COMMAND_COMMITTED와 REPLAY_ALLOWED는 두 FK 중 정확히 하나, APPROVER_RECHECK는 command_id만 사용한다. 기존 COMMAND_COMMITTED를 두 경로 공통 성공 유형으로 유지한다. 새 테이블은 없다. SQL 후보와 CHECK 교체 예시는 [격리 실험](../../app/labs/auth03/check.py)에만 있다. 실제 DB에는 미적용이다. FK만으로 업무 코드와 저장소의 일치가 보장되지는 않으므로 서버가 매니페스트와 명령 분기로 저장소를 결정한다. 기존 support 표 BE_DOC_REQUEST를 통합 ERD 집계에 더하지 않는다.

## 6. 응답·운영·AI

|조건|제안 응답|
|---|---|
|허용하지 않은 입력|400 UNKNOWN_PARAM|
|누락·만료·위조된 사용자 토큰|401 UNAUTHORIZED|
|비활성·미매핑·범위 불일치·타인 재전송|403 DENIED. 현 P09-01 T08 유지(2026-12-23부터 번호에서 창고·화주를 읽는 명령은 그 쌍에 역할이 하나도 없으면 404 NOT_FOUND, [OPEN-02](../50-results/PRJ-001-OPEN-02-result.md))|
|존재하지 않는 반입 원천|404 NOT_FOUND. 현 T07 유지|
|동일 주체·같은 키·다른 본문|409 REQUEST_CONFLICT|
|업무 규칙 거절|기존 오류 매핑 유지. 신규 외부 코드는 별도 검토|
|인증 기반 장애, BUSY 소진|503. 내부 원인과 사용자 응답 분리|
|감사 저장 오류|업무 롤백. 일시 장애는 503, 예상 밖 무결성 결함은 500|

존재 여부가 민감한 신규 API는 범위 밖 객체와 미존재 응답 통일을 따로 정한다. 로그에는 서버 요청 번호, 시도 번호, 업무 코드, 결과 코드만 기본 기록한다. BaseController의 원문 예외 메시지 로깅은 인증 확장 전 필터링한다. 거절 감사에는 검증되지 않은 외부 ID를 FK로 저장하지 않는다. 읽기 전용 AI는 사용자와 도구 허용 범위의 교집합만 허용한다. 검색·집계·내보내기 전에 필터링하고 이전 대화의 캐시로 권한 재검사를 건너뛰지 않는다.

**검토할 결정** · 사용자용 토큰 발급기관·키 관리, 전표 FK와 부분 UK, 운영용 정책 객체 필수화와 기존 시험 어댑터 이행, 승인·취소의 DB 예외 전파 방식. AUTH-02의 보호 트리거 채택과 이관은 별도 검토 대상이다.

## 7. AUTH-02 독립 검토 반영과 남은 결정

[검토서 9667064](../70-review/claude/PRJ-001-AUTH-02-Design-Review-001.md)의 AU-01~10을 대조했다. 아래는 현 기준에서 제안하는 변경이다.

|지적|AUTH-03 조치와 승인 경계|
|---|---|
|AU-01·02|after_apply는 record_success!, replay_check는 authorize_replay!에 대응한다. 별개 콜백을 늘리는 대신 요청 단위 객체로 묶는다. 기존 엔진 진입 인자와 두 저장 경로의 계약 변경 승인 필요|
|AU-03|현재 프로젝트의 트리거 추가 금지를 유지한다. 실험은 보호 트리거가 켜진 후보에서 실행했다. 실제 채택 시 예외 승인 및 모든 연결에서 foreign_keys와 recursive_triggers 상태 확인이 필요하다. 미채택 시 전용 쓰기 경로·REPLACE 금지·변경 탐지 대사·분리 백업의 복구 시험이 선행돼야 한다. 직접 DB 변경에 대한 보호가 동등하다고 가정하지 않는다.|
|AU-04|COUNT_EVIDENCE.approved_grant_id를 승인 UPDATE에서 함께 고정하는 방안을 권고한다. 아래 이관과 불일치 거절을 별도 검증한다. 실험 DDL에는 미포함이다.|
|AU-05·06|중지 시 활성 부여를 같은 트랜잭션에서 전부 회수하고 재활성화 후 신규 부여만 허용하는 안이다. 서버 현재 시각만 사용하고 예약 회수·소급 수정은 초기 제외한다.|
|AU-07·08|영구 근거에는 내부 ID와 정책 버전만 필요한 범위로 남기고 실명·원문 토큰을 남기지 않는다. 과거 숫자를 임의 연결하지 않는다. 미종결·미매핑 건 격리, 초기 관리자 발급 및 보존 범위는 별도 승인한다.|
|AU-09·10|빈 문자열·허용 코드·ID 및 시각 제약을 이관 전 점검한다. 격리 실험과 Rails 통합 시험을 분리한다.|

### 이전 명령 처리

[SC-04](../40-tasks/PRJ-001-P06-B-02-SC.md)는 현재 권한·동일 해시·완료 결과가 확인된 과거 건을 재현한다. 이 기준은 이번에 변경하지 않는다. 사용자별 인증으로 전환한 뒤에는 최초 주체 근거가 없는 과거 결과를 일반 API에서 비공개로 하고 별도 권한이 있는 관리자가 조회하는 안을 권고한다. 기존 건을 신규 명령으로 다시 실행하거나 추정한 성공 근거를 생성하지 않는다. 전환 승인이 있어야 SC-04의 기존 모드와 사용자 모드를 분리한다.

### 승인 근거 위치

감사 부분 UK는 중복만 막고 올바른 증빙에 대한 승인 사실까지 입증하지는 못한다. 권고안에서는 승인 시 PENDING 조건으로 approved_by와 approved_grant_id를 함께 저장한다. (approved_grant_id, approved_by, warehouse_id, owner_id)를 SCOPE_GRANT의 대응 키로 연결한다. 승인 전 및 승인 전 취소에는 두 값이 모두 NULL, 승인 후 취소·소비에는 근거를 유지한다. 같은 트랜잭션의 APPROVAL_COMMITTED도 D5에 따라 계속 보존한다.

소비 시 두 근거 일치, 원 부여 유효성, 사용자·범위·업무·직무 분리를 확인하고 UPDATE 조건에도 승인 당시 번호를 넣는다. 불일치하거나 누락되면 거절한다. 추가 열을 채택하면 CountEvidenceStore의 approve·lookup·consume!과 같은 행 전체 대조 시험을 함께 바꾼다. SQLite 테이블 재구축 시 FK 참조 순서와 과거 미매핑 자료의 별도 격리·복구 검증이 필요하다. 변경 승인 전에는 기존 감사 조인 기반으로만 검토한다.

참고 · [RFC 9068 §4](https://datatracker.ietf.org/doc/html/rfc9068#section-4) · [OWASP 권한 검사](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html) · [SQLite 격리](https://sqlite.org/isolation.html)
