---
id: PRJ-001-AUTH-04-F
status: ready
date: 2026-12-17
baseline: 9054833
---
# AUTH-04 F · 권한 및 감사 후속 구현

[승인 D16~D21](../30-decisions/ADR-DEV-015-AUTH-04.md) · [기존 작업](PRJ-001-AUTH-04.md) · [인수 기준](PRJ-001-AUTH-04-F-tests.md) · [인계 문구](PRJ-001-AUTH-04-F-prompt.md)

## 시작과 경계

Claude Code가 기존 auth-04에서 A~E 이후 변경을 이어간다. ChatGPT는 결과를 독립 검증한다. 기준은 [9054833 구현 결과](https://github.com/smg10djr/PRJ-001/blob/9054833bb71ab374699c7fae0e2cc8de844c2880/docs/50-results/PRJ-001-AUTH-04-result.md)다. Git 상태와 최신 원격 차이를 확인하고 로컬 작업을 보존한다. main의 승인 문서를 읽고 브랜치에 반영할 때 양쪽 작업 일지를 모두 유지한다. 기존 결과서 9항은 당시 기록으로 보존하고 후속 결과서에서 결정 ID를 연결한다.

허용 대상은 아래 구현·관련 시험·기존 시험 도우미·README·결과 문서다. 역할 매핑 변경 시 기존 정책 버전 산식을 유지하고 이전 감사 행을 다시 쓰지 않는다. DDL, 트리거, 기존 UK, 승인 YAML, CI, P09-02와 실제 인증기관은 변경 대상에서 제외한다. 구현 후 auth-04에 일반 푸시하고 main 병합은 별도 검토한다.

## F1 · 실제 스키마 검증 D16

app/labs/auth04/check.py에서 patch_15, D8_COLUMN, D8_RULES 의존을 제거한다. 선행 6개와 app/prj001/db/15_count_evidence.sql, 16_auth.sql을 실제 순서로 빈 메모리 DB에 적재한다. 16_auth.draft.sql을 대신 읽지 않는다. 기존 T01~23 기대값과 트리거 0개를 유지한다. 열이 없거나 승인 부여 복합 FK의 열·순서가 틀리면 실패하도록 별도로 확인한다. 구버전 업그레이드는 기존 업그레이드 시험에서 검증한다.

## F2 · 전역 계정과 쌍별 부여 D17

대상은 app/wms/lib/wms 아래 user_admin.rb, grants.rb, roles.rb, bootstrap.rb, 필요 시 별도 전역 권한 판정 객체와 설정·운영 문서다.

|행위|ACCOUNT_ADMIN|USER_ADMIN만 보유|
|---|---|---|
|create_user!, disable!, enable!|허용|항상 거절|
|일반 역할 grant!, revoke!|허용|정확한 창고·화주 쌍만 허용|
|USER_ADMIN 역할 부여·회수|허용|거절|
|자기 관리·자기 권한 변경|거절|거절|
|일반 grant!로 ACCOUNT_ADMIN 부여|거절|거절|

- 전역 권한은 계정 관리에만 적용한다. 반입·실사·조회 권한을 자동 부여하지 않는다. 임의 쌍에 ACCOUNT_ADMIN을 저장하거나 Grants.any_open? 결과를 전역 권한으로 해석하지 않는다.
- **구현 제안** · 신뢰된 서버 설정에서 명시한 외부 신원 쌍(issuer, subject)과 인증된 ACTIVE 사용자의 일치를 전용 객체로 검사한다. 시험에서는 주입 가능한 검증 대역을 쓴다. 설정 누락·오류·비활성은 전역 작업 거절이다. 요청 본문·일반 역할 부여·BOOTSTRAP 이력만으로 전역 권한을 얻을 수 없다. 운영 계정의 실제 값은 저장소에 남기지 않는다.
- D15의 첫 사용자와 지정 범위 부여는 보존한다. 최초 계정 운영자는 별도로 지정한다. 이미 등록한 DB를 다시 초기화하지 않는다. 전역 관리자 교체 시 후임의 활성 상태와 권한을 먼저 검증한다. 마지막 관리자 상실을 막고 설정 변경·복구 절차를 README에 기록한다.
- 권한 재검사와 대상 상태 변경을 같은 트랜잭션에서 수행한다. 전역 중지는 모든 쌍의 부여·회수 감사·계정 중지를 원자적으로 처리한다. 재활성화 시 이전 권한을 복원하지 않는다. 부여 0건 사용자가 모든 범위 관리자의 대상이 되는 빈 집합 판정을 금지한다.

## F3 · 권한 거절 기록 D18·D19

대상은 engine_gateway.rb, execution_policy.rb, evidence_service.rb, audit.rb 및 공통 분류기와 관련 시험이다.

|분류|예시|기록|
|---|---|---|
|권한·직무 위반|NO_GRANT, GRANT_REVOKED, NOT_OWNER, NOT_ORIGIN, SELF_APPROVAL, 승인자 본인 실행|AUTH_AUDIT DENIED 1행|
|업무 실패|QTY, COUNT_VARIANCE, 상태 불일치, 정상적인 중복·본문 충돌|업무 오류 로그, DENIED 0행|
|시스템 장애|DB 오류, BUSY 소진, 저장 실패|운영 로그와 경보, DENIED 0행|

HTTP 상태 또는 예외 클래스 하나로 분류하지 않는다. 예를 들어 승인자 권한 상실과 증빙 자료 오류가 같은 외부 사유가 될 수 있으므로 정책 검사 지점에서 제한된 내부 사유 코드를 전달한다. 임의 예외 메시지를 감사 코드로 저장하지 않는다. 최초 시도와 재시도는 추적 번호로 묶고 시도 ID는 분리한다.

EvidenceService.register는 보류·검수에서 실제 범위를 확인하고 권한 없는 요청에 기존 원천 중복 결과를 노출하지 않는다. approve·cancel의 권한 부족 및 자기 승인도 포함한다. 최종 거절은 업무 트랜잭션이 실제로 종료된 후 단일 경계에서 기록한다. 서비스와 Gateway가 중복 기록하지 않는다. 롤백된 증빙·명령 ID나 확인하지 않은 FK를 넣지 않는다. 거절 감사 저장 실패 시 원래 거절을 유지하고 별도 경보를 남긴다. 성공 감사 실패는 계속 업무 전체 롤백이다. 원문 토큰·본문·개인정보는 로그에서 제외한다.

## F4 · 외부 오류와 요청키 D20·D21

대상은 app/wms/lib/wms/error_mapper.rb, API 오류 응답 경계, 테스트와 README다. app/prj001/lib/business_engine.rb의 collision 및 receipt_document.rb의 다건 충돌은 내부 진단을 그대로 유지하고 공통 외부 변환 지점에서 user 모드를 명확히 구분한다.

- 다른 키·같은 source_id에서 DUPLICATE_EVENT와 EVENT_CONFLICT는 둘 다 409 및 `{"error":{"code":"SOURCE_CONFLICT"}}`로 반환한다. line_no, params, 메시지, 기존 ID 등으로 구별되지 않아야 한다. 내부 진단은 보존한다.
- 같은 request_key는 재현 정책을 먼저 적용한다. 최초 실행자 근거 없음·타인·권한 상실은 403, 본인과 동일 본문은 기존 결과, 본인과 변경 본문은 409 REQUEST_CONFLICT다. 기존 legacy의 두 오류 코드를 유지한다.
- 최초 제출 전 키를 생성·저장하고 응답을 잃어도 같은 키·source_id·본문을 보낸다. 서버가 호출마다 새 키를 만들지 않는다. 기존 ERP 키는 현 계약대로 허용한다. UUID 권장은 이미 알려진 키의 선점 자체를 차단하지 않는다.

## 종료

[시험표](PRJ-001-AUTH-04-F-tests.md)대로 검증 후 docs/50-results/PRJ-001-AUTH-04-F-result.md에 기준·완료 SHA, 변경 파일, 시험별 기대/실제와 실패·미실행, 운영 설정 전제, 남은 위험을 기록한다. 진행표와 작업 일지를 갱신한다. AUTH-05 인증기관, AT16 AI, AT18 PostgreSQL은 별도다.
