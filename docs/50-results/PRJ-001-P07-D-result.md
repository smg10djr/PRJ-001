---
id: PRJ-001-P07-D-result
status: draft
date: 2026-12-18
database: SQLite + PostgreSQL 16 (연결 끊김)
---
# P07-D PostgreSQL 연결 끊김 복구 결과 (+ Q8 연결 끊김 재시도, PG-01 재실행, 검토 L-1·L-2)

[작업서](../40-tasks/PRJ-001-P07.md) · [시험 계획](../40-tasks/PRJ-001-P07-tests.md) · [P07-C 결과](PRJ-001-P07-C-result.md) · [ADR-DEV-018](../30-decisions/ADR-DEV-018-P07-PostgreSQL.md) · [지시 기록](../40-tasks/PRJ-001-P07-D-prompt.md) · 브랜치 `p07-d` → PR 37로 main `7688be9`에 병합(2026-12-18, 독립 검토 병합 가능·Low 1건, 사용자 "추천대로")

## 1. 요약

PostgreSQL 16에서 세션을 `pg_terminate_backend`로 끊거나 커밋 뒤 응답을 잃게 만들어도, 같은 `request_key`로 다시 보내면 업무 효과가 정확히 한 번만 남았다. 엔진 시험 4건과 Rails 시험 3건으로 확인했다(PG-13 (a)(b)(c)). 커밋 전에 끊기면 서버가 영수증까지 모두 롤백했고, 커밋 뒤에 끊기면 재전송이 저장된 결과를 재현했다. 기다리던 세션이 끊겨도 잠금을 쥔 세션은 영향을 받지 않았다.

PG-01은 EX-007 STEP 10을 영수증 삽입 직후에 한 번 끊은 뒤 다시 보내 20단계를 끝까지 돌렸다. 단계별 요약과 28표 78행이 EX-007 V2.3 문서와 그대로 일치했다.

ADR-DEV-018 Q8의 "연결 끊김 재시도"를 `Wms::Busy`에 넣었다. 이제 Rails 게이트웨이는 연결이 끊기면 같은 키로 최대 3회 다시 시도하고, 다 쓰면 503 `BUSY`로 답한다. 변경 전 코드로 Rails PG-13 시험 3건이 실패하는 것을 확인했다.

검토 Low도 처리했다. L-1은 SQLite에서 `USER_EXISTS`와 번호 충돌 재시도를 시험한다(3건). L-2는 PostgreSQL에서 승인자 비활성화(`disable!`)가 이미 권한을 확인한 소비의 커밋을 기다리는지 시험한다(1건).

**판정하지 않은 것**: 서버 프로세스 강제 종료·WAL 복구·백업 복원(ADR-DEV-002 3단계), 처리량과 마감 기아(P08), Windows의 pg gem.

|항목|값|
|---|---|
|기준 SHA|main `816bffd`(PR 32, P07-C 병합)|
|환경|Linux 클라우드 컨테이너, Ruby 3.3.6, Rails/Active Record 8.0.2, pg gem 1.7.1, PostgreSQL 16.15. 엔진 시험 DB는 `lock_timeout` 20s(`ALTER DATABASE`, 시험 DB 전용), Rails는 설정값 5s|

## 2. 변경 파일

- 신규 시험: `app/prj001/test_pg/pg13_recovery_test.rb`(PG-13 (a)(b)(c), 끊김 뒤 PG-01). `test_pg/run.rb`가 `pg*_test.rb`로 찾는다.
- Rails 시험: `app/wms/test/pg/pg_rails_concurrency.rb`에 PG-13 3건과 L-2 1건을 더했다. `app/wms/test/lib/wms/user_admin_test.rb`에 L-1 3건을 더했다(SQLite `rails` 단계).
- Rails 코드: `app/wms/lib/wms/busy.rb` (Q8) `ActiveRecord::ConnectionFailed`·`ConnectionNotEstablished`를 재시도 대상으로 판정한다. 주석의 "P07-D에서 붙인다"를 실제 설명으로 바꿨다.
- 하네스: `app/prj001/bin/check.rb` 끝 줄 문구를 "처리량·마감 기아(P08)와 서버 장애 복구 미검증"으로 바꿨다. `harness.yml`의 pg_engine·pg_rails 표시 이름(label)에 두 세션 시험과 PG-13을 넣었다. 명령·조건은 그대로다.
- 바꾸지 않음: `db/*.sql`, `db_pg/*.sql`, 엔진(`app/prj001/lib`), 기존 시험 기대값, 승인 YAML·해시, 트리거(0), 마이그레이션, CI 파일, 실시간 검산.

## 3. 실행한 명령과 결과

|명령|결과|
|---|---|
|`ruby bin/check.rb` (app/prj001, `DATABASE_URL` 지정)|**CHECK PASS (12 steps)**. SQLite: ex007·invariants PASS, a7 154건 2159단언, precision 5, reservation 7, daily 9, recheck 7, p06 16, rails **225건 6208단언**(222 + L-1 3건), auth 13. PostgreSQL: **pg_engine 46건 675단언**(42 + PG-13 4건), **pg_rails 20건 170단언**(16 + PG-13 3건 + L-2 1건)|
|`ruby bin/check.rb` (`DATABASE_URL` 없음)|CHECK PASS (10 steps, pg_engine·pg_rails SKIP)|
|`test_pg/pg13_recovery_test.rb --seed 1..30`|30회 모두 4건 49단언 통과|
|`bin/rails test test/pg/pg_rails_run.rb --seed 1..10`|10회 모두 통과|
|변경 전 `busy.rb`(연결 끊김 판정 없음)로 Rails PG-13 실행|3건 모두 실패(끊김이 재시도되지 않고 그대로 올라옴)|
|`execution_policy.rb`의 `FOR SHARE`를 빼고 L-2 실행|실패: `disable!`가 기다리지 않아 대기 관측이 시간 초과|
|`user_admin.rb`가 모든 유일 위반을 `USER_EXISTS`로 바꾸게 하고 L-1 실행|번호 충돌 시험 2건 실패|
|`python3 tools/inbound.py check`|PASS 11 sources / 8 entities|

SQLite에서 바뀐 것: `Wms::Busy`의 새 판정은 SQLite가 내지 않는 예외에만 반응하므로 SQLite 경로는 그대로다. 기존 SQLite 시험은 기대값을 바꾸지 않고 모두 통과했다.

## 4. 시험별 결과 (PostgreSQL)

|시험|입력과 순서|결과|
|---|---|---|
|PG-13 (a) 엔진|S1이 예약(SO1 80)을 하다 게이트(`record_success!`, 잠금 보유·커밋 전)에서 멈춤. 시험 세션이 `pg_terminate_backend(S1)`. 같은 세션 스레드가 같은 키로 다시 보냄|첫 시도 `ActiveRecord::ConnectionFailed`. 끊긴 직후 네 표(command_receipt, work_event, stock_ledger, stock_commitment) 행 수가 시작과 같음(영수증 포함 롤백). 재전송 성공, 영수증 1, 표마다 +1, 미할당 예약 80, 오류 뷰 0. Active Record가 다음 사용 때 다시 연결함|
|PG-13 (b) 엔진|커밋이 서버에 도달한 뒤 응답을 잃음(`COMMIT` 실행 직후 `IOError`를 일으키는 시험 훅)|재전송이 저장된 결과(`result_data`)를 그대로 돌려줌, 새 행 0, 예약 80|
|PG-13 (c) 엔진|S1(A, 50)이 게이트에서 멈춤. S2(B, 20)가 대기(`pg_blocking_pids`로 확인). S2를 끊음|S2 `ConnectionFailed`, S1 정상 커밋, B 영수증 없음, 예약 50. 나중에 B를 다시 보내면 성공해 예약 70|
|PG-01 재실행|EX-007 STEP 1~9 뒤 STEP 10의 `command_receipt` 삽입 직후 자기 백엔드를 끊음. 이어서 실습기가 STEP 10부터 20까지 실행|STEP 10 첫 시도 `ConnectionFailed`, `EX007-10` 영수증 없음. 재실행 뒤 단계마다 문서 요약 19값 일치(`compare_step`), 최종 28표 78행 일치, 사건 11·원장 14, 오류 뷰 0|
|PG-13 (a) Rails|반입확정 API 경로(`EngineGateway.receipt_confirm`, user 모드). 첫 시도만 `record_success!`에서 멈추고 그 세션을 끊음|게이트웨이가 같은 키로 내부 재시도해 성공. 업무 행 +1(영수증·반입·반입라인·사건·원장), `COMMAND_COMMITTED` 1·`REPLAY_ALLOWED` 0·DENIED 0, 운영 장애 로그 0|
|PG-13 (a) Rails 소진|모든 시도에서 `command_receipt` 삽입 직후 세션을 끊음|정확히 3회 시도, 503 `BUSY`(고정 코드), 업무 행 변화 0, 운영 장애 로그 1건(`busy=true attempts=3`), 성공 감사 0|
|PG-13 (b) Rails|커밋 직후 `ConnectionFailed`를 일으켜 응답 유실을 모의|게이트웨이 재시도가 재현으로 끝남: 저장된 결과와 같은 응답, 업무 행 +1, `COMMAND_COMMITTED` 1·`REPLAY_ALLOWED` 1|
|L-2 비활성화와 소비|소비가 승인자 재확인(`verify_approval!`) 직후 멈춤. 관리자가 승인자를 `disable!`|`disable!`가 `UPDATE scope_grant`에서 소비를 기다림. 그동안 다른 세션에는 승인자가 아직 ACTIVE, 권한 미회수. 소비 커밋 뒤 `disable!` 완료: 증빙 `CONSUMED`, 승인자 DISABLED, 유효 권한 0, `APPROVER_RECHECK` 1·`USER_DISABLED` 1|

## 5. 검토 Low (P07-C 독립 검토)

|번호|처리|
|---|---|
|L-1|SQLite `user_admin_test.rb` 3건. ① 같은 issuer+subject 두 번째 생성은 `USER_EXISTS`, 행·`USER_CREATED` 추가 0. ② `next_user_id`가 한 번 기존 번호를 내도록 바꾸면 새 번호로 다시 시도해 성공(`USER_EXISTS` 아님). ③ 번호가 계속 겹치면 3회 뒤 `RecordNotUnique`(500 `DB_ERROR`), `USER_EXISTS` 아님|
|L-2|위 4절. PostgreSQL에서만 의미가 있어 `pg_rails` 묶음에 넣었다|

## 6. 계획·설계와 달라진 점

|번호|내용|이유와 영향|
|---|---|---|
|D1|`app/wms/lib/wms/busy.rb`를 고쳤다. 작업서 P07-D 허용 파일 목록(CI, harness.yml, 결과서, Wiki)에는 없다|승인된 Q8이 연결 끊김 재시도를 정했고, 시험 계획 PG-13 (a) 기대값이 "재시도 소진 전에는 내부 재시도, 소진 시 503"이다. P07-B·C 코드 주석도 "P07-D에서 붙인다"고 적어 두었다. 엔진은 고치지 않았다. 사용자가 원하면 이 변경만 되돌릴 수 있다(시험 3건이 함께 빠져야 함)|
|D2|PG-13 (b) 응답 유실은 "응답을 버리는 시험 어댑터" 대신 `sql.active_record` 알림 훅으로 `COMMIT` 실행 직후 예외를 일으켜 만들었다|엔진·어댑터 코드를 바꾸지 않고 "서버는 커밋했지만 호출자는 실패를 받음"을 재현한다. Active Record가 이어서 롤백을 보내므로 서버 경고 "there is no transaction in progress"가 한 번 찍힌다(판정과 무관)|
|D3|시험 계획은 S1 pid를 `application_name`으로 찾으라고 했지만 세션 스레드가 `pg_backend_pid()`를 직접 알린다|P07-C의 세션 도우미와 같은 방식이다. 결과는 같다|
|D4|연결이 끊긴 요청이 3회를 다 써도 응답 코드는 503 `BUSY` 하나다|Q9(외부 응답은 503 `BUSY` 하나 유지)를 따랐다. 운영 장애 로그에는 `busy=true attempts=3`이 남아 잠금 충돌과 구분하려면 예외 클래스(`error_class`)를 본다|

## 7. 미검증·인계

- 운영 준비(ADR-DEV-002 3단계): 서버 프로세스 강제 종료(`SIGKILL`), WAL 복구, 백업 복원, 장애 조치(failover). P07에서 시험하지 않는다.
- P08 인계: 업무일 행 직렬화(C-2) 처리량, Q6 A안의 마감 기아와 대안 "마감이 먼저 `LOCK TABLE be_period IN EXCLUSIVE MODE`"(P07-C 검토 제안, 사용자 "추천대로"로 측정 항목 지정, 실행 전 가설), 쌍별 감사 인덱스, C-3 비용.
- P07에서 실행하지 않은 시험: HTTP 계층 PG-09, 선택 시험 PG-16·18~21, PG-14 한국어 `lc_messages`, 최초 관리자 동시 생성, PG-11 추가 관측.
- Windows 로컬(PostgreSQL 19, 포트 5433)에서는 아직 실행하지 않았다.

## 8. Wiki

[운영지침](../wiki/운영지침.md)·[지식 지도](../wiki/index.md)를 읽고 적용했다. 갱신: [개발현황](../wiki/프로젝트관리/개발현황.md), [동시성제어](../wiki/아키텍처/동시성제어.md), [로드맵](../wiki/프로젝트관리/로드맵.md)(P08 측정 항목 포함), [미결사항](../wiki/프로젝트관리/미결사항.md)(마감 기아 대안, PG-09 (b) 정정), [시험 방법](../wiki/프로젝트관리/테스트방법.md), [log](../wiki/log.md). [시험 계획](../40-tasks/PRJ-001-P07-tests.md) PG-09 (b) 문장과 [시험 실행 가이드](../40-tasks/PRJ-001-Test-Guide.md)의 PostgreSQL 절도 고쳤다.
