---
id: PRJ-001-AUTH-01
status: draft
date: 2026-12-17
---
# ADR-DEV-012 · WMS 사용자와 창고·화주별 권한

[설계 착수 승인](ADR-DEV-011-Count-Required.md) · [증빙 정책](ADR-DEV-010-Count-Evidence.md) · [반입 계약 초안](../20-spec/PRJ-001-P09-02-API.md)

이번 문서는 검토안이다. 현재 A7 V2.6, 통합 ERD V2.4의 29개에 아래 후보를 합산하지 않는다. Rails 8과 SQLite에서 시작하며 PostgreSQL 경쟁 검증은 P07에 둔다.

## 1. 업무 인터뷰 예시

다음은 정책을 검토하기 위한 가상 사례다.

- 센터장 “같은 직원이 인천 A에서는 반입하고 대전 B에서는 재고만 봅니다.” 두 부여 행 중 하나가 업무와 창고·화주를 모두 만족해야 한다. 인천 B, 대전 A, 대전 B 반입은 모두 거절한다.
- 실사자 “장부 20개 중 10개를 보류했는데 20개 다 찾았습니다.” 별도 관리자가 20개를 승인한다. 실행자는 차이 0을 확정하고 보류를 해제한다. 증빙은 1회 소비한다.
- 관리팀 “승인자가 인사 이동했습니다.” 승인 당시 이력을 보존한다. 소비할 때 승인자 권한이 없으면 차단한다. 취소 후 새 관측과 새 원천 참조로 다시 등록한다. 단순 재전송으로 재승인하지 않는다.
- 화주 “채팅에서 전체 재고를 보여 주세요.” 조회 가능한 쌍으로 먼저 필터링하고 그 안에서만 집계한다. 다른 화주의 상품 수·합계·오류 상세도 노출하지 않는다.

## 2. 역할과 범위

|역할 코드|허용 업무 코드|의도적으로 제외하는 예|
|---|---|---|
|INBOUND|INBOUND_REGISTER, ARRIVAL_REGISTER, INSPECTION_REGISTER|RECEIPT_CONFIRM|
|RECEIVER|RECEIPT_CONFIRM|CUSTODY_RETURN|
|RETURNER|CUSTODY_RETURN|실사 승인|
|COUNTER|EVIDENCE_REGISTER|승인·취소|
|SUPERVISOR|EVIDENCE_APPROVE|취소·실행|
|CANCELLER|EVIDENCE_CANCEL|소비 완료 건 변경|
|COUNT_EXECUTOR|SHORTAGE_COUNT|감모 처분|
|LOSS_EXECUTOR|CHECK_DISPOSE의 MISSING 전용 권한|기타 처분|
|VIEWER|STOCK_READ|원장·수정|
|AUDITOR|LEDGER_READ, AUDIT_READ|권한 부여|

등록·승인 겸직은 허용하되 같은 건의 등록자 또는 실사자는 승인할 수 없다. 초기에는 직접 실사한 본인만 등록하며 counted_by를 서버 주체로 고정한다. 대리 등록은 별도 등록자 보존 방안 승인 전 차단한다. 승인자 본인의 확정도 분리하는 안을 제안한다. 취소는 전용 권한과 사유가 필요하다. 권한 부여는 별도 운영 절차로만 수행하며 자기 부여를 금지한다. 미정 업무와 와일드카드는 거절한다.

## 3. 최소 물리 모델 후보

역할과 업무의 매핑은 버전별 코드 목록으로 고정한다. 역할 관리 화면과 동적 편집이 필요해지면 ROLE, ROLE_PERMISSION 분리를 재검토한다. 창고와 화주를 독립 목록으로 만들면 허용하지 않은 조합이 생길 수 있다.

```mermaid
erDiagram
    WMS_USER ||--o{ SCOPE_GRANT : "권한 대상"
    WAREHOUSE ||--o{ SCOPE_GRANT : "창고"
    PARTY ||--o{ SCOPE_GRANT : "화주"
    WMS_USER o|--o{ AUTH_AUDIT : "인증 주체"
    COMMAND_RECEIPT o|--o{ AUTH_AUDIT : "업무 명령"
```

|테이블|한 행과 주요 속성|키와 조회 경로|
|---|---|---|
|WMS_USER|한 인증 주체. issuer, subject, status, created_at, disabled_at|PK user_id, UK(issuer, subject). ACTIVE와 DISABLED. 재사용·물리 삭제 금지|
|SCOPE_GRANT|한 사용자의 역할 한 개와 창고·화주 한 쌍. valid_from, revoked_at, granted_by, revoked_by|PK grant_id. user_id와 부여·회수자는 WMS_USER FK, warehouse_id는 WAREHOUSE, owner_id는 PARTY FK. 미회수 행에 부분 UK(user_id, warehouse_id, owner_id, role_code)|
|AUTH_AUDIT|한 번의 판정 또는 변경. occurred_at, actor_id, action_code, warehouse_id, owner_id, decision, reason_code, request_id, command_id, evidence_id, grant_id, policy_version, channel, agent_id|PK audit_id. 식별된 actor_id와 존재하는 내부 참조만 선택 FK. (actor_id, occurred_at), (evidence_id, occurred_at) 인덱스. 최초 성공 실행에만 command_id 부분 유일성 검토|

모든 PK는 정수, 업무 시각은 UTC 밀리초다. 사용자·역할·창고·화주는 부여 시 필수다. 회수와 재부여는 별도 행이다. 회수자는 회수 시각과 함께 기록한다. 최초 운영자 부여는 사전 검토한 계정으로 수행하고 근거를 감사 기록에 남긴다. 화주 자격과 창고 계약 관계를 확인할 근거가 없으면 부여를 보류한다. 현 PARTY 자체로 계약 유효성을 추정하지 않는다.

## 4. 인증에서 소비까지

1. 제안은 외부 인증 발급자의 사용자별 Bearer 토큰이다. Rails 진입점에서 허용 발급자·서명·대상·유효시간을 검증하고 issuer와 subject로 활성 사용자를 찾는다. 발급자 선정과 키 관리가 선행되어야 한다. 공용 WMS_API_TOKEN과 WMS_ALLOWED_SCOPES는 현재 시험 전용이다. 사용자 인증 실패 시 공용 토큰으로 전환하지 않는다.
2. 라우트에서 업무를 고정한다. 요청의 actor_id, approver_id, role 등의 주체 주장은 거절한다. 기존 전표·보류·검수·증빙에서 범위를 재구성한다. 신규 예정은 입력 쌍과 부여 행을 대조한다. 다건은 모든 상세에 적용한다. 조회는 동일 조건의 EXISTS를 목록·건수·상세·내보내기에 적용한다.
3. BusinessEngine.call의 authorize(code, scope)에 현재 사용자 검사를 연결한다. MISSING은 처분 코드까지 서버에서 고정해 추가 검사한다. CountEvidenceStore.register 앞에서 등록 권한 검사, approve/cancel의 permission(action, actor, scope)에는 실제 주체와 :approve/:cancel을 대조한다. 자가 승인 검사는 permission 인자에 counted_by가 없으므로 잠근 원본 행과 동일 트랜잭션에서 별도로 한다.
4. 확정 시 evidence에는 CountEvidenceStore.source만 주입한다. approval(code, scope, facts)는 저장된 approved_by의 활성·승인 권한을 다시 조회하고 통과한 ID만 반환한다. 실행자도 별도로 확인한다. 사용자·부여 행을 ID 순으로 확인하고 기존 K 잠금 순서를 유지한다. SQLite는 쓰기 직렬화 후 재검사, P07은 회수와 소비가 같은 사용자 행에 잠금을 잡도록 두 세션 검증한다. 회수가 먼저 커밋되면 소비 실패, 소비가 먼저면 과거 사건을 보존한다.
5. COMMAND_RECEIPT의 기존 UK(source_system, request_key)는 유지한다. 재전송은 현 권한과 최초 성공 감사 행의 주체·범위가 같고 본문도 일치할 때만 저장 결과를 반환한다. 재소비하지 않는다. 과거 주체가 불명확하면 일반 API에서 반환하지 않는다. 키 소유자 변경으로 두 번째 실행을 허용하지 않는다.
6. 성공 감사는 업무와 함께 커밋한다. 거절·실패는 롤백 후 별도 기록한다. 감사 저장 장애 시 변경을 중단하고 별도 운영 경보를 남긴다. 토큰·원문·AI 프롬프트는 저장하지 않는다. 권한 부여와 취소의 사유 및 대상 식별자를 보존한다.
7. AI 호출도 로그인 사용자와 에이전트 허용 업무의 교집합으로 제한한다. 초기에는 읽기만 허용한다. 매 도구 호출과 대화 재개 때 재검사하며 결과 캐시는 사용자·범위별로 격리하고 회수 시 무효화한다.

## 5. 인수 기준과 전환

|ID|실제 Rails 요청과 저장 결과로 검증할 조건|
|---|---|
|AUTH-01a|토큰 누락·위조·만료는 401, 검증 기반 장애는 503. 엔진 호출 0|
|AUTH-01b|창고·화주 교차, 금지 역할, 본문 승인자 위조는 거절. 타 화주 상세와 합계 노출 0|
|AUTH-01c|승인 후 비활성·권한 회수·조회 장애 시 소비 0. 경합은 커밋 순서 검증|
|AUTH-02a|등록자 본인 승인, 승인자 본인 확정 거절. 독립된 세 사용자 정상 처리와 사건 추적|
|AUTH-02b|다른 주체의 같은 요청키, 회수 후 재전송은 결과 비공개. 동일 주체 정상 재전송은 최초 결과 1개|
|AUTH-02c|조회 전용 AI의 변경 호출 거절, 권한 회수 후 과거 캐시 미노출|
|AUTH-02d|반입확정 정상 1건, 타 화주 상세 혼입 시 전체 거절. 감사 실패 시 업무 변경 0|

행위 권한 부족은 403, 범위 밖 개별 객체는 미존재와 같은 404, 허용 주체의 본문 충돌은 409로 제안한다. P09-01 기존 오류 계약과 대조 후 확정한다.

전환 순서는 사용자 매핑 검증 → 기존 counted_by·approved_by와 과거 명령의 미매핑 목록 격리 → 최소 부여와 부정 시험 → 공용 토큰 폐기 → 사용자별 적용이다. 기존 숫자 ID만으로 자동 매핑하지 않는다. 복구 시 쓰기를 닫고 이력과 회수 상태를 보존한다. 공용 토큰으로 운영 재개하지 않는다.

**검토할 결정** · 고정 역할과 3개 표, 승인자와 실행자 분리, 외부 발급자 선택 및 감사 보존기간. 실제 DDL·이관과 P09-02 구현은 별도 승인 대상이다.

참고 [OWASP Authorization Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html) · 기본 거절과 매 요청 권한 확인 원칙을 적용했다.
