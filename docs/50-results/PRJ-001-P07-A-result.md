---
id: PRJ-001-P07-A-result
status: draft
date: 2026-12-18
database: SQLite + PostgreSQL 16 (단일 세션)
---
# P07-A PostgreSQL 이식 결과

[작업서](../40-tasks/PRJ-001-P07.md) · [이식 설계](../20-spec/PRJ-001-P07-PostgreSQL.md) · [시험 계획](../40-tasks/PRJ-001-P07-tests.md) · [ADR-DEV-018](../30-decisions/ADR-DEV-018-P07-PostgreSQL.md) · [ADR-DEV-002](../30-decisions/ADR-DEV-002-SQLite-PostgreSQL.md) · 브랜치 `p07-a` (main에 병합하지 않음, 독립 검토 뒤 사용자가 결정)

## 1. 요약

엔진(`app/prj001`)과 Rails 앱(`app/wms`)이 PostgreSQL 16에서 시작하고, EX-007 입력으로 반입부터 반출까지 처리하며, 실사 증빙을 한 번 소비한다. PG-15(오탐 방지)와 PG-03(스키마·SQL 점검)을 통과했다. 기존 SQLite 검사는 기대값을 바꾸지 않고 그대로 통과한다(10단계, rails 222건, EX-007 28표 78행). PostgreSQL에서만 실패하는 잠금 SQL 1건을 시험으로 찾아 고쳤다(5절 D3).

**이번에 판정하지 않은 것**: 여러 세션의 경합·교착·마감 대기(P07-C), EX-007 28표 78행 대조(P07-B), 연결 끊김 복구와 CI(P07-D), 처리량(P08). PostgreSQL 결과는 단일 세션 기능 확인이다.

|항목|값|
|---|---|
|기준 SHA|main `4911453`(PR 25, P07 설계·ADR-DEV-018 병합)|
|구현 SHA|`eb7af04`(코드·시험). 이 결과서와 문서는 그 뒤 커밋|
|환경|Linux 클라우드 컨테이너, Ruby 3.3.6, Rails/Active Record 8.0.2, sqlite3 gem 2.10.2, pg gem 1.7.1(미리 컴파일된 gem), PostgreSQL 16.15(임시 폴더에 `initdb`로 띄운 서버, 슈퍼유저)|

## 2. 변경 파일

- 신규 DDL 번들 `app/prj001/db_pg/`: `00_sequences.sql`(공용 시퀀스 `lab_seq`, 1000부터), `01_schema`·`02_lab`·`07_documents`·`10_shipping`·`12_ex007`·`15_count_evidence`·`16_auth`(번역본), `loader.rb`(적재·시퀀스 동기화). 데이터·점검 파일(`03_masters`, `03_seed`, `04~06`, `08`, `09`, `11`, `13`, `14`)은 PostgreSQL에서 그대로 실행되어 `db/`에서 읽는다(PG-03 drift 시험과 직접 실행으로 확인).
- 엔진 `app/prj001/lib`: `business_engine.rb`(`LAB_ADAPTERS`, `next_id`), `count_evidence.rb`(M1, 스칼라 max 대체, 표 존재 확인), `documents.rb`·`receipt_document.rb`(어댑터 검사 1줄씩), `outbound_changes.rb`(잠금 대상 지정 1줄).
- Rails `app/wms`: `lib/wms/busy.rb`, `error_mapper.rb`, `sql.rb`, `audit.rb`(주석), `config/database.yml`, `Gemfile`·`Gemfile.lock`(선택 그룹 `postgresql`의 `pg ~> 1.5`).
- 하네스: `harness.yml`(`pg_engine`, `pg_rails`, 필드 `requires_env`), `app/prj001/bin/check.rb`(SKIP 처리, SQLite 단계에서 `DATABASE_URL` 제거, UTF-8 출력 처리, 끝 줄 문구).
- 시험: `app/prj001/test_pg/`(`run.rb`, `pg_support.rb`, `pg15_adapter_check.rb`, `pg03_schema_test.rb`, `pg_flow_test.rb`, `pg_outbound_test.rb`), `app/wms/test/pg/`(`pg_rails_support.rb`, `pg_rails_run.rb`).
- 바꾸지 않음: `app/prj001/db/*.sql`, 기존 시험과 기대값, 승인 YAML·해시, 트리거(0), 마이그레이션, `tools/inbound.py` 입력, CI 워크플로, 실시간 검산(`verify`, 오류 뷰).

## 3. 실행한 명령과 결과

|명령(저장소 루트 또는 표시한 폴더)|결과|
|---|---|
|`ruby bin/check.rb` (app/prj001, `DATABASE_URL` 없음)|**CHECK PASS (10 steps, skipped: pg_engine, pg_rails)**. a7 150건 2139단언, precision 5건, reservation 7건, daily 9건, recheck 7건, p06 16건, rails 222건 6195단언, auth 13건, EX-007 28표 78행·불변식 PASS. 착수 전 기준선과 같은 수|
|`DATABASE_URL=postgres://postgres@localhost:5432/postgres ruby bin/check.rb`|**CHECK PASS (12 steps)**. SQLite 10단계 같은 수 + pg_engine 12건 179단언 + pg_rails 5건 43단언. SQLite rails 묶음이 `DATABASE_URL`을 받지 않음을 `sqlite_settings_test`(timeout 5000) 통과로 확인|
|`test_pg/run.rb --seed 1..10` (10회)|10회 모두 12건 179단언 통과|
|`bin/rails test test/pg/pg_rails_run.rb --seed 1..5` (5회)|5회 모두 5건 43단언 통과|
|`python3 tools/inbound.py check`|PASS 11 sources / 8 entities / ERD matches|
|시험 뒤 `pg_database` 조회|시험 DB 0개 남음(템플릿 포함 모두 삭제)|

재현: PostgreSQL 16 슈퍼유저 접속을 준비하고 `BUNDLE_WITH=postgresql bundle install`(app/wms) 뒤 `DATABASE_URL=postgres://<user>@<host>:<port>/<관리용 DB> ruby bin/check.rb`. 시험은 관리용 DB에 붙어 시험마다 새 DB를 템플릿 복제(`CREATE DATABASE ... TEMPLATE`)로 만들고 지운다.

## 4. 시험별 기대값과 실제값 (PostgreSQL)

|시험|기대값|실제값|판정|
|---|---|---|---|
|PG-15 엔진(묶음 첫 단계)|어댑터 `PostgreSQL`, `server_version_num ≥ 160000`, `current_database()`=시험 DB, 엔진 허용. 하나라도 틀리면 묶음 중단(exit 1)|`adapter=PostgreSQL server_version_num=160015`, DB 이름 일치|통과|
|PG-15 Rails|같은 단언 + 세션 설정 `lock_timeout=5s`, `statement_timeout=30s`, `read committed`|일치|통과|
|PG-03 ① 잠금 SQL|엔진 `.lock` 호출 42줄이 만든 문장이 오류 없이 실행되고 집계와 섞이지 않음|묶음 전체 잠금 문장 585회(서로 다른 SQL 29개), **호출 지점 42/42 도달**, 집계 혼합 0. EX-007 입력만으로는 25/42. 처음 실행에서 1곳 실패(D3) → 수정 후 통과|통과(수정 후)|
|PG-03 ② 카탈로그|부분·표현식 유일 인덱스 12개와 명시 제약 6개가 같은 이름으로 존재, 사용자 트리거 0|모두 존재, 트리거 0|통과|
|PG-03 drift|표·뷰 목록과 표별 열 순서가 SQLite와 같음(위치 지정 INSERT 전제), SQLite 이름 있는 인덱스가 모두 있음|표 36·뷰·열 순서·인덱스 일치|통과|
|PG-03 ③④⑤ 경계 입력 33건|SQLite와 PostgreSQL의 허용/거절 결과가 같고 기대표와 같음(`uk_inspection_active`·`uk_inspection_part`, `uk_event_hold_type`, `p03_no_lot`·구획 유일키·NULL 성분 복합 FK, `role_code` 패턴, `num_nonnulls`, `uq_command_origin`)|두 DB 결과 동일, 기대표 일치|통과|
|PG-03 ⑥ 타입|SQLite `integer`→`bigint`, `decimal(18,3)`→`numeric(18,3)`, `datetime`→`timestamptz`, `integer` 열 0, 밀리초 1.734e12 저장|일치|통과|
|PG-03 ⑦ 시퀀스|첫 번호 1000(SQLite와 같음). 번호 5000 행을 넣고 4.2절 동기화하면 다음 번호 5001, IDENTITY 다음 번호도 최댓값+1|1000, 5001, 41|통과|
|반입→반출(EX-007 입력 STEP 01~20)|오류 뷰 5개 0행, 사건 11, 원장 14, 가용 10, 반출 80, 같은 키 재전송은 저장된 결과를 돌려주고 행을 추가하지 않음, 트리거 0|일치|통과|
|다건 반입확정(상품 2개)|영수증 1, 라인 2, 도크 보유 60, 오류 뷰 0|일치|통과|
|할당 해제·예약 해제·반출 취소|해제 뒤 미할당 0·할당 50·가용 40, 취소 80 뒤 가용 90·할당 0|일치|통과|
|피킹 반송 실패 롤백|원장 삽입 직후 강제 오류 → 전 표 스냅숏 불변, 같은 키 재실행 성공|일치|통과|
|부족 대체 할당(EX8-03)|다른 저장 구획으로 `REALLOCATED`, 그 구획 할당 10|수정 전 `PG::FeatureNotSupported`(0A000), 수정 후 일치|통과(수정 후)|
|피킹 작업 취소·DAMAGE 처분|작업 취소 10(재전송 동일), DAMAGED 구획 20|일치|통과|
|**증빙 소비(MISSING, 승인 권한 있음)**|`CONSUMED`, 소비 사건=처분 사건, `approved_grant_id` 유지, `consumed_at ≥ approved_at`, 재전송 동일, 다른 키 재사용 거절, 엔진 오류 뷰 0|일치. `approved_grant_id IS NOT DISTINCT FROM ?`가 값이 있는 경우에 맞음|통과|
|증빙 소비(SHORTAGE_COUNT, 승인 권한 NULL)|`CONSUMED`, `approved_grant_id` NULL, 오류 뷰 5개 0|일치(NULL 경우의 M1)|통과|
|Rails 반입 API|예정→도착→검수→반입확정→반송, 재전송 동일, 사건·원장·영수증 1·1·1, 오류 뷰 0|일치|통과|
|Rails 23505|같은 문서번호 두 번째 요청 409 `DOCUMENT_CONFLICT`(제약 이름 `uk_inbound_doc_no`). 다른 유일키(`uk_command_request`)는 500 `DB_ERROR`|일치|통과|
|Rails 55P03·57014|다른 세션이 `be_period`를 잠근 동안 `lock_timeout` 50ms → `LockWaitTimeout`(55P03) → 503 `BUSY`. `statement_timeout` 20ms → `QueryCanceled`(57014) → BUSY 아님, 500. `Deadlocked`(40P01)와 원인 사슬 속 55P03은 BUSY|일치. 대기는 서버 시간 제한으로 만들었고 sleep 판정 없음|통과|
|Rails user 모드 증빙 소비|부트스트랩·사용자·권한을 실제 서비스로 만들고(IDENTITY 번호 중복 없음), 등록→승인→`SHORTAGE_COUNT` 소비. `APPROVER_RECHECK` 1, `COMMAND_COMMITTED` 1, `v_auth_errors`와 오류 뷰 0|일치|통과|

SQLite 쪽: M1과 스칼라 max 대체가 들어간 `count_evidence.rb`로 기존 증빙 시험(a7 150건 안의 count_evidence·outbound_policy, auth 13건, rails 222건)이 모두 통과했다. `FOR UPDATE OF stock_slice`는 SQLite 어댑터가 잠금 절을 만들지 않으므로 SQLite SQL은 바뀌지 않는다(`test_ex8_03_reallocate_and_finish` 통과).

## 5. 설계·작업서와 달라진 점

|번호|내용|이유|
|---|---|---|
|D1|스칼라 `max(?, approved_at)`를 설계안 `GREATEST` 대신 `CASE WHEN ? > approved_at THEN ? ELSE approved_at END`로 바꿨다|SQLite에는 `GREATEST`가 없다. 한 SQL로 두 DB에서 같은 의미(둘 중 큰 값, NULL이면 NULL)를 낸다. 어댑터별 분기를 만들지 않았다|
|D2|`documents.rb`·`receipt_document.rb`를 고쳤다(어댑터 검사 1줄씩, `LAB_ADAPTERS` 사용). 작업서 허용 파일에는 `business_engine.rb`만 있었다|같은 S17 검사가 세 파일에 있다. 두 줄을 두면 문서·다건 반입 경로가 PostgreSQL에서 `UNSUPPORTED_LAB_DATABASE`로 멈춘다|
|D3|`outbound_changes.rb:141`(부족 대체 구획 찾기)의 `.lock`을 `.lock("FOR UPDATE OF stock_slice")`로 바꿨다. 허용 파일 밖이다|PG-03이 찾은 결함: 이 문장은 `v_hold_sum`(GROUP BY 뷰)을 LEFT JOIN하므로 PostgreSQL이 `FOR UPDATE cannot be applied to the nullable side of an outer join`으로 거절한다. 잠그려던 대상은 원래 `stock_slice` 행뿐이라 의미가 같고, SQLite는 잠금 절을 무시하므로 SQLite SQL은 그대로다. 설계 S16(잠금 SQL 첫 실행)이 예상한 종류의 문제다|
|D4|엔진 PostgreSQL 시험(`test_pg`)이 `app/wms/Gemfile`(`BUNDLE_WITH=postgresql`)로 실행된다|`app/prj001/Gemfile`은 허용 파일이 아니다. 두 Gemfile의 activerecord·minitest 버전은 같다(8.0.2, 5.25.5)|
|D5|데이터·점검 SQL 파일은 `db_pg`에 복사하지 않고 `db/`에서 읽는다(Q5 설계는 "같은 번호로 번역"). 번역본이 필요한 8개만 `db_pg`에 있다|번역이 필요 없는 파일을 복사하면 드리프트만 늘어난다. 그대로 실행됨을 시험과 직접 실행으로 확인했다|
|D6|`count_evidence.fk_evidence_grant`는 `15`가 아니라 `16_auth.sql`에서 `ALTER TABLE ... ADD CONSTRAINT`로 붙인다|PostgreSQL은 참조 표(`scope_grant`)가 먼저 있어야 한다. 열 순서와 제약 내용은 같다(drift 시험)|
|D7|`scope_grant`·`auth_audit`만 IDENTITY, 나머지 번호는 `lab_seq`. `Wms::Sql.insert`는 PostgreSQL에서 `RETURNING <기본키>`|Q4 그대로. 자동 번호 표는 이 두 개뿐임을 코드에서 확인|
|D8|연결 끊김(08xxx) 재시도는 넣지 않았다(Q8은 승인). 재시도 대상은 55P03·40P01·40001|복구 동작은 PG-13(P07-D)에서 시험과 함께 붙인다. 시험 없이 재시도 범위를 넓히지 않았다|
|D9|하네스 필드 이름은 설계 예시 `enabled_if_env` 대신 `requires_env`. PostgreSQL 묶음에는 `watch`를 두지 않았다|편집 훅(`.claude/hooks/post_edit_check.rb`, 허용 파일 아님)은 `requires_env`를 모른다. `watch`가 없으면 훅이 PostgreSQL 묶음을 시작하지 않는다|

## 6. 독립 설계 검토 지적 반영

|지적|반영|
|---|---|
|M1 `approved_grant_id IS ?`|`IS NOT DISTINCT FROM ?`. SQLite(3.39 이상) 기존 시험과 PostgreSQL 시험(NULL·값 있음 두 경우) 통과|
|P07-A 완료 기준에 증빙 소비 1건 성공|엔진 시험 2건(MISSING 권한 있음, SHORTAGE_COUNT 권한 NULL), Rails user 모드 1건|
|시험 DB는 템플릿 복제|엔진·Rails 모두 프로세스당 템플릿 1개, 시험마다 `CREATE DATABASE ... TEMPLATE`|
|두 세션 순서 제어는 정책 객체 `record_success!` 훅을 게이트로|P07-C 범위. 작업서 P07-C에 방법을 기록했다(엔진 코드 변경 없음)|
|FOR SHARE 병행 시험의 허용 파일 보완|작업서 P07-C에 근거와 함께 기록했다(PG-12 안 A는 `business_engine.rb:177` 업무일 잠금 절을 바꿔야 하므로 시험 전용 스위치 또는 별도 승인이 필요)|

## 7. 미검증과 남은 일

- **미검증**: 여러 세션 경합 전부(PG-04~14, 16~21), EX-007 28표 78행 대조(PG-01)와 SQLite 응답 대조(PG-02), 연결 끊김 복구(PG-13), CI PostgreSQL 작업, Windows에서 pg gem 설치(lock에는 `x64-mingw-ucrt` 미리 컴파일 gem이 들어갔으나 실행하지 않음), 사용자 PC의 PostgreSQL 환경.
- 기존 SQLite 시험 묶음(a7, rails 등)을 PostgreSQL에서 그대로 돌리지 않았다. 그 시험들은 `ORDER BY rowid`, `PRAGMA` 등 SQLite 전용 확인을 쓴다(P07-B에서 PG-01·02로 대조).
- 남은 결정 없음(P07-A 범위). D2·D3은 허용 파일 밖 변경이므로 독립 검토와 사용자 확인 대상이다.
- 다음: 독립 검토 → 사용자 병합 결정 → P07-B(EX-007 대조).

## 8. Wiki

운영지침·지식 지도를 읽었다. [개발현황](../wiki/프로젝트관리/개발현황.md), [동시성제어](../wiki/아키텍처/동시성제어.md), [로드맵](../wiki/프로젝트관리/로드맵.md), [미결사항](../wiki/프로젝트관리/미결사항.md), [log.md](../wiki/log.md)를 갱신했다. 지식 지도의 링크·설명은 바꿀 필요가 없었다.
