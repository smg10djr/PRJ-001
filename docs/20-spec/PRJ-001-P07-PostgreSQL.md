---
project: PRJ-001
id: P07-PostgreSQL
status: draft
date: 2026-12-18
baseline: e459b36
database: SQLite(현행) → PostgreSQL(설계 초안, 미실행)
---
# P07 · PostgreSQL 이식 설계 초안

[작업서](../40-tasks/PRJ-001-P07.md) · [시험 계획 PG-01~](../40-tasks/PRJ-001-P07-tests.md) · [ADR-DEV-002](../30-decisions/ADR-DEV-002-SQLite-PostgreSQL.md) · [ADR-DEV-004](../30-decisions/ADR-DEV-004-SQLite-Indexes.md) · [ADR-DEV-005](../30-decisions/ADR-DEV-005-Quantity-Rounding.md) · [BE-007](../40-tasks/PRJ-001-BE-007.md) · [개발 가이드 P07·G2·G3](../00-Development-Guide.md) · [동시성제어 Wiki](../wiki/아키텍처/동시성제어.md) · [트랜잭션 Wiki](../wiki/아키텍처/트랜잭션.md)

이 문서는 **설계 초안**이다. DDL·엔진·Rails 코드·기존 시험·CI·승인 문서를 바꾸지 않았고 PostgreSQL을 설치하거나 실행하지 않았으며 `pg` gem도 설치하지 않았다. 아래 SQL과 명령은 설계 설명이며 실행 지시가 아니다.

## 0. 근거 표시 규칙

|표시|뜻|
|---|---|
|**[실행]**|이번 작업에서 실제로 실행한 결과(SQLite 기준선만 해당)|
|**[코드 읽기, 미실행]**|저장소 파일을 읽어 확인한 내용. 실행하지 않았다|
|**[PG 문서, 미실행]**|PostgreSQL·Rails 공식 문서로 확인한 동작. PostgreSQL에서 실행하지 않았다|
|**[미확인]**|근거를 찾지 못했거나 실행해야만 알 수 있다|

SQLite 결과는 PostgreSQL 잠금·성능의 판정 근거가 아니다(ADR-DEV-002, CLAUDE.md E5). 이 문서의 모든 PostgreSQL 동작 서술은 P07 시험(PG-01~)으로 확인하기 전까지 가설이다.

## 1. 시작 기준 [실행]

|항목|결과|
|---|---|
|main|`e459b36`(PR 22 병합) 포함, 미커밋 변경 없음. 브랜치 `p07-design` 생성|
|`ruby bin/check.rb`(app/prj001)|10단계 PASS. a7 150건 2139단언, precision 5건, reservation 7건, daily 9건, recheck 7건, p06 16건, **rails 222건 6195단언**, auth 13건. EX-007 28표 78행, 불변식 PASS. 끝 줄: "SQLite only: PostgreSQL locking/concurrency is not verified."|
|`py -3 tools/inbound.py check`|PASS 11 sources / 8 entities / ERD matches|
|`psql --version`|**psql 없음**(명령을 찾지 못함). PostgreSQL은 이 PC에 설치되어 있지 않다. 설치·실행은 이번 범위가 아니다|

## 2. SQLite 전용 구문과 PostgreSQL 대응

모두 [코드 읽기, 미실행]. 줄 번호는 `e459b36` 기준이다. 항목 20개 중 S01~S09는 사용자가 지정한 대상이고 S10~S20은 읽다가 추가로 찾았다. S05는 SQL에서 쓰이지 않아 이식 작업이 없다(이식 대상 19개).

|ID|SQLite 구문|근거(파일:줄)|PostgreSQL 대응·주의|
|---|---|---|---|
|S01|`lab_seq`(autoincrement 표, 999 삽입)와 `last_insert_rowid()`로 번호 발급|`db/02_lab.sql:2-3`, `lib/business_engine.rb:180-183`(`uid`), `lib/count_evidence.rb:51`, `wms/lib/wms/sql.rb:31`, `wms/lib/wms/audit.rb:11`(주석)|공용 시퀀스(`CREATE SEQUENCE lab_seq START 1000`)와 `SELECT nextval('lab_seq')`. 자동 PK 표는 IDENTITY + `RETURNING`. 4절|
|S02|`sqlite_master`, `PRAGMA table_info / foreign_key_check / integrity_check / foreign_keys`|`lib/count_evidence.rb:15`, `bin/auth_upgrade.rb:19-32,54-65,81,99-103,124-130`, 시험 `test/a7_test.rb:26`, `test/auth_test.rb:322-346`, `test/count_evidence_test.rb:37-38,160-161`|`information_schema`·`pg_catalog`(`to_regclass('count_evidence')`, `pg_indexes`, `pg_trigger`). `foreign_key_check`에 해당하는 사후 명령이 없다. PostgreSQL은 FK를 즉시 강제하므로 "위반 행 0" 시험은 정합 시험으로 바꾸어야 한다. `PRAGMA foreign_keys=OFF`로 일부러 위반을 만드는 시험(`count_evidence_test.rb:160`)은 `session_replication_role=replica`(슈퍼유저) 같은 별도 수단이 필요하다. `auth_upgrade.rb`는 SQLite 파일 업그레이드 도구라 이식 대상이 아니다(PostgreSQL 이행은 새 DB에 적재)|
|S03|`STRICT` 표|`db/15_count_evidence.sql:68`, `db/16_auth.sql:17,33,78`(머리 주석 `15:1`, `16:1`)|PostgreSQL 컬럼 타입은 항상 엄격하다. 키워드는 삭제한다. 단 `INTEGER`는 PostgreSQL에서 32비트다(S08)|
|S04|`NOT GLOB '*[^A-Z_]*'`|`db/16_auth.sql:24`|`CHECK (role_code ~ '^[A-Z_]+$')`. 둘 다 대소문자를 구분한다|
|S05|`strftime`|SQL(`db/*.sql`, `lib`, `wms`)에서 **사용 0건**. Ruby `Time#strftime`만 `wms/lib/wms/audit_query.rb:38`에 있다|DB와 무관. 대응 불필요. 이식 중 SQL에 나타나면 `to_char`·`extract`|
|S06|부분 유일(UNIQUE) 인덱스 `... WHERE ...`|`db/01_schema.sql:155-157`(`p03_no_lot`, `p03_pool`), `:158`(`p03_active_hold`, 일반), `db/16_auth.sql:34,79-82`|그대로 지원된다. 이름을 유지한다(오류 분류가 제약 이름을 쓴다, 6절). ADR-DEV-004의 3개를 바꾸지 않는다|
|S07|표현식 유일 인덱스 `case when ... end`|`db/01_schema.sql:104`(`uk_event_hold_type`), `db/07_documents.sql:17-18`(`uk_inspection_active`)|PostgreSQL은 함수 호출이 아닌 표현식에 **바깥 괄호**가 필요하다: `((case when ... end))`. 같은 의미의 부분 유일 인덱스(`WHERE hold_id IS NOT NULL`, `WHERE status='ACTIVE'`)로 쓸 수도 있으나 의미 동치를 PG-03에서 확인한 뒤에만 쓴다. 기본안은 문자 그대로의 번역|
|S08|정수 밀리초 시각, 정수 *_milli|`db/15_count_evidence.sql:3-4,27-31,35,37`, `db/16_auth.sql:80,93,123`, `wms/lib/wms/clock.rb:6`|**`bigint`**. PostgreSQL `INTEGER`는 32비트라 1.7e12(밀리초)와 `999999999999999`(`15:27`)가 들어가지 않는다. ID 열도 시퀀스가 길어지므로 `bigint`로 통일을 제안한다(Q4)|
|S09|`decimal(18,3)` 수량|`db/01_schema.sql:14,27-29,44,56,65,73,81`, `db/02_lab.sql:34-35`, `db/07_documents.sql:9,12`, `db/10_shipping.sql:5,25`. 엔진 입력 한도 `lib/business_engine.rb:121`, `lib/documents.rb:119`, `lib/receipt_document.rb:60`(`\d{1,12}(\.\d{1,3})?`)|`numeric(18,3)`. SQLite는 선언을 강제하지 않는다. PostgreSQL은 소수 3자리 초과 값을 **저장할 때 반올림**하고 정수 15자리 초과는 오류(22003)다[PG 문서, 미실행]. 따라서 엔진의 PRECISION 거절이 계속 1차 방어다. `round(a-b,3)`은 numeric에서만 쓸 수 있으니(`round(double precision, int)`는 없음) 모든 수량이 numeric이어야 한다. ADR-DEV-005가 12자리 상한을 "PostgreSQL 전환 시 다시 정한다"고 했다(Q10)|
|S10|`CHECK (effective_date=trunc(effective_date))`|`db/01_schema.sql:76`|PostgreSQL `date`에는 시각이 없고 `trunc(date)`가 없다. 제약을 `date` 타입으로 대체한다(제약 삭제가 아니라 타입이 같은 보장을 한다). 영구 제약 변경이므로 별도 승인 항목(Q16)|
|S11|스칼라 `max(a, b)`|`lib/count_evidence.rb:127`(`consumed_at=max(?, approved_at)`)|PostgreSQL `max`는 집계 전용이라 오류다. `GREATEST(?, approved_at)`. 엔진 코드 변경이다(P07-A, 승인 후)|
|S12|불리언 덧셈 `(a IS NOT NULL)+(b IS NOT NULL)=1`|`db/16_auth.sql:72`|`num_nonnulls(command_id, doc_request_id)=1` 또는 `(command_id IS NULL) <> (doc_request_id IS NULL)`|
|S13|SQLite의 `IS NOT`(널 안전 비교)|`db/16_auth.sql:100`|`IS DISTINCT FROM`|
|S14|`datetime default current_timestamp`|`db/01_schema.sql:38,45,71`, `db/02_lab.sql:7,16`, `db/10_shipping.sql:8`. 비교하는 곳 `db/12_ex007.sql:23`(`posted_at<>released_at`), `db/14_event_checks.sql`|SQLite는 UTC 문자열(초 단위). PostgreSQL은 `timestamptz`(또는 UTC `timestamp(3)`)를 정해야 한다. 같은 값을 두 번 쓰는 등치 비교는 엔진이 값을 직접 넣을 때만 안전하다(Q12)|
|S15|`integer primary key` 자동 rowid|`wms/lib/wms/sql.rb:31`을 쓰는 `scope_grant`·`auth_audit`(`wms/lib/wms/audit.rb:32`, `user_admin.rb:44`, `bootstrap.rb:37`)|`GENERATED BY DEFAULT AS IDENTITY` + `INSERT ... RETURNING id`. 이관 시 IDENTITY 시퀀스도 `setval`한다(4절)|
|S16|`lock`이 SQLite에서는 SQL을 만들지 않음, 쓰기 `BEGIN IMMEDIATE`|`wms/config/database.yml:8-12`(`timeout: 5000`, `default_transaction_mode: immediate`). 엔진 `.lock` 호출 줄 43곳(`business_days.rb` 1(2026-12-23 추가), `business_engine.rb` 10, `outbound_changes.rb` 12, `shipping.rb` 8, `task_actions.rb` 4, `restrictions.rb` 4, `receipt_document.rb` 3, `documents.rb` 1)|SQLite에서는 `SELECT ... FOR UPDATE`가 한 번도 실행되지 않았다. PostgreSQL에서 **처음 실행되는 SQL**이므로 PG-03이 모든 잠금 호출의 SQL을 기록해 확인한다. 쓰기 직렬화(전역 한 줄)가 없어지고 행 단위 경합이 생긴다|
|S17|어댑터 이름 검사|`lib/business_engine.rb:133`(`adapter_name == "SQLite"` → `UNSUPPORTED_LAB_DATABASE`), `test/lab_schema.rb:3`|엔진이 PostgreSQL에서 시작조차 하지 않는다. 허용 목록을 넓히는 엔진 변경이 필요하다(P07-A)|
|S18|SQLite BUSY 예외 클래스|`wms/lib/wms/busy.rb:14`(`SQLite3::BusyException`, `ActiveRecord::StatementTimeout`)|6절|
|S19|유일 위반 메시지 문자열 판별|`wms/lib/wms/error_mapper.rb:64-68`(DOCUMENT_UNIQUE 정규식 4개). 같은 종류의 가정: `wms/lib/wms/user_admin.rb:26,50`, `bootstrap.rb:48`|6절. 메시지가 아니라 SQLSTATE와 제약 이름으로 판별한다|
|S20|위치 지정 `INSERT ... VALUES`·열 순서 가정|`db/03_masters.sql`, `03_seed.sql`, `04_bridge.sql`, `08_bridge.sql`(`insert into arrival_line values (1,1,1,1,1)`, `insert into warehouse_task_line select 1,1,1,slice_id,...`)|`ALTER TABLE ... ADD`로 붙은 열의 순서가 PostgreSQL DDL에서도 같아야 위치 지정 삽입이 맞는다. DDL 번들은 열 순서를 SQLite와 같게 유지하고 PG-01이 대조한다|

**전수 읽기 한계 [미확인]**: 이번에는 `db/*.sql` 17개 전체를 핵심 구문으로 `grep`하고 01·02·07·15·16과 짧은 검사 SQL(03~06, 08, 09, 11, 13, 14)을 읽었다. `10_shipping.sql` 31줄 이후, `12_ex007.sql` 전체와 뷰(`v_inbound_errors`, `v_restriction_errors`, `v_ship_errors`)의 구문은 줄 단위로 읽지 않았다. P07-A의 첫 작업은 파일별 전수 변환 점검이다.

### 2.1 이식에서 의미가 같은 것(바꾸지 않는다)

- 복합 FK의 NULL 성분 검사 생략(`db/01_schema.sql:90` 주석)은 PostgreSQL 기본(`MATCH SIMPLE`)도 같다. `MATCH FULL`로 바꾸지 않는다.
- UNIQUE에서 NULL을 서로 다른 값으로 취급하는 점도 같다. 그래서 LOT 없는 구획의 중복을 `p03_no_lot`이 막아 준다(`db/01_schema.sql:47`, `:155`). PostgreSQL 15의 `NULLS NOT DISTINCT`로 대체할 수 있지만 영구 제약 변경이라 별도 승인 항목이다(Q17). 기본안은 기존 부분 인덱스 유지.
- 트리거는 추가하지 않는다(ADR-DEV-004). 원장 불변성을 PostgreSQL 권한(`REVOKE UPDATE, DELETE`)으로 강제하는 안은 ADR-DEV-004 "남은 책임"에 있으며 승인 전에는 설계만 남긴다(Q20).

## 3. 현재 거래의 흐름과 잠금 순서 [코드 읽기, 미실행]

`app/prj001/lib`가 한 요청에서 하는 일을 순서대로 적는다. 단계 번호는 6절과 시험표가 인용한다.

|순서|동작|근거|
|---|---|---|
|①|트랜잭션 시작, 정책 `begin_attempt!`. 같은 `request_key`의 영수증이 있으면 해시 비교 후 재현|`business_engine.rb:226-236`|
|②|영수증 삽입 `INSERT command_receipt(source_system, request_key)`. 유일키 `(source_system, request_key)`가 중복 요청의 최종 방어선|`business_engine.rb:238`(`uid` 발급 포함), `db/01_schema.sql:39`|
|③|**업무일 행 잠금** `BePeriod.lock.find_by(business_day:)` 뒤 `OPEN` 확인|`business_engine.rb:167`(호출 `:239`), 문서 경로 `documents.rb:152`|
|④|**가용 제어(K) 행 잠금** `StockAvailCtrl.lock`. 여러 상품이면 상품 번호 오름차순|`business_engine.rb:257`, `receipt_document.rb:106-108`, `shipping.rb:10-12`, `task_actions.rb:11`|
|⑤|원천 문서·작업 행 잠금(도착 라인, 작업, 출고 라인 등)|`business_engine.rb:298,304`, `lock_rights :452`, `documents.rb:196-209`|
|⑥|재고구획 행 잠금. `slice_id` 오름차순. 없으면 K 잠금 아래에서 생성|`business_engine.rb:314-316`, `shipping.rb:13`, `task_actions.rb:12`, `receipt_document.rb:134`, `outbound_changes.rb:29`|
|⑦|확보 행 잠금. `commitment_id` 오름차순|`business_engine.rb:455`, `shipping.rb:14`, `task_actions.rb:14,58`, `outbound_changes.rb:30`|
|⑧|작업 라인·검수 행 잠금, 업무 반영, 사후 검산 `verify`(원장·확보·잔액 전체 이력 합산, C-3), 결과 저장, 성공 감사 행|`business_engine.rb:319-324,539-560`, `lib/count_evidence.rb`|
|⑨|커밋. 실패하면 전체 롤백. 거절 감사 행은 롤백 뒤 새 트랜잭션|CLAUDE.md E6, `engine_gateway.rb:43-50`|

**관찰**

1. 업무일 행(③)이 K(④)보다 먼저다. BE-007 §1 2·3항과 같은 순서이며 문서와 코드의 충돌이 없다.
2. 구획은 K를 잡은 뒤에만 만들어진다(⑥이 ④ 뒤). 그래서 같은 K의 신규 구획을 두 요청이 동시에 만들지 못하고, `p03_no_lot`·구획 유일키 위반(23505)이 나지 않을 것으로 **읽힌다**. K 잠금을 줄이는 변경(BE-007 C-2 개선안 3)을 하면 이 직렬화가 사라지고 23505가 500 `DB_ERROR`로 샌다. 시험 PG-16이 이를 확인하고 6절이 분류 규칙을 미리 정한다.
3. 시나리오마다 ⑤의 대상이 달라서(도착·작업·출고 라인·검수·출고 헤더) 전 시나리오가 하나의 전역 순서를 따르는지는 문서에 없다(BE-007 §1 4항은 제안). 코드에서 역순 잠금 후보는 발견하지 못했으나 **전수 확인하지 못했다**. PG-11이 확인한다.
4. SQLite에서 쓰기는 `BEGIN IMMEDIATE`로 전역 직렬화되어 교착과 행 단위 대기가 나타나지 않는다. 이 차이가 P07의 본질이다.

## 4. 키 발급과 기존 키 이관

### 4.1 발급 방식(제안, Q4)

|대상|현재|PostgreSQL 제안|
|---|---|---|
|엔진이 번호를 직접 넣는 표(`command_id`, `event_id`, `slice_id`, `commitment_id`, `receipt_id`, `receipt_line_id`, `request_id`, `evidence_id` 등. `uid` 호출 21줄)|`INSERT lab_seq` 뒤 `last_insert_rowid()`(`business_engine.rb:180-183`, `count_evidence.rb:51`)|공용 시퀀스 한 개 `lab_seq`를 유지한다. `uid`는 `SELECT nextval('lab_seq')`로 바꾼다. **번호 공간이 한 개라는 성질을 유지**하므로 `legacy_use?`(CHECK_ACTION·SHORTAGE_COUNT 번호와의 충돌 검사, `count_evidence.rb:52-53,111-112`)와 엔진 입출력 ID 검사(`OUTPUT_ID`)가 그대로 맞는다. 시작값은 SQLite와 같은 1000|
|DB가 번호를 만드는 표(`scope_grant`, `auth_audit`)|rowid 자동|`GENERATED BY DEFAULT AS IDENTITY`. `RETURNING`으로 id를 받는다|
|`wms_user.user_id`|`max(user_id, counted_by, approved_by)+1`(`user_admin.rb:144-148`)|**경합 위험이 있다**(7절 충돌 3). 시퀀스 또는 잠금이 필요하다. 영구 변경이므로 Q18로 둔다|

번호 열은 모두 `bigint`로 제안한다. 시퀀스의 `nextval`은 **롤백되지 않는다**: 실패한 요청의 번호는 건너뛴다[PG 문서, 미실행]. 업무 식별자는 번호가 아니므로(ADR-DEV-002: 테스트 생성 ID는 업무 식별자로 대응) EX-007 대조에 영향이 없다. 또한 번호 순서는 커밋 순서가 아니다. 번호나 `posted_at`을 "마지막으로 처리한 지점"으로 쓰는 소비자(ERP 추출 등, 1차 검토서 H-6)는 이 범위 밖이다.

### 4.2 기존 키 이관 시 충돌 검사(설계)

P07은 빈 DB에 EX-007과 시험 자료를 적재한다. 기존 SQLite 데이터를 옮기는 경우를 위해 아래 순서를 정한다. 실행 코드가 아니라 절차 설계다.

1. 신규 쓰기를 멈춘 사본에서 시작한다(ADR-DEV-004 이관 절차와 같은 원칙). 중복 행은 자동 삭제하지 않는다.
2. `uid`로 발급한 번호가 든 모든 열의 최댓값을 구한다(열 목록은 P07-A에서 `uid` 호출 21곳과 DDL로 확정). 그 최댓값과 999 중 큰 값을 `M`이라 한다.
3. `setval('lab_seq', M, true)`로 다음 발급값을 `M+1`로 맞춘다. IDENTITY 표도 `pg_get_serial_sequence`로 시퀀스를 찾아 같은 방식으로 맞춘다.
4. 검사: 새로 `nextval`한 값이 `M`보다 크고 어떤 표의 기존 번호와도 겹치지 않아야 한다. 검사 질의 결과 0행이 기준이다.
5. 전역 번호 공간 규칙(서로 다른 표의 번호가 같지 않아야 하는 곳)은 `legacy_use?`와 같은 질의로 확인한다.
6. 이관 뒤 EX-007 대조(PG-01)와 불변식 뷰 0행을 확인한다.

## 5. 트랜잭션 격리 수준과 잠금 규약

### 5.1 격리 수준(제안, Q3)

**READ COMMITTED + 명시적 행 잠금**을 기본안으로 한다. Rails/PostgreSQL 기본값이며 엔진이 이미 "잠근 뒤 다시 읽는다" 규약(`STALE_SCOPE` `business_engine.rb:259`, `receipt_document.rb:124`, BE-007 §1 2·5항)으로 쓰여 있다. READ COMMITTED에서 `SELECT ... FOR UPDATE`는 대기 끝에 **최신 커밋 버전**을 돌려준다[PG 문서, 미실행]. REPEATABLE READ·SERIALIZABLE은 40001을 정상 경로에서 일으켜 재시도 부담이 커지며 현재 규약과 이중 장치가 된다. 단, 잠그지 않은 행을 읽는 집계(예: K 아래 확보 합계)는 **문장마다 새 스냅샷**을 보므로, 검산이 읽는 모든 행이 잠금 범위 안인지 PG-03·PG-04에서 확인한다.

### 5.2 잠금 규약(제안)

1. 순서는 3절의 ②→③→④→⑤→⑥→⑦→⑧을 **전역 순서**로 문서화하고 시나리오가 이를 따르도록 한다. 같은 단계 안에서는 기본 키 오름차순.
2. `FOR UPDATE`는 행을 쓸 가능성이 있는 대상에만 걸고, 다중 행은 한 문장에서 `ORDER BY 기본키`로 잠근다(`receipt_document.rb:134`, `outbound_changes.rb:29-30`이 이미 그 모양). `ORDER BY`와 `FOR UPDATE`를 함께 쓴 문장이 동시 갱신으로 순서가 어긋나 반환될 수 있다는 주의가 PostgreSQL 문서에 있는지는 **확인하지 못했다**[미확인]. PG-11이 역순 요청으로 관측한다.
3. `FOR UPDATE`는 집계·`GROUP BY`·`DISTINCT`·`UNION` 문과 함께 쓰지 못한다. 현재 `.lock` 호출은 단일 행 조회라 해당이 없어 보이나 SQLite에서 SQL이 만들어진 적이 없으므로 PG-03이 SQL을 모두 기록해 확인한다.
4. 연결마다 `lock_timeout`을 설정한다(예: 5초, Q8). 예상 최악 대기 시간은 `재시도 횟수 × lock_timeout`이므로 요청 제한 시간과 함께 정한다. `statement_timeout`은 별도 값이며 같거나 작으면 lock_timeout이 의미가 없다[PG 문서, 미실행].
5. 자식 행 삽입은 부모 행에 `FOR KEY SHARE` 성격의 잠금을 건다[PG 문서 기준 일반 지식, 미실행]. 엔진 밖에서 `outbound_line` 등을 삽입하는 경로(주문 적재)가 K 행 `FOR UPDATE`와 충돌할 수 있다. 이 경로는 P07 범위 밖이고 P08 관찰 대상이다.

### 5.3 업무일 행 잠금(C-2)과 구획 선잠금의 순서

현재: ③ 업무일 행 `FOR UPDATE` → ④ K → ⑥ 구획. 모든 재고 거래가 그날의 같은 행을 배타적으로 잡으므로 서로 다른 상품도 직렬화된다. SQLite에서는 쓰기 자체가 직렬이라 이 비용이 드러나지 않았다(1차 검토서 C-2: "`lock`이 아무 SQL도 만들지 않아 문제가 시험에 드러나지 않는다"). PostgreSQL에서 처음으로 측정할 수 있다.

|안|거래|마감|쟁점|상태|
|---|---|---|---|---|
|기준선|`FOR UPDATE`|`FOR UPDATE`|다른 상품 대기, 처리량 상한 = 1/평균 거래 시간|**P07 기본**|
|A|`FOR SHARE`|`FOR UPDATE` 후 상태 변경|거래끼리는 막지 않는다. **`FOR KEY SHARE`를 쓰면 안 된다**: 마감이 하는 `UPDATE status`는 키가 아닌 열을 바꾸는 `FOR NO KEY UPDATE`라 `FOR KEY SHARE`와 충돌하지 않아 마감이 거래를 못 막는다[PG 문서 기준, 미실행]. 마감 대기 중 신규 거래가 계속 들어올 때 마감이 지연되는지 측정|P07에서 병행 시험(PG-12), 채택은 P08 측정 뒤|
|B|상품 키에 대응하는 제어 행 `FOR SHARE`|해당 날짜 전 제어 행을 오름차순 `FOR UPDATE`|새 표·행 수 고정이 필요(BE-007 §2 후보 B)|**새 영구 표 → 별도 승인(Q15)**|
|C|`pg_advisory_xact_lock_shared(키)`|`pg_advisory_xact_lock(키)`|표 변경이 없다. 키를 날짜에서 계산하는 규약과 모든 경로 적용이 필요|설계 후보. 채택 시 ADR|

**순서에 대한 판단**: 업무일 잠금(③)을 K(④)와 구획(⑥)보다 **앞**에 두는 순서를 유지한다. 마감 작업은 K·구획 행을 잠그지 않으므로 어느 순서든 교착 사이클은 만들어지지 않는다. 그래도 앞에 두면 마감 대기 중인 거래가 K·구획 잠금을 쥐고 기다리지 않아 다른 거래를 막지 않는다. 마감 상태를 읽고 나서 이전 조회값을 재사용하지 않는다(BE-007 §1 2항).

엔진에는 마감 명령이 없다. 마감은 시험이 `BePeriod.update_all(status:"CLOSED")`로 흉내 낸다(`test/period_test.rb:34-87`). PG-12의 "마감 측"도 시험용 트랜잭션(`SELECT ... FOR UPDATE` 뒤 `UPDATE`)이며 업무 Action이 아니다.

### 5.4 교착 방지

- 규약 준수 경로는 같은 순서로 잡으므로 서로 교착하지 않는다. 그래도 교착(40P01)은 서버가 한쪽을 중단시켜 항상 풀린다. 필요한 것은 **중단된 거래의 완전 롤백과 같은 키 재시도**다(6절, PG-11).
- 교착 시험은 엔진만으로 만들 수 없다(엔진이 정렬 순서를 지킨다). 시험 측 원시 세션이 역순으로 잠그도록 한다(PG-11). 어느 쪽이 중단되는지는 PostgreSQL이 정하므로 시험은 "정확히 한쪽만 40P01"을 단언한다.

## 6. 오류 분류의 PostgreSQL 대응

### 6.1 BUSY 대신 무엇을 재시도하나

SQLite BUSY는 "다른 연결이 쓰기 잠금을 쥐고 있어 기다리다 시간 초과"였다(`busy.rb:14`). PostgreSQL에는 BUSY가 없다. 아래 SQLSTATE로 분류한다[PG 문서, 미실행].

|SQLSTATE|이름|발생 조건|분류(제안)|
|---|---|---|---|
|55P03|lock_not_available|`lock_timeout` 초과, `NOWAIT` 실패|재시도 가능. 응답 503 `BUSY`|
|40P01|deadlock_detected|교착 해소로 한쪽 중단|재시도 가능(전체 롤백 후). 503 `BUSY`|
|40001|serialization_failure|REPEATABLE READ/SERIALIZABLE에서만. 기본안(READ COMMITTED)에서는 정상 경로에서 나오지 않아야 한다|재시도 가능. 나오면 격리 수준 가정이 깨졌다는 신호로 로그|
|57014|query_canceled (`statement_timeout`)|질의 시간 초과|**재시도하지 않음**(느린 질의는 결함 후보). 503, 운영 알람. Q8|
|23505|unique_violation|유일 제약 위반|6.2|
|23503, 23514, 22003, 22P02|FK·CHECK·수치 범위·형식|결함 또는 입력 문제|현행처럼 500 `DB_ERROR`(경계는 엔진이 `PRECISION` 등으로 먼저 거절)|
|25P02|in_failed_sql_transaction|실패 뒤 같은 트랜잭션에서 계속 실행|코드 결함. 재시도 안 함. SQLite와 달리 실패한 문장이 트랜잭션 전체를 무효로 만든다|
|08xxx, 57P01 등|연결 끊김·서버 종료|진행 중이던 트랜잭션은 서버가 롤백. 응답이 유실됐을 수 있음|같은 `request_key`로 재시도하면 안전(결과가 있으면 재현, 없으면 새 처리). 횟수는 제한. PG-13|

**BUSY 판별 자리**: `Busy.busy?`는 원인 사슬(`cause`)을 최대 6단계 따라간다(`busy.rb:10-20`). 엔진이 DB 오류를 `DB_ERROR`로 다시 올리는 경로(`receipt_document.rb:100`대)에서도 원인이 보존되어야 한다. PostgreSQL에서는 예외 **클래스**(`PG::TRDeadlockDetected`, `PG::LockNotAvailable` 등 pg gem의 SQLSTATE별 클래스)나 `result.error_field(PG::Diagnostic::SQLSTATE)`로 판별하는 안을 제안하나, pg gem을 설치하지 않았고 Rails 8.0.2 어댑터가 어떤 Active Record 예외로 번역하는지(`LockWaitTimeout`, `Deadlocked`, `SerializationFailure`, `StatementTimeout` 등)는 이번에 **확인하지 못했다**[미확인]. P07-A에서 어댑터 소스와 PG-14로 확인한다. 판별은 예외 메시지 문자열이 아니라 SQLSTATE여야 한다(메시지는 서버 언어 설정에 따라 번역될 수 있다[PG 문서 일반 지식, 미확인]).

### 6.2 유일 위반(DOCUMENT_UNIQUE 정규식)

SQLite 메시지는 `UNIQUE constraint failed: inbound_order.warehouse_id, ...`(열 이름) 또는 `index 'uk_inspection_active'`다(`error_mapper.rb:64-68`). PostgreSQL 메시지는 `duplicate key value violates unique constraint "<이름>"`이고 DETAIL에 **키 값**(`Key (warehouse_id, doc_no)=(1, AR1) already exists`)이 실린다[PG 문서, 미실행]. 따라서:

1. 문자열 정규식을 쓰지 않고 **SQLSTATE `23505` + 제약 이름**으로 판별한다(오류 객체의 진단 필드 `CONSTRAINT_NAME`). 한 곳(`ErrorMapper`)에서 한다(E4 유지).
2. 그러려면 제약 이름이 안정적이어야 한다. 표 안의 이름 없는 `unique(...)`는 자동 이름이 붙는다. PostgreSQL DDL 번들에서 **명시 이름**을 붙인다(Q13).

|현재 정규식 대상|제약 이름(제안)|분류|
|---|---|---|
|`inbound_order(warehouse_id, owner_id, doc_no)` (`db/07_documents.sql:5`)|`uk_inbound_doc_no`|409 `DOCUMENT_CONFLICT`|
|`arrival(warehouse_id, doc_no)` (`db/02_lab.sql:8`)|`uk_arrival_doc_no`|409 `DOCUMENT_CONFLICT`|
|`uk_inspection_active` (`db/07_documents.sql:17`)|그대로|409 `DOCUMENT_CONFLICT`|
|`inspection(arrival_line_id, portion_no, revision_no)` (`db/07_documents.sql:16`, `uk_inspection_part`)|그대로|409 `DOCUMENT_CONFLICT`|
|`command_receipt (source_system, request_key)` (`db/01_schema.sql:39`)|`uk_command_request`|엔진이 이미 다룬다(`business_engine.rb:247` `replay_after_conflict`). 같은 키 동시 삽입에서 PostgreSQL은 **먼저 간 쪽이 끝날 때까지 기다린 뒤** 먼저 간 쪽이 커밋하면 23505, 롤백하면 진행한다[PG 문서, 미실행]. 오류가 아니라 대기다|
|`be_doc_request (source_system, request_key)` (`db/07_documents.sql:21`)|`uk_doc_request`|문서 경로의 같은 동작. 엔진 경로(`documents.rb:151`)가 같은 재생을 하는지는 PG-07이 확인한다|
|구획 자연키(`db/01_schema.sql:47`, `p03_no_lot`)|그대로|현재 코드에서는 K 잠금 때문에 나오지 않을 것으로 읽힌다(3절 관찰 2). 나오면 **재시도 가능**(같은 키 전체 재시도)으로 분류를 미리 정한다|
|`user_exists`·`grant_exists`·`uq_bootstrap` 등|`user_admin.rb:26,50`, `bootstrap.rb:48`|제약 이름별로 분류한다. 현재는 모든 유일 위반을 `USER_EXISTS`로 바꾼다(7절 충돌 3)|
|그 밖|-|500 `DB_ERROR`|

### 6.3 CLAUDE.md E4의 재정의(제안 문구)

> **E4 (PostgreSQL)** 엔진 사유 코드, `RecordNotFound`, 데이터베이스 오류를 한 곳에서 API 응답으로 바꾼다. 재시도 대상은 SQLSTATE `55P03`(lock_timeout), `40P01`(교착), `40001`(직렬화 실패), 연결 끊김뿐이며 같은 `request_key`로 트랜잭션 **전체**를 제한 횟수만 다시 한다(시도마다 정책 객체를 새로 만든다, E6). `57014`(statement_timeout)와 업무 규칙 위반은 재시도하지 않는다. 유일 위반은 SQLSTATE `23505`와 제약 이름으로 판별한다. SQLite 판(BUSY)은 SQLite 실행에만 남긴다.

CLAUDE.md는 승인 지침이므로 이 문서는 문구만 제안하고 고치지 않는다. 같은 키 재시도는 응답 유실에도 안전해야 한다(E3).

## 7. 문서와 코드의 충돌·오래된 곳 (고치지 않고 보고)

1. **CI 템플릿이 그대로는 PostgreSQL을 검증하지 못한다.** `.github/workflows/check.yml` 끝의 주석 템플릿은 `DATABASE_URL`을 주고 `ruby bin/check.rb`를 실행한다. 그러나 `bin/check.rb`의 엔진 단계는 SQLite 파일 DB를 직접 만들고(`test/lab_schema.rb:3`) 엔진은 SQLite가 아니면 거절한다(`business_engine.rb:133`). 템플릿만 켜면 PostgreSQL 서비스가 떠 있어도 **SQLite 시험이 통과해 초록색이 된다**(오탐). 8절의 방식으로 막는다.
2. **ADR-DEV-005**는 12자리 상한이 "SQLite에만 적용"이라 했으나 `\d{1,12}`는 어댑터와 무관하게 엔진 전체에 있다(`business_engine.rb:121`, `documents.rb:119`, `receipt_document.rb:60`). Q10.
3. **`next_user_id`와 최초 관리자 확인이 SQLite 단일 쓰기자를 가정한다.** `user_admin.rb:144-148`은 `max(...)+1`로 번호를 정하고 `bootstrap.rb:25`는 `count(*)=0`을 확인한다. PostgreSQL에서 두 요청이 동시에 사용자를 만들면 같은 번호를 계산해 PK 위반이 나고, `user_admin.rb:26`이 **모든** `RecordNotUnique`를 `USER_EXISTS`로 바꾸므로 원인이 다른 실패가 같은 오류로 보인다. `bootstrap.rb:48`은 `uq_bootstrap` 덕에 올바른 결과를 낸다. 시험 PG-17이 확인한다. 고치는 일은 Q18(별도 승인).
4. **`count_evidence.rb:127`의 `max(?, approved_at)`**는 SQLite에서만 동작한다(S11). SQLite 통과가 PostgreSQL 소비 경로 통과를 뜻하지 않는다.
5. **`db/16_auth.sql:72`의 불리언 덧셈과 `:100`의 `IS NOT`**도 같다(S12·S13). DDL이므로 `db/*.sql`을 고치지 않고 PostgreSQL 번들에서 대응한다.
6. **1차 검토서 C-2의 줄 번호**(`business_engine.rb:110-111`)는 `BusinessEngine/be` 기준이고 2차(`:125`)도 옮겨졌다. 현재 실행 소스(`app/prj001`)는 `business_engine.rb:167`이다. 본문 판단(전역 직렬화, SQLite에서는 안 드러남)은 현재도 맞다.
7. **Wiki 동시성제어·트랜잭션** 페이지는 `status: study`이며 PostgreSQL 설계를 아직 담지 않는다. 이번 작업에서 요약을 추가한다.
8. **CLAUDE.md E4**는 "SQLite BUSY만" 재시도하도록 쓰여 있다. PostgreSQL에서는 정의가 바뀐다(6.3절 제안).
9. **P09-02 결과서**는 문서 경로의 같은 키 동시 경합을 시험하지 않았다고 적었다(`PRJ-001-P09-02-result.md` 95행). **AUTH-04 AT18**과 **P09-03 IN03-31**도 SQLite 한정이다. 세 항목 모두 P07 시험표(PG-07, PG-08, PG-09)로 넘긴다.

## 8. Rails app/wms와 CI 구성 제안

### 8.1 pg 어댑터와 DATABASE_URL (제안, 변경하지 않음)

|항목|제안|근거|
|---|---|---|
|gem|`pg`를 선택 그룹으로 추가: `group :postgresql, optional: true do gem "pg" end`. 로컬·CI에서 `BUNDLE_WITH=postgresql`일 때만 설치. SQLite 기본 시험과 `Gemfile.lock` 해시는 PostgreSQL 환경에서만 영향받는다. **Gemfile·lock을 바꾸는 것은 P07-A 승인 뒤**|현재 `app/wms/Gemfile:6,8`은 `rails 8.0.2`, `sqlite3 ~> 2.7`뿐|
|연결 설정|`config/database.yml`은 SQLite 항목을 그대로 두고, PostgreSQL 환경에서는 **`DATABASE_URL`(`postgres://...`)이 설정되면 그 값이 `database.yml`과 병합되며 환경 변수가 우선**한다(Rails 8 설정 가이드). 어댑터 이름은 URL 프로토콜로 정해진다[Rails 문서, 미실행]. 풀 크기·`variables`(`lock_timeout`, `statement_timeout`, `idle_in_transaction_session_timeout`)·`prepared_statements`는 PostgreSQL 전용 항목으로 추가한다|`config/database.yml:8-12`|
|엔진 쪽 연결|엔진은 호출자의 `ActiveRecord::Base.connection`을 쓴다(`business_engine.rb:131`). 엔진 시험 묶음은 SQLite 파일을 직접 만드는 `lab_schema.rb`를 쓰므로 PostgreSQL용 로더(DB 생성, `db_pg` DDL 적재, 시퀀스 초기화)가 새로 필요하다|`test/lab_schema.rb:3`|
|어댑터 허용|`UNSUPPORTED_LAB_DATABASE` 검사를 `["SQLite","PostgreSQL"]`로 넓히는 엔진 변경(P07-A, 승인 후)|`business_engine.rb:133`|
|오탐 방지|PostgreSQL 시험 묶음의 첫 시험이 `adapter_name=="PostgreSQL"`과 `server_version`(CI는 16)을 단언한다. 실패하면 다른 시험은 실행하지 않는다|7절 충돌 1|

### 8.2 CI 템플릿 활성화 방식 (제안, 활성화하지 않음)

1. 템플릿(`check.yml` 끝)의 `postgres:16` 서비스와 `DATABASE_URL`은 그대로 쓴다. 단 `run: ruby bin/check.rb`가 아니라 **PostgreSQL 시험 묶음만** 실행한다.
2. 완료 명령은 하나라는 규칙(CLAUDE.md "하네스 구성")을 지키려면 새 묶음은 `harness.yml`의 `suites`에 `pg_engine`, `pg_rails`, `pg_concurrency` 식으로 등록한다. 현재 `harness.yml`에는 "환경 변수가 없으면 건너뜀" 필드가 없다. 로컬(PostgreSQL 없음)에서 `ruby bin/check.rb`가 실패하지 않도록 **`enabled_if_env: DATABASE_URL` 같은 필드를 `bin/check.rb`에 추가**하는 하네스 변경이 필요하다. 이는 하네스 수정이라 별도 승인 항목이다(Q14). 대안은 `bin/check.rb --only pg_engine,...`로만 호출하고 등록은 하되 기본 목록에서 제외하는 방식.
3. 활성화 시점: P07-A에서 PostgreSQL 어댑터로 엔진 시험이 실제로 도는 것을 로컬에서 확인한 뒤, 같은 PR에서 CI 변경을 사용자가 승인한다. SQLite 작업(`bin/check.rb (SQLite)`)은 그대로 남긴다. 두 결과는 항상 따로 보고한다(ADR-DEV-002).
4. 시험용 DB 사용자는 슈퍼유저(컨테이너)다. 시험이 `pg_terminate_backend`, `ALTER DATABASE ... SET deadlock_timeout`, `session_replication_role`을 쓰기 때문이다. 운영 권한 모델이 아니다.

## 9. 스키마 위치 제안

기존 `app/prj001/db/*.sql`은 SQLite 연습장 DDL이며 고치지 않는다(CLAUDE.md, 승인 전 DDL 수정 금지). PostgreSQL용은 **별도 묶음**으로 둔다.

|안|위치|장단점|
|---|---|---|
|**A(추천)**|`app/prj001/db_pg/NN_*.sql` (`db/`와 같은 파일 번호·이름)|`db/` 밖이라 DDL 폴더 수정 확인 훅과 SQLite 시험의 감시 경로(`harness.yml` `app/prj001/db/`)를 건드리지 않는다. 파일 1:1 대응이라 드리프트 점검이 쉽다. 단 `db/` 변경 때 `db_pg/`를 같이 고쳐야 한다(드리프트 시험 필요)|
|B|`app/prj001/db/pg/*.sql`|한곳에 모이나 `db/` 하위라 훅·감시 경로가 반응하고 SQLite 로더가 하위 폴더를 읽는지 확인해야 한다|
|C|`app/pg/db/*.sql` 새 앱 폴더|분리가 명확하나 엔진·시험 경로와 멀어져 중복 관리|
|D|`db/*.sql`을 변환 스크립트로 자동 생성|드리프트가 없으나 `STRICT`·`GLOB`·표현식 인덱스의 번역 오류를 사람이 못 보고 지나칠 위험, 변환기 자체의 검증 필요. 기각 추천|

훅이 DDL 폴더를 판정하는 경로 규칙은 `.claude/settings.json`을 읽어 정확히 확인하지 못했다[미확인]. A안은 그 규칙과 무관하게 `db/` 밖이다.

**드리프트 방지**: PG-01은 SQLite 표·열·제약 목록과 PostgreSQL 번들의 같은 목록을 대조한다(열 순서 포함, S20). 새 ADR이나 DDL 변경이 `db/`에 들어오면 이 시험이 실패한다.

**번들 구성(제안)**: `00_extensions_and_sequences.sql`(시퀀스·세션 설정), `01~16`은 SQLite 파일과 같은 번호로 PostgreSQL 구문 번역, `90_checks.sql`(대조 질의). 트리거와 마이그레이션 도구는 쓰지 않는다. 명시 제약 이름은 6.2절. 새 영구 객체(시퀀스, 표현식 인덱스 괄호, 제약 이름, 타입 변경)는 "PostgreSQL 독립 스키마 준비"(ADR-DEV-002 2단계)에 포함되는 이식이지만 DDL 자체는 승인 전이므로 Q13~Q16에서 승인받는다.

## 10. 미확인

- PostgreSQL에서 실행한 것은 없다. 3~6절의 PostgreSQL 동작은 모두 가설이다.
- Rails 8.0.2 PostgreSQL 어댑터의 예외 번역 클래스, `pg` gem Windows 설치 가능 여부(미리 컴파일된 gem 제공 여부), `.claude` 훅의 DDL 경로 규칙은 확인하지 못했다.
- `12_ex007.sql` 뷰 정의와 `10_shipping.sql` 후반의 PostgreSQL 호환성은 줄 단위로 읽지 않았다(2절 말미).
- 시나리오 전체가 단일 전역 잠금 순서를 따르는지는 전수 확인하지 못했다(3절 관찰 3).
- `lock_timeout`이 "먼저 간 같은 키 삽입을 기다리는 대기"에도 적용되는지, `ORDER BY ... FOR UPDATE`의 순서 보장은 시험으로 확인한다.
- C-3(거래마다 이력 합산)의 PostgreSQL 비용, 현재고 500만·일 수불 100만의 실행계획, 쌍별 감사 인덱스(`auth_audit(warehouse_id, owner_id, audit_id)`)의 필요성은 P08에서 판단한다. P07은 실행계획을 기록만 한다(PG-18). **기존 실시간 검산(`verify`, `v_invariant_errors`)은 줄이지 않는다.**
- Docker 설치 여부와 PostgreSQL 설치본 준비 여부는 확인하지 않았다(psql만 확인하는 범위).

## 11. 사용자 질문

> 2026-12-18 사용자가 Q1~Q22를 추천안대로 승인했다. 결정 기록: [ADR-DEV-018](../30-decisions/ADR-DEV-018-P07-PostgreSQL.md). 이 문서는 독립 설계 검토 전이라 draft를 유지한다.

각 질문에 선택지와 추천안을 적는다. 추천안은 이 문서 본문이 전제한 값이다. 승인 전에는 구현하지 않는다.

### 11.1 이식 방식

|번호|질문|선택지|추천|
|---|---|---|---|
|Q1|PostgreSQL 버전|A 16(CI 템플릿과 동일). B 17. C 15(`NULLS NOT DISTINCT` 최소 버전)|**A**. CI와 로컬을 맞추고 이 설계는 15 이상 기능이 필요 없다|
|Q2|로컬 시험 환경|A Docker 컨테이너(`postgres:16`, 시험마다 새 DB). B Windows 설치본. C 둘 다 허용하되 CI와 같은 버전|**A**(Docker가 준비되어 있다면). 이 PC에는 psql이 없다. 시험은 슈퍼유저 권한이 필요하다(8.2절). 설치본은 환경을 오염시키고 CI와 달라지기 쉽다|
|Q3|격리 수준|A READ COMMITTED + 명시 행 잠금. B REPEATABLE READ. C SERIALIZABLE|**A**(5.1절). B·C는 40001 재시도 경로가 정상 경로가 되어 잠금 규약과 이중 장치|
|Q4|키 발급 방식|A 공용 시퀀스 `lab_seq`(1000부터) + 자동 PK 표만 IDENTITY, 번호 열 `bigint`. B 표별 IDENTITY로 전면 전환. C UUID|**A**. 번호 공간 한 개라는 엔진 성질과 `legacy_use?`·`OUTPUT_ID`를 유지하고 엔진 변경이 `uid` 한 곳이다. B는 엔진 흐름과 ID 충돌 검사를 다시 써야 한다. C는 ERD 변경|
|Q5|별도 DDL 묶음 위치|A `app/prj001/db_pg/`. B `app/prj001/db/pg/`. C `app/pg/db/`. D 자동 변환|**A**(9절)|
|Q6|업무일 잠금(C-2) 유지|A P07은 `FOR UPDATE` 유지(기준선), `FOR SHARE`는 병행 시험으로 비교 기록, 채택은 P08 측정 뒤. B P07에서 `FOR SHARE`로 변경. C 샤딩 제어 행(새 표)|**A**. 정합성 비교(EX-007, 경합)를 기준선과 분리하고 최적화는 실측 뒤에 한다. C는 Q15|
|Q7|P07과 P08의 경계|A P07 = 정합성·상호배제·복구(결정적·소량 자료, sleep 판정 없음). P08 = 처리량·지연·실행계획·대량(500만/100만). 실행계획은 P07에서 기록만. B P07에 소규모 CON-010(이력 10만) 포함|**A**. G2는 P07, G3는 P08 증적이다(개발 가이드). 성능 수치를 P07 통과 기준에 섞지 않는다|
|Q8|재시도·시간 제한 값|A 재시도 SQLSTATE `55P03, 40P01, 40001`+연결 끊김, 최대 3회, `lock_timeout` 5초, 지터 있는 대기. `57014`는 재시도 안 함. B `statement_timeout`도 재시도. C 횟수·값은 P08 뒤에 정함|**A**(6.1절). 값은 시작값이며 PG-04~12 결과로 조정한다|
|Q9|외부 응답 코드|A 503 `BUSY` 하나로 유지, SQLSTATE는 내부 로그에만. B `LOCK_TIMEOUT`·`DEADLOCK` 등으로 분리|**A**. 기존 API 계약(P09-01~03)을 바꾸지 않는다|
|Q10|수량 정수 자릿수(ADR-DEV-005 "다시 정한다")|A P07은 12자리 유지(같은 입력으로 SQLite와 대조). B 15자리(`numeric(18,3)` 한계)로 확대|**A**. 대조 조건을 같게 두고 확대는 후속 ADR|
|Q11|C-3 검산 비용이 시험 규모를 막을 때|A 시험 규모를 줄이고 검산은 그대로 둔다. B 별도 ADR로 대안(예: 체크포인트)을 평가|**A**. 기존 실시간 검산은 줄이지 않는다. B는 P08 실측 뒤 근거와 함께 질문으로 다시 올린다|
|Q12|시각 열 타입(`datetime`)|A `timestamptz`(UTC). B UTC `timestamp(3)`. C 현행 의미 유지(`timestamp`)|**A**. 세션 시간대에 덜 민감하다. 비교하는 질의(`12_ex007.sql:23`)는 PG-01이 확인|

### 11.2 별도 승인 필요(영구 테이블·컬럼·인덱스·제약·코드 변경). 구현하지 않고 질문으로만 남긴다

|번호|질문|선택지|추천|
|---|---|---|---|
|Q13|PostgreSQL DDL 번들 전체(시퀀스, `bigint`/`numeric` 타입, 괄호 표현식 인덱스, **명시 제약 이름**)|A 승인하고 `db_pg/`에 작성. B 번호별로 나누어 승인|**A**. ADR-DEV-002 2단계 "독립 스키마 준비"의 구현이다. 의미 변경 없이 번역만 하며 PG-01·PG-03이 대조한다|
|Q14|하네스 확장: `harness.yml`에 환경 변수 조건 필드, `bin/check.rb`가 읽음. CI 활성화|A 승인. B `--only`만 쓰고 필드 없음|**A**. 로컬에서 `ruby bin/check.rb`가 PostgreSQL 없이도 통과해야 하고(완료 명령은 하나) CI는 오탐 없이 PostgreSQL 묶음을 돌려야 한다|
|Q15|업무일 샤딩 제어 행(BE-007 후보 B, **새 표**)|A P08 측정 뒤 별도 판단. B 지금 승인|**A**. 기준선과 `FOR SHARE` 안으로 병목이 확인되기 전에는 새 표를 만들지 않는다|
|Q16|`effective_date` 제약 `trunc(...)` 대체(`date` 타입으로 보장), 기타 CHECK 번역|A 승인. B 제약을 PostgreSQL에서도 문자 그대로 유지할 방법을 찾음(불가)|**A**. 같은 보장을 타입이 한다. 의미 동치를 PG-03이 확인|
|Q17|`NULLS NOT DISTINCT`로 `p03_no_lot`·`uk_event_hold_type` 대체|A 대체하지 않음(현행 부분 인덱스 유지). B 대체|**A**. ADR-DEV-004 승인 3개를 바꾸지 않는다|
|Q18|`user_id` 발급 시퀀스(또는 잠금)와 `user_admin.rb:26`의 유일 위반 분류 정정, 최초 관리자 확인의 잠금|A 별도 승인으로 구현. B 현행 유지하고 한계 문서화|**A**. PostgreSQL에서 동시 계정 생성이 틀린 오류로 보인다(7절 충돌 3). 서비스·DDL 변경이므로 이번에는 구현하지 않는다|
|Q19|승인자 권한 재확인(`execution_policy.rb:89`)에 `FOR SHARE`를 추가해 회수 UPDATE(`user_admin.rb:154-156`)를 소비 커밋까지 대기시킬지(AT18)|A 현행(재확인 시점에 유효하면 소비 허용). B `FOR SHARE` 추가|**B**. "회수 후 구 권한 소비 0"(AT18 기대)을 커밋 순서까지 보장한다. 단 서비스 변경이라 승인 전에는 PG-08이 두 결과를 모두 **관측만** 한다|
|Q20|원장·감사 불변성을 DB 권한(`REVOKE UPDATE, DELETE`)으로 강제(ADR-DEV-004 "남은 책임")|A P07 범위 밖, P07 결과 뒤 ADR. B P07에 포함|**A**. 트리거 없이 가능하나 롤 설계가 AUTH-05(인증기관)와 겹친다|
|Q21|쌍별 감사 인덱스 `auth_audit(warehouse_id, owner_id, audit_id)`(P09-03 조회가 전체를 훑음, P08 미결)|A P07은 실행계획 기록만, 인덱스 판단은 P08. B 지금 승인|**A**. 대량 자료 없이는 효과를 판정할 수 없다. DDL 변경이다|
|Q22|P09-02 L2(도착 문서번호 유일키에 화주 포함)|A 이번 범위 밖. B 이식 DDL에서 함께 변경|**A**. 이식 중 의미 변경을 섞지 않는다|
