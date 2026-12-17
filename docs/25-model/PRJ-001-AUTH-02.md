---
id: PRJ-001-AUTH-02
status: review
date: 2026-12-17
baseline: 269b8ec
---
# AUTH-02 · 권한 물리 설계와 실사 확정 시뮬레이션

[승인 D1~D5](../30-decisions/ADR-DEV-013-AUTH-Policy.md) · [ERD 32개](PRJ-001-Integrated-ERD-v2.5.md) · [실험 DDL](../../app/labs/auth02/auth02.draft.sql) · [검증 기록](../50-results/PRJ-001-AUTH-02-result.md)

## 1. 물리 사전

SQLite STRICT 기준이다. ID와 시각은 INTEGER, 나머지는 TEXT다. 시각은 UTC 밀리초이며 아래 예시에서는 순서를 보여주기 위해 작은 정수를 쓴다. ?는 NULL 허용이다. 업무 식별자는 외부 요청에서 받지 않고 서버가 발급한다.

|테이블|컬럼|의미와 규칙|
|---|---|---|
|WMS_USER|user_id PK, issuer, subject|외부 계정 쌍 UK. 사용자 번호와 계정 연결은 바꾸거나 재사용하지 않는다.|
|〃|status, created_at, disabled_at?|ACTIVE이면 중지 시각 없음. DISABLED이면 생성 이후의 중지 시각 필요|
|SCOPE_GRANT|grant_id PK, user_id, warehouse_id, owner_id, role_code|사용자·WAREHOUSE·PARTY FK와 서버 역할 코드. 한 행은 부여 1회|
|〃|valid_from, granted_by, revoked_at?, revoked_by?|부여자·회수자는 사용자 FK. 자기 부여 금지. 회수 일시와 담당자를 같이 쓴다.|
|AUTH_AUDIT|audit_id PK, attempt_id, kind, occurred_at|같은 호출 안에서 판정 여러 건 가능. 재전송 시 새 시도 번호|
|〃|actor_id?, checked_user_id?, grant_id?, warehouse_id?, owner_id?|행위자·검사 대상 사용자 FK. 근거가 있으면 검사 대상·창고·화주 모두 필요|
|〃|evidence_id?, command_id?|실재하는 증빙과 명령 FK. 롤백한 신규 명령을 참조하지 않는다.|
|〃|action_code, decision, reason_code, policy_version|업무, 허용·거절, 사유, 재현할 수 있는 정책 버전|
|〃|channel, agent_id?|API, UI, AI, OPS. AI에는 에이전트 ID가 필요하다.|

### 단일 FK로 부족한 이유

실행자 1이 승인자 2의 권한 23을 재검사할 때 actor_id=1, checked_user_id=2다. grant_id만 FK로 두면 권한 23을 사용자 1의 증빙으로 잘못 기록할 수 있다. 부모의 (grant_id, user_id, warehouse_id, owner_id) UK와 자식의 (grant_id, checked_user_id, warehouse_id, owner_id) 복합 FK를 대응시킨다. 부모 PK와 중복되는 인덱스 한 개 비용이 발생한다. 부분 NULL로 검사가 생략되지 않도록 CHECK를 함께 둔다.

|키·인덱스|목적|
|---|---|
|uq_grant_open|미회수 행에서만 사용자·창고·화주·역할 유일. 즉시 부여와 회수 기준|
|uq_approval_origin|APPROVAL_COMMITTED의 evidence_id 유일|
|uq_command_origin|COMMAND_COMMITTED의 command_id 유일|
|ix_auth_actor, ix_auth_evidence|행위자·증빙별 기간 조회. P08에서 쓰기 비용 검증|

부분 UK가 보장하는 것은 최대 1건이다. 누락 방지는 승인·최초 성공과 감사 INSERT를 같은 트랜잭션에서 처리하고 정기 대사로 확인한다. 승인 행의 사용자·범위와 증빙의 approved_by·창고·화주 일치는 서비스에서도 검증한다. 유효한 화주 계약 여부, 권한 코드의 허용 목록과 효력은 FK만으로 해결되지 않는다.

## 2. D2 정책과 검사 위치

|역할|업무|
|---|---|
|COUNTER|EVIDENCE_REGISTER|
|SUPERVISOR|EVIDENCE_APPROVE|
|CANCELLER|EVIDENCE_CANCEL|
|COUNT_EXECUTOR|SHORTAGE_COUNT|
|LOSS_EXECUTOR|CHECK_DISPOSE 중 MISSING|

초기 매핑은 [역할 초안](../30-decisions/ADR-DEV-012-AUTH-01.md)에서 필요한 부분을 가져온 검증용 lab-v1이다. 실제 릴리스에서는 배포한 코드와 버전·체크섬을 같이 보존한다. 미등록 코드는 거절한다. 여러 역할이 겹치면 승인 시 실제 선택한 부여 번호를 기록하고 소비 시 그 번호 자체를 확인한다. 다른 활성 부여가 있다는 이유로 대신 통과시킬 수 없다.

1. 서버가 확인한 주체와 실제 보류·검수 자료에서 범위를 구한다. 등록 시 counted_by를 고정한다. 초기 대리 등록은 제외한다.
2. 승인 시 권한, 미승인 상태, counted_by와 승인자 불일치를 확인한다. 조건부 UPDATE 1건과 APPROVAL_COMMITTED 1건을 같이 커밋한다.
3. 실행권 확인 뒤 기존 명령이면 최초 실행자·범위·본문과 완료 결과를 확인한다. 이미 완료된 요청은 다시 소비하지 않는다. 원래 명령의 UK(source_system, request_key)는 유지한다.
4. 신규 명령이면 승인 근거에서 grant_id를 읽는다. 해당 부여 행, 현재 사용자 상태, 현행 승인 권한, 목적, 업무 범위와 D4를 모두 확인한다. 원장 위치·수량·보류 또는 검수 잔량 검사도 유지한다. 승인 근거가 없으면 거절한다.
5. 승인자 재검사와 최초 성공 감사는 업무 커밋에 포함한다. 실패는 전체 롤백 후 별도 거절 기록으로 남긴다. 재전송 시 새로운 최초 성공 행은 만들지 않는다.

## 3. 실사 100 → 90 단계별 DML

사전자료는 창고 1, 화주 1, 상품 1, 구획 2, 보류 8이다. 과거 기초 명령 600으로 원장 +100과 보류 10을 준비했다. 기존 증빙 수량 열은 1/1000 단위이므로 장부 100000, 관측 90000, 승인 감모량 10000이다. 현재고와 수불은 업무 수량 단위다. 표에서 I는 INSERT, U는 UPDATE다.

|단계|업무 테이블의 변경|AUTH_AUDIT의 신규 행|결과|
|---|---|---|---|
|01 사용자 등록|WMS_USER I 4건. 1 실사·실행, 2 승인, 3 취소·보조 실행, 9 실험 운영자|초기 계정 준비는 실험 범위 밖|4명 활성|
|02 부여|SCOPE_GRANT I 7건. 1에게 11 등록·12 실행·15 승인, 2에게 13 승인·14 실행, 3에게 16 취소·17 실행|GRANTED 7|겸직 충돌을 시험할 수 있도록 양쪽에 역할 부여|
|03 관측|COUNT_EVIDENCE I 501, 원천 R501|REGISTERED 1|PENDING|
|04 본인 승인 시도|U 0건|DENIED 1|사용자 1은 승인 역할 15가 있어도 거절|
|05 승인|COUNT_EVIDENCE U 501|APPROVAL_COMMITTED 1, 근거 13|APPROVED|
|06 승인자 실행 시도|명령·재고 변경 0|DENIED 1|사용자 2에게 실행권 14가 있어도 거절|
|07 회수|SCOPE_GRANT U 13, 회수자 9|REVOKED 1, 실행 재시도 DENIED 1|증빙은 승인 상태이나 소비 불가|
|08 재부여|SCOPE_GRANT I 23|GRANTED 1, 실행 재시도 DENIED 1|13과 23이 달라 501 사용 불가|
|09 취소|COUNT_EVIDENCE U 501|CANCELLED 1|기존 승인자와 근거 13 보존|
|10 재관측·승인|COUNT_EVIDENCE I 502 원천 R502, U 승인|REGISTERED 1, APPROVAL_COMMITTED 1 근거 23|새 관측을 등록. 기존 행 덮어쓰기 금지|
|11 장애 주입|아래 성공 분개를 수행한 뒤 COMMIT 전 ROLLBACK|성공 감사도 롤백, DENIED 1만 별도 기록|502 승인 유지, 재고 100, 보류 10|
|12 재시도|아래 명령 701 처리|APPROVER_RECHECK 1, COMMAND_COMMITTED 1|재고 90, 보류 0|
|13 재전송|재고·원장 변경 0|REPLAY_ALLOWED 1, 다른 사용자와 본문 변경 DENIED 2|기존 성공만 반환|
|14 계정 중지|WMS_USER U 1|중지 후 재전송 DENIED 1|결과 반환 차단|

### 단계 12의 한 트랜잭션

|순서|테이블|작업|값|
|---|---|---|---|
|1|COMMAND_RECEIPT|I|701, WMS, K701|
|2|AUTH_AUDIT|I|행위자 1, 검사 대상 2, 근거 23, 증빙 502|
|3|WORK_EVENT|I|710 SHORTAGE_COUNT 부모|
|4|COUNT_EVIDENCE|U|502 APPROVED → CONSUMED, consumed_event_id=710|
|5|WORK_EVENT|I|711 RELEASE_HOLD, 보류 증감 -10|
|6|STOCK_HOLD|U|8 해제 시각 기록|
|7|WORK_EVENT|I|712 ADJUST_OUT|
|8|STOCK_LEDGER|I|712의 1번 행, on_hand_delta=-10|
|9|STOCK_SLICE|U|구획 2의 on_hand_qty 100 → 90|
|10|AUTH_AUDIT|I|최초 실행자 1, 근거 12, 명령 701|

합계 I 7건, U 3건이다. 개방 보류는 10에서 0이 되며 기존 보류 행을 삭제하지 않는다. 기초 100에 감소 10을 반영한 원장 합계와 현재고가 90으로 일치한다. 감모 0이면 승인 증빙 소비와 해제는 유지하고 7~9의 감소 처리는 생략한다. 이 문서의 실행 예시는 감모 10이다.

## 4. 적용 전 검토 및 복구

- [실험 DDL](../../app/labs/auth02/auth02.draft.sql)은 신규 세 표에만 보호 트리거 6개를 둔 후보안이다. 승인·최초 성공 근거 UPDATE/DELETE 방지, 부여 건의 회수 외 변경·삭제 방지, 사용자 신원 변경·삭제 방지다. 기존 업무 표는 수정하지 않는다. 운영 채택 전 별도 검토한다.
- SQLite 모든 쓰기 연결에 foreign_keys와 recursive_triggers가 켜져야 한다. 후자가 꺼지면 REPLACE가 삭제 보호를 우회할 수 있다. 직접 SQL 쓰기는 제한하고 승인 근거·정책 원본은 복구 가능한 별도 백업을 둔다. 단일 DB 파일만으로 영구 보존을 입증할 수 없다.
- 이관 전 백업과 복구 연습 → 기존 숫자 사용자 매핑 검토 → 누락 근거와 미완료 실사 격리 → 신규 스키마·권한 적재 → 거절 시험과 실제 명령 대사 → 쓰기 재개 순으로 진행한다. 식별이 불가능한 과거 근거를 생성하지 않는다. 실패하면 쓰기를 닫고 신규 근거와 회수 내역을 보전한 뒤 재개한다.
- 계정 중지 실험은 활성 상태만 검사했다. 재활성화 전에 미회수 부여를 함께 종료하거나 재검토하는 절차가 필요하다. 권한 부여자 검증과 최초 관리자 등록은 별도 운영 정책이다.
- 실제 적용 전 Rails 요청·엔진 콜백·MISSING 전량 차감·동시 취소를 확인하고 P07에서 회수와 소비 경합을 두 세션으로 검증한다.
