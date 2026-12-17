---
id: PRJ-001-AUTH-04-F-result
status: implemented
date: 2026-12-17
---
# AUTH-04 F단계 구현 결과 (D16~D21)

[결정](../30-decisions/ADR-DEV-015-AUTH-04.md) · [작업서](../40-tasks/PRJ-001-AUTH-04-F.md) · [시험 기준](../40-tasks/PRJ-001-AUTH-04-F-tests.md) · 이전 결과 [AUTH-04](PRJ-001-AUTH-04-result.md)(9절의 질문 5건은 기록으로 보존, 아래에서 결정 번호로 연결) · 브랜치 `auth-04` (main에 병합하지 않음)

## 1. 요약

|단계|결정|내용|
|---|---|---|
|F1|D16|`app/labs/auth04/check.py`가 15·16번 실제 DDL을 순서대로 적재한다. 열·복합 FK 모양을 T24·T25로 확인한다.|
|F2|D17|전역 계정 권한(ACCOUNT_ADMIN)과 범위 관리자(USER_ADMIN) 분리. 전역 권한은 저장 역할이 아니라 서버 설정의 신원 쌍과 ACTIVE 사용자의 일치로만 성립한다.|
|F3|D18·D19|권한·직무 거절만 DENIED 1행. 업무 실패·시스템 장애는 운영 로그와 경보. 증빙 등록·승인·취소 거절 감사.|
|F4|D20·D21|user 모드 원천 충돌 409 `SOURCE_CONFLICT` 통일, 요청키 재전송 규칙 문서화.|
|F19|—|실제 SQLite 파일 DB, 독립 연결 2개, 동기화 지점이 있는 경합 시험.|

기준 SHA `9054833`, 최종 SHA는 12절. DDL·트리거·기존 UK·승인 YAML·CI·P09-02·실제 인증기관은 변경하지 않았다.

## 2. 커밋

|커밋|내용|
|---|---|
|e6b2118|origin/main(D16~D21 승인 기록, F 작업서) 병합. 충돌 없음|
|8faadd5|F1|
|e4212a1|F2|
|314a595|F3|
|d0e49d5|F4·F19|
|이후|리뷰 반영, 결과·진행·작업 일지 문서(12절)|

## 3. 변경 파일

- 검증 도구: `app/labs/auth04/check.py`(수정), `f02_test.py`(신규)
- 전역 권한: `app/wms/lib/wms/global_authority.rb`(신규), `user_admin.rb`, `config/initializers/wms.rb`, `bin/wms_account_admin_status`(신규), `bin/wms_bootstrap`
- 거절 기록: `lib/wms/ops.rb`(신규), `execution_policy.rb`, `engine_gateway.rb`, `evidence_service.rb`, `error_mapper.rb`
- 시험: `test/lib/wms/{account_admin,refusal_audit,concurrency}_test.rb`, `test/integration/api/v1/receipts_f4_test.rb`(신규), `test/support/auth_support.rb`(전역 관리자 설정 한 줄)
- 문서: `app/wms/README.md`, 진행 현황, 작업 일지, 이 문서

기존 시험의 기대값·허용 오차는 바꾸지 않았다. `auth_support.rb`는 시험 도우미이며 부트스트랩 관리자를 전역 관리자로 설정하는 한 줄만 더했다. 기존 시험이 `authorize_for`를 2인자 람다로 대체하므로 메서드 시그니처를 늘리지 않고 추적 번호를 정책 객체의 접근자로 넘겼다.

## 4. 실행 명령과 결과

|명령|결과|
|---|---|
|`python3 -I app/labs/auth04/check.py`|25/25 통과(T01~T23 기대값 유지 + T24·T25). 트리거 0, FK 검사 깨끗|
|`python3 -I app/labs/auth04/f02_test.py`|5/5 통과|
|`python3 tools/schema_erd.py --check`|ERD up to date|
|`cd app/prj001 && ruby bin/check.rb`|CHECK PASS(10단계). EX-007 28표 78행, 불변식, a7 150건 2139단언, precision 5, reservation 7, daily 9, recheck 7, p06 16, rails 132건 821단언, auth 13건 99단언(리뷰 반영 후 최종)|

`v_auth_errors`는 모든 F 시험 끝에서 0행(`assert_auth_clean`)이다. 이전 단계에서 알려진 `app/labs/review_p06/counterexamples_test.rb` 오류 2건은 P06-B-02부터 있던 것으로 F와 무관하다.

## 5. 시험별 기대값과 실제값

|ID|기대|실제|파일|
|---|---|---|---|
|F01|실제 DDL로 T01~T25 통과, 트리거 0|통과(25/25)|f02_test.py, check.py|
|F02|열·복합 FK가 없거나 순서가 틀리면 검사 실패, 실제 DDL 파일은 불변|F02a·b·c·d 통과. 순서를 바꾸면 SQLite가 FK 불일치를 내며 종료 코드 1|f02_test.py|
|F03|범위 관리자는 자기 쌍만 일반 역할 부여·회수|통과. 다른 쌍 2곳 부여·회수 거절, 상태 불변|account_admin_test.rb|
|F04|범위 관리자는 사용자 생성·중지·재활성화 불가|통과(DENIED, 상태 불변)|account_admin_test.rb|
|F05|위임·자기 관리·ACCOUNT_ADMIN 저장은 모두 거절|통과(DENIED, SELF_ADMIN, RESERVED_ROLE). ACCOUNT_ADMIN 행 0|account_admin_test.rb|
|F06|전역 관리자의 생성·USER_ADMIN 관리·다중 쌍 중지와 재활성화|통과. 부여 0건인 전역 관리자도 가능, 중지는 REVOKED 2행 + USER_DISABLED, 재활성화는 복원 없음|account_admin_test.rb|
|F07|회수·중지 중 감사 실패 시 전부 롤백|통과(상태·부여·감사 불변)|account_admin_test.rb|
|F08|설정 누락·오류·비활성·BOOTSTRAP만으로 전역 권한 없음, 마지막 관리자 보호|통과. 9가지 잘못된 설정 거절, 호출 가능한 대역은 허용, 비활성 거절, 후임 미생성 상태 집계, 업무 권한 없는 전역 관리자의 업무 호출은 NO_GRANT 거절|account_admin_test.rb|
|F09|권한 회수·타인 재전송·최초 근거 없음 각 시도에 DENIED 1건, 원래 응답 유지|통과. NOT_OWNER, NOT_ORIGIN, NO_GRANT, GRANT_REVOKED, 시도 ID 분리, 추적 번호 공유|refusal_audit_test.rb|
|F10|수량·실사 범위·본문 충돌은 업무 로그 각 1건, DENIED 0|통과(`PASS_LIMIT`, `REQUEST_CONFLICT`, `COUNT_VARIANCE`)|refusal_audit_test.rb|
|F11|BUSY 후 성공은 중간 기록 0, 소진·DB 오류는 운영 로그, DENIED 0|통과. 소진은 busy=true·시도 3, DB 오류 로그에 예외 메시지 없음|refusal_audit_test.rb|
|F12|등록·승인·취소 권한 부족과 자기 승인 각 최종 거절 1건, 변경 없음, FK 오류 0|통과(NO_GRANT×3, SELF_APPROVAL, 증빙 표 불변)|refusal_audit_test.rb|
|F13|미허용 쌍의 기존 원천 비공개, 없는 ID에 대한 감사 FK 없음|통과. 같은 원천·본문 변경·새 원천 모두 같은 오류 클래스·메시지. 문자열·실수·배열 id는 `ID`로 거절(리뷰 반영)|refusal_audit_test.rb|
|F14|거절 감사 실패는 원래 거절 + 경보, 성공 감사 실패는 전체 롤백|통과. 경보 2건, 성공 감사 실패 시 업무 표·증빙 상태 불변|refusal_audit_test.rb|
|F15|user 모드 원천 충돌은 409 `SOURCE_CONFLICT`|통과. 같은 내용·마지막 줄 변경·첫 줄 변경·다른 실행자의 응답 본문이 동일, 내부 로그는 DUPLICATE_EVENT/EVENT_CONFLICT 구분|receipts_f4_test.rb|
|F16|legacy는 두 코드 유지|통과|receipts_f4_test.rb|
|F17|같은 키: 본인 동일 본문 200, 본인 변경 본문 409 REQUEST_CONFLICT, 타인·근거 없음·권한 상실 403|통과|receipts_f4_test.rb|
|F18|UUID v4와 ERP 키를 응답 유실 후 재전송하면 한 번만 실행|통과. 재전송 시 업무 행 불변, COMMAND_COMMITTED와 REPLAY_ALLOWED 각 2|receipts_f4_test.rb|
|F19|두 실제 연결의 같은 키 경합과 회수·실행 순서|통과 4건. 아래 6절|concurrency_test.rb|

## 6. F19 경합 시험 기록

SQLite 파일 DB, 스레드마다 독립 연결, 큐 동기화. 단일 연결 모의인 AT12와 다르다. 대기 중인 스레드가 락에 도달할 시간을 주려고 0.4초 sleep을 쓴다. 3회 반복에서 같은 결과였다.

|경우|관측|
|---|---|
|같은 키 동시 전송(busy timeout 5000ms)|명령 1건, 두 번째는 락 대기 후 저장된 결과. COMMAND_COMMITTED 1, REPLAY_ALLOWED 1, BUSY 재시도 0|
|대기가 busy timeout(30ms)을 넘김|3회 시도(재시도 2회) 후 BUSY, 쓰기 0, DENIED 0. 락이 풀린 뒤 같은 키 재전송은 저장 결과|
|실행 중 회수 요청(실행이 먼저)|회수는 락 대기, 실행 커밋 → 회수. 실행 감사 번호 < 회수 감사 번호, 이후 요청은 NO_GRANT|
|회수 중 실행 요청(회수가 먼저)|간이 검사 통과 후 트랜잭션 안 재확인에서 GRANT_REVOKED, 업무 행 0, DENIED 1|

## 7. 운영 설정 가정

- 전역 권한: 환경변수 `WMS_ACCOUNT_ADMINS`(JSON `[[issuer, subject], ...]`). 값은 저장소에 없다. 비어 있거나 형식이 틀리면 전역 작업은 모두 거절된다. 변경 절차는 `app/wms/README.md`.
- 첫 관리자는 `bin/wms_bootstrap`으로 한 번 만든다(지정 범위 USER_ADMIN만). 전역 권한을 가지려면 같은 신원 쌍을 `WMS_ACCOUNT_ADMINS`에 넣어야 하며, 스크립트가 설정 여부를 알려 준다.
- 경보는 로그와 `ActiveSupport::Notifications` 이벤트(`wms.alarm`, `wms.system_fault`, `wms.business_rejection`)까지만 구현했다. 실제 알림 채널 연결은 운영 작업이다.

## 8. 5개 질문과 결정 연결

|이전 질문|결정|구현 위치|
|---|---|---|
|Q1 실제 DDL 검증|D16|F1|
|Q2 계정 관리 권한 분리|D17|F2|
|Q3 거절 기록 대상|D18|F3|
|Q4 증빙 거절 감사|D19|F3|
|Q5 원천 충돌 응답·요청키|D20·D21|F4|

## 9. 미실행·제외

- AT16(AI 채널)·AT18(PostgreSQL), 실제 인증기관·운영 DB·P09-02·PostgreSQL 전환은 F 범위 밖이라 실행하지 않았다.
- PostgreSQL 행 잠금·동시성은 판정하지 않았다(F19는 SQLite 직렬 쓰기 결과).
- 운영 알림 채널 연결, 실제 전역 관리자 신원 등록은 하지 않았다.

## 10. 남은 위험

- 전역 사용자 DB 행이 DISABLED가 된 뒤의 운영 복구 절차(DB 접근 운영자 개입)는 승인된 런북이 없다. README에 미결로만 적었다.
- 설정에서 마지막 전역 쌍을 지우는 것은 코드로 막을 수 없다(README 교체 절차로 관리).
- 보류·검수를 찾지 못하는 증빙 등록 요청은 범위를 알 수 없어, 어느 쌍에든 등록 권한이 있는 사용자에게는 대상 존재 여부가 보일 수 있다.
- F19의 sleep 기반 대기 시간은 매우 느린 환경에서 불충분할 수 있다.
- user 모드에서 원천 충돌 409는 해당 `source_id`가 어디선가 이미 쓰였다는 사실을 인증된 실행자에게 알린다(D20이 승인한 범위).

## 11. 독립 검토

일반 목적 에이전트(읽기 전용, `critical-reviewer` 형식 없음)가 F 단계 diff와 시험을 검토했다. **critical·high 없음.** 에이전트도 Rails 전체, `check.py`, `f02_test.py`를 실행해 통과를 확인했다(130/794, 25/25, 5/5). 기존 시험 기대값 변경 없음, 저장소에 실제 신원값 없음.

|#|심각도|내용|처리|
|---|---|---|---|
|1|medium|`register`에서 `hold_id`가 문자열이면 범위가 nil이 되어 `any_open?`로 판정되고, 스토어가 `"5"`를 정수로 바꿔 다른 쌍의 기존 원천이 드러남(F13 위반, 에이전트가 재현)|수정. 정수가 아닌 `hold_id`·`check_id`는 스토어 호출 전에 `ID`로 거절. 회귀 시험 추가|
|2|medium|`Ops.alarm`이 추적 번호·시도 ID·예외 클래스를 `UNKNOWN`으로 바꿈|수정(리뷰 도착 전 자체 발견). 별도 토큰 규칙 적용, F14에 단언 추가(추적 번호 UUID 형식, 예외 클래스, 예외 문장 미포함)|
|3|low|거절 사유가 기록됐는데 엔진이 다른 오류를 내면 DENIED도 업무 로그도 없음|수정. 기록된 사유와 엔진 오류가 일치할 때만 DENIED, 아니면 업무 로그. 시험 추가|
|4|low|주체 부재로 인한 `DENIED`가 어디에도 기록되지 않음|수정. 호출자 오류로 운영 로그(`wms.system_fault`)에 남김|
|5|low|F04 마지막 단언이 빈 해시끼리 비교해 실패할 수 없음|수정. 부여 표 불변과 대상 사용자 상태 단언으로 교체|
|6|low|시험 공백: F15 타인, F08 전역 관리자의 업무 권한, F19 타인 결과|F15 타인 실행자와 F08 업무 호출 거절을 추가. F19 타인 결과 비공개는 F17(비경합 403)로 갈음하고 경합 상태의 별도 시험은 **미구현**. F15 단건(`business_engine.rb` collision 경로)은 `RECEIPT_CONFIRM`이 문서 경로만 쓰므로 해당 없음|
|7|low|`f02_test.py` 판정이 느슨함|수정. F02a는 `FAIL T24`, F02c는 `FAIL T25`로 좁힘|
|8|low|F19가 sleep 기반 하한 검사|이월. 결과 일치(명령 수, 순서)는 결정적이고 3회 반복 안정. 위험으로 유지(10절)|

에이전트가 확인하지 못한 항목: PostgreSQL 동작, 실제 인증기관, 운영 설정 실제 값, CI.

## 12. 최종 상태

|항목|값|
|---|---|
|기준 SHA|`9054833`|
|구현·리뷰 반영 최종 SHA|`d12ba9d`(이 절을 기록하는 커밋은 그 다음이며 브랜치 끝은 `git log auth-04`로 확인)|
|최종 검증|`bin/check.rb` 10단계 통과(rails 132건 821단언), `check.py` 25/25, `f02_test.py` 5/5, ERD 최신|
|main 병합|하지 않음. ChatGPT 독립 검토 뒤 결정|

## 13. Wiki 참조와 갱신

참조: [운영지침](../wiki/운영지침.md), [지식 지도](../wiki/index.md)(main 7e18db0를 auth-04에 병합한 뒤 적용). 갱신: [권한관리](../wiki/업무/권한관리.md), [인증권한](../wiki/아키텍처/인증권한.md), [동시성제어](../wiki/아키텍처/동시성제어.md), [개발현황](../wiki/프로젝트관리/개발현황.md), [미결사항](../wiki/프로젝트관리/미결사항.md), [변경 기록](../wiki/log.md). 승인 문서와 이전 결과서(AUTH-04 9절 포함)는 보존했고 새 Wiki 페이지는 만들지 않았다. 지도 링크는 변경 없음. Wiki 링크 전수 점검은 하지 않았다(변경한 6개 파일의 링크 대상 존재만 확인).
