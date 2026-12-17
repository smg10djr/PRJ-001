---
id: PRJ-001-AUTH-01-Model
status: review
date: 2026-12-17
baseline: 2ab2278
---
# AUTH-01 · 사용자와 권한을 어떤 단위로 기록할까

[ADR-DEV-012 초안](../30-decisions/ADR-DEV-012-AUTH-01.md) · [승인 경계](../30-decisions/ADR-DEV-011-Count-Required.md) · [검증 기록 및 재현 코드](../50-results/PRJ-001-AUTH-01-Model-Lab.md)

**검토 결론** · 현재 범위에서 신규 3표를 유지할 수 있다. 조건은 고정 역할 정책을 버전별로 보존하고, 승인과 최초 실행을 증명하는 감사 행을 해당 업무와 같은 트랜잭션에서 영구 보전하는 것이다. 승인 당시 권한의 연속성을 요구할지는 별도 정책 결정이다. 아래는 실제 인터뷰를 대신한 가상 사례와 검토안이다. 물리 변경 승인이나 구현 결과를 뜻하지 않는다.

## 1. 업무 문장에서 독립된 사실을 찾는다

|현장 질문|한 행으로 남겨야 할 사실|결론|
|---|---|---|
|입사했지만 배치 전인 사람을 등록할 수 있나|아직 권한이 없는 사용자 한 명|WMS_USER 독립|
|같은 직원이 인천 A에서는 반입, 대전 B에서는 조회할 수 있나|한 사용자·한 창고·한 화주·한 역할의 부여 1회|SCOPE_GRANT 독립|
|같은 일을 다시 맡으면 이전 부여를 수정하나|이전 회수일과 새 부여일이 모두 필요|새 grant_id 발급|
|누가 어떤 근거로 승인했고 누가 실제 확정했나|서로 다른 시점의 판정과 변경 사실|AUTH_AUDIT 독립|
|권한이 없어 명령 생성 전에 거절되면 어디에 기록하나|명령 없는 거절도 발생|감사 행의 command_id 선택|
|역할에 어떤 업무가 포함되는가|역할과 업무의 다대다 관계|논리적으로 분리, 초기에는 버전별 정책 파일로 관리|
|인천과 화주 A가 거래 가능한가|계약 관계와 개인의 권한은 수명이 다름|기존 계약 원천 확인. 자체 계약 관리가 필요할 때 별도 모델|

사용자에 창고와 역할을 넣으면 여러 배치를 표현할 때 사용자 속성을 반복하게 된다. 창고 목록과 화주 목록을 따로 저장하면 실제로 부여하지 않은 쌍이 만들어진다. 권한은 사용자·역할·창고·화주가 동시에 결정하는 관계다. 같은 조합이 반복되므로 부여 회차가 식별에 필요하다.

## 2. 논리 관계와 물리 후보

```mermaid
erDiagram
    WMS_USER ||..o{ SCOPE_GRANT : "권한 대상"
    WAREHOUSE ||..o{ SCOPE_GRANT : "창고"
    PARTY ||..o{ SCOPE_GRANT : "화주"
    WMS_USER o|..o{ AUTH_AUDIT : "행위자"
    SCOPE_GRANT o|..o{ AUTH_AUDIT : "판정 근거"
    COUNT_EVIDENCE o|..o{ AUTH_AUDIT : "증빙"
    COMMAND_RECEIPT o|..o{ AUTH_AUDIT : "명령"
```

그림은 주요 FK만 표시한다. WMS_USER는 부여자·회수자·검사 대상에도 역할별로 연결된다. 기존 warehouse_id를 센터 범위로 쓴다. 같은 센터 내 위치별 제한은 현재 모델에 없다.

|관계|식별·함수 종속성|제약과 수명|
|---|---|---|
|WMS_USER|user_id PK, (issuer, subject) UK → user_id, status|외부 계정 1개와 내부 사용자 1개 대응. 표시명과 이메일은 키에서 제외. ACTIVE/DISABLED와 생성·중지 시각 일치|
|SCOPE_GRANT|grant_id PK → user_id, warehouse_id, owner_id, role_code, valid_from, revoked_at, granted_by, revoked_by|대상과 범위는 NOT NULL. 네 업무 열은 미회수 집합에서만 유일. 회수자와 회수 시각은 함께 기록. 회수 후 재사용 금지|
|AUTH_AUDIT|audit_id PK → attempt_id, kind, actor_id, checked_user_id, action_code, decision, reason_code, occurred_at 및 근거|attempt_id는 서버가 요청 시도마다 부여. 한 시도에 여러 검사 가능. 유효 내부 참조만 FK로 저장|

**AUTH_AUDIT 상세** · warehouse_id, owner_id는 당시 판정 범위다. grant_id는 선택한 권한 근거, evidence_id와 command_id는 실제 업무 참조다. policy_version, channel, agent_id를 함께 기록한다. actor_id는 요청자, checked_user_id는 검사받은 사용자다. 확정자가 과거 승인자의 권한을 재검사하는 경우 두 값이 다르다. 실패한 인증은 actor_id가 NULL이다. 권한 부여·회수는 담당자와 대상자를 분리한다. 위조된 외부 ID를 FK에 억지로 저장하지 않는다.

### 키를 고르는 실습

|grant_id|사용자|창고|화주|역할|시작|회수|
|---|---|---|---|---|---|---|
|11|1|인천|A|반입|1|없음|
|12|1|대전|B|조회|1|없음|
|13|2|인천|A|승인|1|20|
|23|2|인천|A|승인|21|없음|

시간은 검증용 정수다. 13과 23은 업무 열 네 개가 같다. 이를 전체 PK로 쓰면 재부여가 실패하거나 이력을 덮어쓴다. grant_id와 조건부 유일성을 조합하면 두 사실을 보존한다.

```sql
-- 검토용 제약 예시. 적용용 마이그레이션은 별도다.
CREATE UNIQUE INDEX uq_grant_open
ON scope_grant(user_id, warehouse_id, owner_id, role_code)
WHERE revoked_at IS NULL;

CREATE UNIQUE INDEX uq_approval_origin
ON auth_audit(evidence_id)
WHERE kind = 'APPROVAL_COMMITTED';

CREATE UNIQUE INDEX uq_command_origin
ON auth_audit(command_id)
WHERE kind = 'COMMAND_COMMITTED';
```

부분 유일성은 최대 1행만 보장한다. 증빙 승인과 승인 행, 명령 성공과 최초 성공 행은 각각 같은 트랜잭션으로 기록한다. 해당 kind에서 참조 ID와 행위자, 성공 판정은 필수다. 승인 행은 grant_id도 필수다. 일별 검산으로 신규 승인·소비 증빙과 성공 명령의 근거 누락을 찾는다. 재전송과 권한 재검사는 다른 kind로 남긴다.

미회수 유일성은 미래 예약과 과거 기간 중첩을 모두 해결하지 못한다. 초기에는 서버 현재 시각으로 즉시 부여·회수만 허용한다. 과거 소급 수정과 예약 부여는 제외한다. 현재 접근은 활성 사용자와 valid_from ≤ t, revoked_at IS NULL을 확인한다. 이력 조회는 시작 포함·회수 제외로 계산한다. 재활성화로 이전 승인이 살아나지 않도록 비활성화 시 미회수 권한을 함께 종료하는 안을 권고한다.

## 3. 조회와 실행 경로

```sql
-- 단일 업무 예시. 허용 역할은 서버 정책이 결정한다.
SELECT s.slice_id, s.on_hand_qty
FROM stock_slice s
WHERE EXISTS (
  SELECT 1 FROM scope_grant g
  JOIN wms_user u ON u.user_id = g.user_id
  WHERE u.user_id = :authenticated_user AND u.status = 'ACTIVE'
    AND g.warehouse_id = s.warehouse_id AND g.owner_id = s.owner_id
    AND g.role_code IN (:role_1, :role_2)
    AND g.valid_from <= :now_ms AND g.revoked_at IS NULL
);
```

역할이 둘이어도 같은 재고를 한 번만 집계한다. 허용 역할이 비면 거절한다. 검색 조건과 권한 필터를 집계·페이지 처리 전에 적용한다. 역할 목록은 사용자가 공급할 수 없다. 구획 500만 건에서는 허용 쌍을 먼저 중복 제거해 구획으로 접근하는 방식도 비교한다. 실측 전 추가 인덱스를 확정하지 않는다. 감사 조회는 (actor_id, occurred_at), (evidence_id, occurred_at)을 후보로 두고 쓰기 비용을 측정한다.

|실제 경로|확인한 구조|보완 제안|
|---|---|---|
|[business_engine.rb](../../app/prj001/lib/business_engine.rb)|authorize 뒤 replay에서 해시와 결과 확인. request_key는 WMS 범위|최초 행위자 일치 확인 뒤 해시 비교 및 반환. 키에 사용자 추가 시 같은 업무가 재실행될 수 있어 기존 UK 유지|
|[documents.rb](../../app/prj001/lib/documents.rb), [receipt_document.rb](../../app/prj001/lib/receipt_document.rb)|전표 전용 경로와 복수 상세 권한 검사 존재|모든 상세의 실제 범위 확인. 같은 창고·화주여야 하는 기존 제약 유지. 재현·원천 중복 경로도 결과 노출 검사|
|[count_evidence.rb](../../app/prj001/lib/count_evidence.rb)|register는 호출자가 counted_by 공급. approve의 permission은 action, actor, scope만 받음|본인 등록만 허용. 승인 서비스에서 잠근 행의 counted_by와 비교하고 조건부 UPDATE에도 자기승인 금지 추가 검토|
|[restrictions.rb](../../app/prj001/lib/restrictions.rb), [outbound_changes.rb](../../app/prj001/lib/outbound_changes.rb)|두 경로에 비영속 분기 존재|ADR-DEV-011 최신 승인에 따라 SHORTAGE_COUNT와 MISSING 모두 영속 승인 증빙 필요. 다른 처분에 확대하지 않음|

### 감사 행을 분리해 읽는 방법

|순서|kind|actor|checked_user|grant|증빙|명령|
|---|---|---|---|---|---|---|
|1|APPROVAL_COMMITTED|2|2|13|501|없음|
|2|APPROVER_RECHECK|3|2|13|501|701|
|3|COMMAND_COMMITTED|3|3|14|501|701|
|4|REPLAY_ALLOWED|3|3|14|501|701|

위 표는 회수 전 성공 예다. 신규 실행은 현재 실행권과 승인자의 권한을 모두 확인한다. 승인 근거가 여러 개면 서버가 선택한 한 건을 기록한다. 승인 근거 사용자·창고·화주·역할·정책 버전도 검증한다. 같은 grant_id라도 현 정책에서 승인 권한을 잃었으면 거절한다. 재전송은 현재 요청자의 권한, 최초 성공자, 범위, 본문을 확인하고 소비를 반복하지 않는다. 미매핑 과거 명령의 결과는 일반 요청으로 반환하지 않는다.

실패 시 업무와 성공 감사는 함께 롤백한다. 거절은 롤백 후 별도 시도로 기록한다. 성공 근거를 보존할 수 없으면 쓰기를 중단한다. 정책이 감사 로그의 주기적 삭제를 요구한다면 승인·최초 실행 근거를 별도 영속 관계나 기존 업무 열로 이관해야 한다. 이때 3표 전제를 다시 검토한다.

## 4. 승인 후 권한을 회수했다가 다시 부여하면

증빙 501이 시각 10에 권한 13으로 승인됐고 아직 소비되지 않았다고 가정한다. 시각 20에 회수하고 21에 권한 23을 부여한다.

|기준|시각 19|시각 20|시각 21|대가|
|---|---|---|---|---|
|현재 승인 역할만 확인|허용|거절|허용|과거 증빙이 다시 유효해짐|
|당시 부여 건과 현재 권한 모두 확인|허용|거절|거절|취소 후 재관측·재승인 필요|

두 번째 안을 권고한다. 권한 회수 당시의 의도를 유지할 수 있다. 기존 승인 정책은 현재 권한 검사를 요구하며 재부여의 효과는 별도 결정이다. 관측 이후 이동·수량·기사용 검사는 어느 안에서도 유지한다. 회수와 소비 경쟁은 승인자·실행자 행을 정렬해 잠근 후 재검사하는 방안을 P07에서 검증한다.

## 5. 언제 테이블을 늘릴까

|조건|판단|
|---|---|
|고정 역할, 일대일 계정, 감사 근거 보존|3표 유지. 정책 버전과 실제 매핑 원본을 함께 보관|
|업무 관리자가 배포 없이 역할을 편집|ROLE, ROLE_PERMISSION을 분리하고 변경 효력과 과거 버전을 보존. 권한 코드도 운영 편집하면 PERMISSION 추가 검토|
|인증 제공자 여러 곳에서 동일인이 로그인|동일 인물 식별과 로그인 계정을 분리. 그렇지 않으면 다른 계정으로 자기승인 가능|
|창고 단위 계약이 종료될 수 있음|계약 원천의 유효성을 별도 검사. PARTY 존재만으로 화주 자격을 인정하지 않음|
|ERP 법인·부서·사업장 권한|창고와 화주로 대체하지 않는다. 신규 업무의 식별 관계를 도출한 뒤 공통화 여부 결정|

**검토 순서** · ① 재부여 후 과거 승인 효력 ② 등록자와 실행자 겸직 허용 여부 ③ 최초 성공·승인 근거 보존 정책. 초기 권고는 승인자와 나머지 직무의 분리다. 등록자와 실행자는 각각의 권한이 있으면 겸직을 허용한다. 세 명 필수 정책과 구별한다. AI는 별도 권한을 더하지 않고 사용자와 도구 허용 범위의 교집합만 읽는다.

참고 자료 · [OpenID Connect Core §5.7](https://openid.net/specs/openid-connect-core-1_0.html#ClaimStability) · [OWASP Authorization Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Authorization_Cheat_Sheet.html)
