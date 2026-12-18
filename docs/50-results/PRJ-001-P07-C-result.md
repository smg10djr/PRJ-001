---
id: PRJ-001-P07-C-result
status: draft
date: 2026-12-18
database: SQLite + PostgreSQL 16 (두 세션)
---
# P07-C PostgreSQL 두 세션 경합 결과 (+ Q6·Q18·Q19, 검토 L-1·L-2, L3 종결)

[작업서](../40-tasks/PRJ-001-P07.md) · [시험 계획](../40-tasks/PRJ-001-P07-tests.md) · [P07-B 결과](PRJ-001-P07-B-result.md) · [ADR-DEV-018](../30-decisions/ADR-DEV-018-P07-PostgreSQL.md) · [지시 기록](../40-tasks/PRJ-001-P07-C-prompt.md) · 브랜치 `p07-c` (main에 병합하지 않음)

## 1. 요약

PostgreSQL 16에서 두 세션이 같은 자원을 다투는 시험 32건(엔진 21건, Rails 11건)이 모두 통과했다. 시험마다 실제로 한 세션이 다른 세션을 기다리는 것을 `pg_blocking_pids`로 확인한 뒤 풀었고, 판정은 행 수·사유 코드·SQLSTATE로만 했다. sleep으로 판정한 시험은 없다. 각 묶음을 20회씩 반복해 모두 같은 결과였다.

시험이 결함 2건을 재현했고, 사용자가 확인한 변경으로 고쳤다.

- **Q19 (AT18)**: 소비가 승인 권한을 확인한 뒤 커밋하기 전에 권한 회수가 끼어들 수 있었다. 이미 회수된 권한으로 소비가 커밋됐다. 이제 권한 행을 `FOR SHARE`로 읽으므로 회수는 소비의 커밋을 기다린다.
- **Q18**: 계정 두 개를 동시에 만들면 둘이 같은 번호를 계산했다. 그 결과 두 번째 요청이 엉뚱하게 `USER_EXISTS`로 거절됐다. 이제 같은 issuer+subject일 때만 `USER_EXISTS`로 답하고, 번호만 겹친 경우는 새 번호로 다시 시도한다.

업무일 잠금 병행 시험(Q6 A안, `FOR SHARE`)에서는 다른 상품 명령이 먼저 커밋되는 것을 확인했다. 마감은 여전히 진행 중인 명령을 기다린다. 다만 마감이 기다리는 동안 새 명령이 마감을 계속 앞지를 수 있다(기아 위험). 이 위험은 P08에 넘긴다. 기준선 `FOR UPDATE`는 바꾸지 않았다.

**판정하지 않은 것**: 연결 끊김 복구(PG-13, P07-D), 처리량(P08), HTTP 계층을 거친 PG-09, 선택 시험 PG-16·18~21, 한국어 `lc_messages` 서버에서의 PG-14, Windows의 pg gem.

|항목|값|
|---|---|
|기준 SHA|main `6955cdc`(PR 28, P07-B 병합)|
|구현 SHA|`c4b69c6`(시험, L-1·L-2), `344ab7d`(Q6·Q18·Q19). 이 결과서와 문서는 그 뒤 커밋|
|환경|Linux 클라우드 컨테이너, Ruby 3.3.6, Rails/Active Record 8.0.2, pg gem 1.7.1, PostgreSQL 16.15. 엔진 시험 DB는 `lock_timeout` 20s·`deadlock_timeout` 200ms(`ALTER DATABASE`, 시험 DB 전용), Rails는 설정값 5s|

## 2. 변경 파일

- 신규 시험: `app/prj001/test_pg/pg_concurrency_support.rb`(게이트 정책·잠금 보유 세션·대기 관측), `pg04_concurrency_test.rb`(PG-04, PG-06), `pg05_concurrency_test.rb`(PG-05, PG-07, PG-10, PG-11, PG-12, 문서 입고 SQLSTATE), `app/wms/test/pg/pg_rails_concurrency.rb`(PG-06 (a)(c), PG-08, PG-09, PG-14, PG-17. `pg_rails_run.rb`가 불러온다), `app/prj001/test/harness_guard_test.rb`(L-1, L-2. `test/a7_test.rb`가 불러온다).
- 엔진: `lib/business_engine.rb` (Q6) 업무일 잠금 절을 `period_lock_clause`로 바꿨다. 기본값은 `FOR UPDATE`이다. `PRJ001_PERIOD_LOCK=share`일 때만 `FOR SHARE`이고, 다른 값이면 `PERIOD_LOCK_MODE`로 거절한다.
- Rails: `lib/wms/execution_policy.rb` (Q19) 승인자 재확인 읽기에 PostgreSQL에서만 `FOR SHARE`를 붙인다. `lib/wms/user_admin.rb` (Q18) `create_user!`가 유일 위반을 분류하고 번호 충돌이면 최대 3회 시도한다.
- 하네스: `app/prj001/bin/check.rb` 끝 줄 문구를 바꿨다. 이제 "PG-13 복구와 P08 처리량 미검증"으로 나온다.
- 바꾸지 않음: `db/*.sql`, `db_pg/*.sql`, 기존 시험 기대값, 승인 YAML·해시, 트리거(0), 마이그레이션, `harness.yml`, CI, 실시간 검산.

## 3. 실행한 명령과 결과

|명령|결과|
|---|---|
|`ruby bin/check.rb` (app/prj001, `DATABASE_URL` 지정)|**CHECK PASS (12 steps)**. SQLite: ex007·invariants PASS, a7 **154건** 2159단언(150 + L-1·L-2 시험 4건), precision 5, reservation 7, daily 9, recheck 7, p06 16, rails 222건 6195단언, auth 13. PostgreSQL: **pg_engine 42건 626단언**, **pg_rails 16건 129단언**|
|`test_pg/run.rb --seed 1..20`|20회 모두 42건 626단언 통과|
|`bin/rails test test/pg/pg_rails_run.rb --seed 1..20`|20회 모두 16건 129단언 통과|
|변경 전 코드(`c4b69c6`의 `user_admin.rb`·`execution_policy.rb`)로 PG-17·PG-08 ③ 실행|PG-17 다른 계정 동시 생성: 두 번째가 `USER_EXISTS`로 실패(결함 재현). PG-08 ③: 회수가 소비를 기다리지 않고 바로 커밋되어 대기 관측이 시간 초과(창 재현)|
|`python3 tools/inbound.py check`|PASS 11 sources / 8 entities|

SQLite에서 바뀐 것: Q19의 잠금 절은 PostgreSQL에서만 붙는다. Q18은 SQLite에서도 같은 코드로 돈다. SQLite는 쓰기가 직렬이라 번호가 겹치지 않으므로 재시도가 일어나지 않는다. Q6 스위치를 켜지 않으면 SQL이 그대로이다. 기존 SQLite 시험은 기대값을 바꾸지 않고 모두 통과했다.

## 4. 시험별 결과 (PostgreSQL, 두 세션)

|시험|순서와 관측|결과|
|---|---|---|
|PG-04 ① 초과 예약, 먼저 커밋|S1이 SO1(80)을 예약하고 게이트에서 멈춤. S2가 SO2(70)를 예약하다 **업무일 행에서 대기**. S1 커밋|S2 `AVAILABLE` 거절(`ORDER_LIMIT` 아님), 미할당 예약 80·가용 10, S2 영수증 없음, 오류 뷰 0|
|PG-04 ② S1 롤백|게이트에서 실패를 주입함|S2 성공, 예약 70·가용 20|
|PG-04 변형|보조 세션 X가 K 행을 잡음. 엔진 두 세션이 모두 대기(한쪽은 X, 다른 쪽은 그 세션). X 해제|정확히 한쪽만 성공, 나머지 `AVAILABLE`|
|PG-05 기준선|S1(상품 1 예약)이 게이트에서 멈춤. S2(상품 2 입고)는 업무일 행에서 대기(C-2 현상)|둘 다 성공|
|PG-05 A안(`FOR SHARE`)|S1이 게이트에서 멈춘 동안 S2가 커밋함|둘 다 성공, S2가 먼저 끝남|
|PG-06 (a) 같은 키·같은 내용|S2가 `command_receipt` 유일 인덱스 삽입에서 대기|업무 효과 1회(사건 +1), 두 응답이 같음. 엔진 훅: 성공 1·재현 1. Rails: `COMMAND_COMMITTED` 1·`REPLAY_ALLOWED` 1·DENIED 0|
|PG-06 (b) 같은 키·다른 내용|같은 대기|S2 `REQUEST_CONFLICT`, 효과 1회|
|PG-06 (c) 같은 키·다른 사용자(Rails)|같은 대기|bob이 403 `DENIED`, DENIED 1행(`NOT_OWNER`), 결과 노출 없음, 명령 1|
|PG-06 (d) S1 롤백|같은 대기|S2가 직접 처리(성공 1·재현 0), 영수증 1|
|PG-06 `lock_timeout`|S2의 `lock_timeout` 100ms(설계 10절 미확인 항목)|유일 인덱스 대기에도 `lock_timeout` 적용: 55P03 `LockWaitTimeout`|
|PG-07 (a) 문서 같은 키|S2가 `be_doc_request` 삽입에서 대기|`be_doc_request` 1, 주문 1, 두 번째는 재현|
|PG-07 (b) 같은 문서번호·다른 키|S2는 업무일 행에서 대기(유일 인덱스보다 먼저 직렬화됨)|S2 23505 `uk_inbound_doc_no`(Rails는 이 이름으로 409 `DOCUMENT_CONFLICT`), 주문 1, S2 요청 행 없음|
|PG-07 (c) 활성 검수 중복|S2는 업무일 행에서 대기|S2 `INSPECTION_LIMIT` 거절(유일 위반 전에 업무 검사가 막음), 활성 검수 1|
|PG-08 ① 회수 먼저(Rails)|-|소비 `MANAGER_REQUIRED`, 증빙 `APPROVED` 유지, 업무 행 변화 0, `APPROVER_RECHECK` 0|
|PG-08 ② 소비 먼저|-|`CONSUMED`, 회수도 성공|
|PG-08 ③ 창|소비가 재확인 직후 멈춘 사이에 회수함|**변경 전**: 회수가 즉시 커밋되고 소비도 커밋됨(창이 열려 있었음). **Q19 후**: 회수 UPDATE가 소비를 기다림(`pg_blocking_pids`), 소비 커밋 뒤 회수 성공. `APPROVER_RECHECK` 1, `v_auth_errors` 0|
|PG-09 (a) 동시 승인(서비스 계층)|X가 증빙 행을 잡음. 두 승인 요청이 줄을 섬(두 번째는 첫 번째 뒤의 튜플 잠금에서 대기). X 해제|정확히 한쪽만 성공, 다른 쪽 409 `EVIDENCE_STATE`(고정 코드만), `APPROVAL_COMMITTED` 1(승인자 일치)|
|PG-09 (b) 승인·취소 동시|두 순서로 각각 줄을 세움|승인이 먼저면 취소도 성공(계약상 APPROVED 취소 허용) → 최종 `CANCELLED`, 감사 2행. 취소가 먼저면 승인 `EVIDENCE_STATE` → 최종 `CANCELLED`, 감사 1행. 취소가 성공했는데 최종이 `APPROVED`인 경우 0(6절 C2)|
|PG-10 증빙 동시 소비|S1이 게이트에서 멈추고 S2는 대기|`CONSUMED` 1회(소비 사건=S1의 사건), S2 `NOT_OPEN_SHORTAGE`, S2 영수증·사건·원장 0, 오류 뷰 5개 0|
|PG-11 (a) 엔진끼리 반대 순서|두 입고 문서가 상품 1·2를 반대 순서로 가짐|교착 없이 둘 다 성공(엔진이 K 행을 상품 번호순으로 잠금)|
|PG-11 (b) 일부러 만든 교착|X가 K(P2)를 잡음. 엔진이 K(P1)을 잡고 K(P2)에서 대기. X가 K(P1) 요청|정확히 한쪽만 40P01. 20회 모두 엔진 쪽이 중단됨(누가 중단될지는 단언하지 않음). 엔진은 `ActiveRecord::Deadlocked`, 남은 행 0, 같은 키로 다시 보내면 성공|
|PG-12 (a) 마감이 진행 중 명령을 기다림|S1이 게이트에서 멈춤. 마감 세션이 업무일 행에서 대기|S1 효과 유지, 마감 완료, 이후 명령 `CLOSED`·영수증 없음|
|PG-12 (b) 명령이 마감을 기다림|마감이 UPDATE 후 커밋 전에 멈춤. 명령이 대기|명령 `CLOSED`(대기 전에 읽은 OPEN을 다시 쓰지 않음), 변경 0|
|PG-12 A안|(a)(b)를 `FOR SHARE`로 반복|(a)(b) 같은 결과. **(c) 관측**: 마감이 기다리는 동안 다른 상품의 새 명령은 마감 뒤에 줄 서지 않고 바로 커밋함. 마감은 앞선 명령이 끝나면 완료하고, 그 뒤 명령은 `CLOSED`|
|PG-14 추가|40001(REPEATABLE READ 시험 세션), 23503, 23514, 22003, 25P02|40001은 503 `BUSY`. 나머지는 500 `DB_ERROR`(고정 코드, SQL·DETAIL 없음)이고 BUSY가 아님. 문서 입고 줄 안의 잠금 대기는 `LineError DB_ERROR`로 나오지만 원인 사슬에 55P03이 남아 `Wms::Busy`가 BUSY로 판정함|
|PG-17 계정 동시 생성(Q18)|S1이 사용자 삽입 뒤 멈춤. S2가 같은 max+1 번호를 계산해 `wms_user` 삽입에서 대기|**변경 전**: S2 `USER_EXISTS`(오분류). **Q18 후**: 서로 다른 계정은 둘 다 성공(번호 다름, `USER_CREATED` 2), 같은 계정이면 한쪽 `USER_EXISTS`|
|Q6 스위치 오타|`PRJ001_PERIOD_LOCK=nowait`|`PERIOD_LOCK_MODE` 거절, 기준선으로 조용히 돌아가지 않음|

## 5. 검토 Low와 L3

|번호|처리|
|---|---|
|L-1|`test/harness_guard_test.rb`가 임시 harness.yml(`PRJ001_HARNESS`)로 `bin/check.rb`를 실행한다. 환경 변수 없이 `--only env_suite`를 주면 종료코드 1과 FAIL 줄이 나온다. 변수가 있으면 "PostgreSQL suites (env_suite) passed ... SQLite steps did not run."이 나온다. 일반 묶음만 돌리면 "PostgreSQL not run"이 나온다. 이 파일은 SQLite a7 묶음에 들어 있어 CI SQLite 작업에서도 돈다|
|L-2|같은 파일에서 실제 SQLite 연결의 버전(3.39 이상)을 허용하고, 가짜 3.38.5와 Mysql2를 거절하는지 확인한다. PostgreSQL 묶음(PG-03)에도 같은 시험이 남아 있다|
|L3 종결|엔진 입력 검사(`DATE`, `YYYY-MM-DD`만 허용)로 막는다. 엔진 밖 직접 SQL이 날짜의 시각을 잘라 저장하는 동작은 받아들인다. "CHECK 재도입"은 효과가 없어 선택지에서 뺐다. PostgreSQL은 값을 `date` 형으로 바꾼 뒤에 CHECK를 평가하므로, CHECK는 잘리기 전의 시각을 볼 수 없다. 관련 시험(PG-02 `test_effective_date_time_part`)은 그대로 둔다|

## 6. 계획·설계와 달라진 점

|번호|내용|이유와 영향|
|---|---|---|
|C1|PG-04·05·07에서 S2가 기다린 곳은 시험 계획이 예상한 K 행이나 유일 인덱스가 아니었다. 기준선에서는 업무일 행이 먼저였다|기준선 `FOR UPDATE`에서는 업무일 행이 같은 날의 모든 명령을 직렬화한다(C-2). 계획이 바라는 판정(정확히 한쪽, 재조회 뒤 거절)은 그대로 성립했다. K 행 대기는 PG-04 변형(X가 K를 잡음)으로 따로 확인했다|
|C2|PG-09 (b)의 계획 기대값 "승인 감사와 취소 감사가 함께 있지 않다"가 승인된 P09-03 계약과 충돌한다. 계약 [P09-03 API](../20-spec/PRJ-001-P09-03-API.md) 153행과 IN03-03은 APPROVED 증빙의 취소를 허용한다|시험은 계약을 따른다. 결과가 직렬 순서 중 하나이고, 취소가 성공했다면 최종이 `APPROVED`가 아니어야 한다고 단언한다. 시험 계획의 문장은 고치지 않고 이 절과 [미결사항](../wiki/프로젝트관리/미결사항.md)에 적었다|
|C3|PG-09를 HTTP(Puma, `Net::HTTP`)가 아니라 서비스 계층(`Wms::EvidenceService`)으로 실행했다|컨트롤러가 부르는 서비스와 잠금 문장이 같다. HTTP 계층의 응답 본문은 기존 P09-03 시험(IN03-32)이 확인한다. HTTP 두 요청 동시 실행은 미실행이다|
|C4|Q18을 시퀀스나 잠금이 아니라 "분류 + 번호 충돌 재시도"로 구현했다|DDL 변경 없이 두 DB에서 같은 코드로 동작한다. 최초 관리자 생성(`bootstrap.rb`)은 바꾸지 않았다. 동시 실행 시 어느 유일 위반이든 `ALREADY_BOOTSTRAPPED`로 끝나는데, 다른 원인이 없어 결과가 맞다. 이 경우는 시험하지 않았다|
|C5|Q6 스위치는 요청마다 `ENV`를 읽는다|시험이 같은 프로세스 안에서 켜고 끌 수 있게 하려는 것이다. 운영 설정이 아니며 채택은 P08 측정 뒤에 정한다|

## 7. 미검증·인계

- P07-D: PG-13(연결 끊김, 응답 유실, 대기 세션 종료). 복구 뒤 PG-01을 다시 실행한다.
- P08 인계: Q6 A안의 마감 앞지르기(기아) 위험(PG-12 (c)), 업무일 행 직렬화(C-2)의 처리량, 쌍별 감사 인덱스, C-3 비용.
- 실행하지 않은 시험: PG-11 추가 관측(시나리오 쌍별 교착 0 행렬, 다중 행 `ORDER BY ... FOR UPDATE` 동시 갱신), PG-12 (c)의 `FOR KEY SHARE` 대조, PG-14 한국어 `lc_messages`, 선택 시험 PG-16·18~21, HTTP 계층 PG-09, 최초 관리자 동시 생성.
- Windows 로컬의 pg gem·PostgreSQL 실행은 확인하지 않았다.

## 8. Wiki

[운영지침](../wiki/운영지침.md)·[지식 지도](../wiki/index.md)를 읽고 적용했다. 갱신: [개발현황](../wiki/프로젝트관리/개발현황.md), [동시성제어](../wiki/아키텍처/동시성제어.md), [로드맵](../wiki/프로젝트관리/로드맵.md), [미결사항](../wiki/프로젝트관리/미결사항.md), [시험 방법](../wiki/프로젝트관리/테스트방법.md), [log](../wiki/log.md). [시험 실행 가이드](../40-tasks/PRJ-001-Test-Guide.md)의 PostgreSQL 절도 고쳤다.
