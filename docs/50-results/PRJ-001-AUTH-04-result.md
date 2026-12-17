---
id: PRJ-001-AUTH-04-result
status: implemented
date: 2026-12-17
---
# AUTH-04 구현 결과

[작업서](../40-tasks/PRJ-001-AUTH-04.md) · [ADR-DEV-014](../30-decisions/ADR-DEV-014-AUTH-04.md) · 브랜치 `auth-04` (main에 병합하지 않음)

## 1. 요약

권한 3표(`16_auth.sql`)와 `count_evidence.approved_grant_id`(D8), 엔진 정책 객체 계약(D9), Rails user 모드(검증기·역할 표·정책·사용자 관리·증빙 서비스·최초 관리자·게이트웨이), 기존 SQLite 업그레이드 명령을 구현했다. 단계 A→E 순서로 단계마다 `bin/check.rb`를 통과시킨 뒤 커밋했다. 트리거는 0개다. Rails migration·증빙/관리 HTTP 경로·PostgreSQL·P09-02는 건드리지 않았다.

## 2. 커밋

|단계|커밋|내용|
|---|---|---|
|A|2183dcf|`16_auth.sql`, `15_count_evidence.sql` D8 열, 로더 5곳, ERD 재생성|
|B|c6bb6f7|`execution_policy.rb`, 엔진 5개 호출 지점, `approved_grant_id` 소비 조건, EB01~09, `auth` 묶음 등록|
|C|6b9d216|Rails user 모드 전체|
|D|2fd9cc5|`bin/auth_upgrade.rb`와 시험 3건|
|E|6c90664 및 이후|Rails 시험 61건, 검토 반영, 문서|

## 3. 변경 파일(요약)

- DDL: `app/prj001/db/15_count_evidence.sql`(수정), `16_auth.sql`(신규)
- 엔진: `lib/execution_policy.rb`(신규), `business_engine.rb`, `documents.rb`, `receipt_document.rb`, `count_evidence.rb`, `restrictions.rb`, `outbound_changes.rb`, `bin/auth_upgrade.rb`(신규)
- Rails: `lib/wms/{auth/*,authenticator,principal,roles,execution_policy,user_admin,evidence_service,bootstrap,grants,audit,sql,clock,service_error,engine_gateway}.rb`, `bin/wms_bootstrap`, `config/initializers/wms.rb`, `api/base_controller.rb`, `receipts_controller.rb`
- 시험: `app/prj001/test/auth_test.rb`, Rails 시험 6개 파일과 `test/support/auth_support.rb`
- 기록: `harness.yml`(`auth` 등록), `CLAUDE.md`(E6), ERD 생성 문서, 진행 현황, 작업 일지, `app/wms/README.md`

기존 시험 변경은 적재 목록 추가(`p06_test`, `count_evidence_test`, `outbound_policy_test`)와, 사용자가 승인한 `count_evidence_test.rb` 위치 지정 INSERT의 `NULL` 한 줄뿐이다. 기대값·허용 오차는 바꾸지 않았다.

## 4. 실행 명령과 결과

|명령|결과|
|---|---|
|`ruby bin/check.rb`(app/prj001, 10단계)|CHECK PASS. EX-007 28표 78행, 불변식, a7 150건 2139단언, precision 5, reservation 7, daily 9, recheck 7, p06 16, rails 109건 527단언, auth 13건 99단언, 모두 실패·오류·건너뜀 0|
|`python3 tools/schema_erd.py --check`|ERD up to date|
|`python3 -I app/labs/auth02/check.py`, `auth02_review/review_check.py`, `auth03/check.py`|실행 완료(수정 없음). auth02_review는 probes 26, findings 11. 과거 자료이며 판정은 바꾸지 않음|
|`python3 -I app/labs/auth04/check.py`|**실패**: 메모리에서 15번에 열을 덧붙이는 패치가 이미 열이 있는 실제 파일과 겹쳐 `duplicate column name`. 단계 A 이후 예상된 결과이며 파일은 고치지 않음(질문 1)|
|`app/labs/review_p06/counterexamples_test.rb`|7건 중 오류 2건(P06-B-02 때부터 같은 상태, 이번 변경과 무관)|

실행 환경: Ruby 3.4.8, Rails 8.0.2, activerecord 8.0.2, SQLite 3.50.4(Python)·gem sqlite3 2.10.2(SQLite 3.54.1), Windows 11.

## 5. 시험별 기대와 실제

기대는 작업서 3.4·6.2와 AUTH-03 인수 기준이며, 실제는 모두 통과다.

|ID|파일|기대|실제|
|---|---|---|---|
|EB01~EB09|`test/auth_test.rb`|훅 호출 순서, 성공 감사 실패 시 전체 롤백, 재현 순서, 거절 시 해시 비교 비노출, 경합 후 새 트랜잭션 재현, 문서 4종·전표 일괄의 resource·scopes, lambda→Legacy, 승인 근거 불일치 소비 거절, permission DB 예외 전파|통과(EB05의 경합은 아래 7항 한계)|
|단계 D 3건|`test/auth_test.rb`|check 읽기 전용, apply 후 행 보존·NULL 근거·멱등, 실패 시 롤백과 원본 유지|통과|
|AT01~03|authenticator_test, receipts_auth_test|401/503/403, 엔진 호출 0, 본문 actor_id 등 400|통과|
|AT04·05·06|receipts_auth_test, execution_policy_test|교차 범위 403과 DENIED 감사, 전표 전체 거절, 사전 허용 후 회수 시 내부 거절|통과|
|AT07·08·09|evidence_service_test|자기 승인·승인자 확정 거절, 회수 후 재부여와 취소·재관측, 차이 0과 MISSING, 잘못된 증빙 변경 0|통과|
|AT10·11·12|receipts_auth_test|감사 실패 롤백, 본인만 재현(403/403/409), 경합 패자 재검사|통과|
|AT13·17|execution_policy_test, receipts_auth_test|같은 701을 두 표에 두어도 각 FK에 본래 실행자만 연결, 전표·명령·일괄 감사 분리|통과|
|AT14·15|receipts_auth_test, evidence_service_test|BUSY마다 새 정책, 3회 후 503, 업무 거절은 재시도 0, DB 예외와 거절 구분|통과|
|AT19·20·21|receipts_auth_test, user_admin_test, evidence_service_test|legacy 유지와 user 모드 과거 명령 403, 중지·재활성 후 구 부여 무효, NULL·취소 후 재사용·승인 감사 실패 롤백|통과|
|D10·D11·D12·D15|user_admin_test, auth_integrity_test|v_auth_errors 0행, 변조 탐지, REPLACE/DELETE 정적 검사, VACUUM INTO 백업, 서버 시각, bootstrap 1회|통과|

## 6. 미실행

- AT16(AI 변경 시도·조회권 회수): AI 연결이 없어 미실행.
- AT18(두 세션 승인 회수·소비 교대): PostgreSQL 작업(P07)으로 이월.
- 동시 두 스레드 경합과 운영 검증기 연동은 시험하지 않았다. SQLite 통과는 PostgreSQL 잠금·동시성 통과가 아니다.

## 7. 알려진 한계

- EB05·AT12의 키 경합은 첫 조회를 가려 `RecordNotUnique`를 유도한 단일 연결 모의다. 실제 두 연결 경합이 아니다.
- 실제 인증기관은 정해지지 않아 운영 환경의 user 모드는 `AUTH_NOT_CONFIGURED`(503)다.
- 관리자 분실 복구 절차는 미정이다(README에 표기).
- `allowed?`가 DB 오류를 거절로 바꾸지 않고 다시 던지도록 바뀌었다(AT15, 작업서 3.3 지시). 의도된 동작 변경이다.

## 8. 독립 검토와 반영

범용 에이전트(`critical-reviewer`는 이 환경에 없음)가 전체 diff를 읽기 전용으로 검토했다. 결론은 조건부 승인이며 치명·높음은 없었다.

|ID|등급|내용|처리|
|---|---|---|---|
|R-01|중간|범위가 한정된 USER_ADMIN이 다른 범위 사용자를 중지할 수 있음(create/disable/enable는 전역 권한)|미반영, 질문 2|
|R-02|낮음|업무 실패(QTY 등)도 DENIED 감사 행이 됨|미반영(작업서 4.2는 엔진 예외 전부 기록), 질문 3|
|R-03|낮음|증빙 서비스의 거절은 감사되지 않음|미반영, 질문 4|
|R-04|낮음|다른 request_key에서 DUPLICATE_EVENT/EVENT_CONFLICT가 타인 명령의 payload 일치를 드러냄(기존 경로)|미반영, 질문 5|
|R-05|낮음|request_key가 전역이라 타인이 키를 선점할 수 있음|미반영, 질문 5|
|R-06|참고|문자열·심볼 `disposition` 키 동시 입력 시 권한 action과 실행 처분 불일치 가능|**반영**: 동시 존재 시 FIELDS로 거절, 시험 추가|
|R-07|참고|`allowed?` 동작 변경 문서화|반영(7항)|
|R-08|참고|백업 행 수 비교 없음, 서버 중지 안내|**반영**: 백업 행 수 대조 추가. 서버 중지 전제는 스크립트 머리 주석과 질문 대상 아님|
|R-09|참고|없는 창고·화주 지정 시 원시 DB 오류|**반영**: ServiceError SCOPE, 시험 추가|

검토자는 동시 경합과 `bin/check.rb` 전체는 실행하지 않았고 AT 항목별 대조도 하지 않았다고 밝혔다. 후자는 위 5항 표로 이 문서가 대신한다.

## 9. 질문(정책 결정 필요, 임의 구현하지 않음)

1. `app/labs/auth04/check.py`의 15번 패치가 이미 열이 있으면 건너뛰도록 고쳐도 되는가, 아니면 단계 A 이후 폐기 자료로 두는가.
2. 계정 수준 작업(사용자 생성·중지·재활성)은 USER_ADMIN을 한 쌍에서만 가져도 가능하다. 이를 전역 권한으로 볼지, 대상 사용자의 모든 부여가 행위자의 USER_ADMIN 범위 안일 때만 허용할지.
3. 거절 감사(DENIED)를 권한 거절만 기록할지, 업무 실패까지 기록할지(지금은 작업서대로 엔진 예외 전부).
4. 증빙 등록·승인·취소의 권한 거절도 DENIED 감사 행으로 남길지.
5. user 모드에서 `DUPLICATE_EVENT`와 `EVENT_CONFLICT`를 하나로 합치고, request_key를 서버 발급으로 제한할지.
