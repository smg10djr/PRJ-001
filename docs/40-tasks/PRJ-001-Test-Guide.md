---
project: PRJ-001
id: TEST-GUIDE
status: draft
date: 2026-12-18
baseline: e539e04
database: SQLite 실행 방법 + PostgreSQL 단일 세션(결과서 기준)
---
# 시험 실행 가이드 (반입 → 반출)

[개발 가이드](../00-Development-Guide.md) · [P07 시험 계획](PRJ-001-P07-tests.md) · [P07 작업서](PRJ-001-P07.md) · [Wiki 시험방법](../wiki/프로젝트관리/테스트방법.md)

반입부터 반출까지 흐름을 어떤 명령으로 확인하는지 정리한다. 새 시험을 만들지 않고 기존 시험의 실행법만 적는다. 실행한 결과가 아니라 방법이며, 아래 수치는 2026-12-18 기준 `bin/check.rb` 결과를 읽은 것이다.

## 1. 한 번에 확인 (SQLite)

`app/prj001`에서 실행한다. Windows에서는 `check.cmd`도 쓸 수 있다.

| 목적 | 명령 | 시간 |
|---|---|---|
| 흐름 전체(EX-007 20단계)와 원장·잔액 불변식 | `ruby bin/check.rb --only ex007,invariants` | 약 3~5초 |
| 완료 기준(10단계 전부) | `ruby bin/check.rb` | 약 2분 |
| 단계 목록 | `ruby bin/check.rb --list` | 즉시 |

EX-007 20단계는 예정·도착·검수 → 반입확정 → 분할 적치 → 예약 → 할당 → 피킹 → 검수 → 반출확정 → 보류·해제 순서이며, 기대값은 28표 78행, 최종 보유·가용 10건, 사건 11건, 원장 14행이다. `invariants`는 매 단계 뒤에 원장 합 = 현재량, 확보 이력, 가용량, 오류 뷰 0행을 확인한다. 이 기준값을 바꾸어 통과시키지 않는다(CLAUDE.md).

`check.rb` 10단계: ex007, invariants, a7, precision, reservation, daily, recheck, p06, rails, auth (정의는 [harness.yml](../../harness.yml)).

## 2. 단계별 확인 (SQLite)

`app/prj001`에서 `ruby -Eutf-8:utf-8 -rbundler/setup test/<파일> --seed 1234` 형식으로 실행한다. `<파일>`에는 `test/` 안의 시험 파일명 **하나**를 넣는다. 쉼표나 공백으로 여러 파일을 이으면 뒤 파일은 오류 없이 무시되므로 파일마다 따로 실행한다.

| 구간 | 시험 파일 (파일당 한 번 실행) | 기대 결과(2026-12-18 실행) |
|---|---|---|
| 반입 문서(수령·예정·도착·검수) | `receipt_document_test.rb` | 6건 98단언, 실패 0 |
| 반입 문서(예정·도착·검수·반송 등) | `documents_test.rb` | 37건 214단언, 실패 0 |
| 피킹 | `picking_test.rb` | 47건 292단언, 실패 0 |
| 반출확정 | `shipping_test.rb` | 58건 390단언, 실패 0 |
| 예약·일마감·정책 회귀 | `ruby bin/check.rb --only reservation,daily,recheck` | 7건·9건·7건 |
| 통합 시나리오·경합·되돌림 | `ruby bin/check.rb --only p06` | 16건 404단언 |

예시: `ruby -Eutf-8:utf-8 -rbundler/setup test/shipping_test.rb --seed 1234`. 이 밖의 `test/*_test.rb`도 같은 형식이다. `oracle_*.rb`, `*_lab.rb`, `full_setup.rb` 등은 시험이 아니라 보조 자료이므로 넣지 않는다.

조회 질의로 눈으로 볼 때는 `db/05_check.sql`, `09_pick_check.sql`, `11_ship_check.sql`, `13_full_check.sql`을 쓴다. DDL 파일은 고치지 않는다.

## 3. HTTP(Rails) 확인

`app/wms`에서 `ruby bin/rails test`(222건, 6195단언)를 실행한다. 이 시험은 E2에 따라 transactional tests를 끈 SQLite 시험이다. HTTP API는 반입 쪽(수령·예정·도착·검수·반송)과 실사 증빙까지만 있다. **반출 HTTP API는 아직 없으므로** 반출은 엔진 시험(2절)으로만 확인한다.

## 4. PostgreSQL (P07-A 병합 후, 단일 세션만)

P07-A([결과서](../50-results/PRJ-001-P07-A-result.md))로 엔진·Rails가 PostgreSQL 16에서 시작하고 EX-007 입력의 반입→반출을 처리한다. 실행하려면 PostgreSQL 16 슈퍼유저 접속, `app/wms`의 `BUNDLE_WITH=postgresql bundle install`(pg gem)이 필요하다.

```
# app/prj001
DATABASE_URL=postgres://<user>@<host>:<port>/<관리용 DB> ruby bin/check.rb
```

`DATABASE_URL`이 없으면 `pg_engine`, `pg_rails` 단계는 SKIP되고 SQLite 10단계만 돈다(12단계가 되면 PostgreSQL 포함). 시험마다 새 DB를 템플릿 복제로 만들고 지운다. P07-A 결과서 기준 12단계 PASS(pg_engine 12건 179단언, pg_rails 5건 43단언)였다. P07-B([결과서](../50-results/PRJ-001-P07-B-result.md))에서 PG-01·PG-02가 더해져 pg_engine은 21건 421단언이 됐고, P07-C([결과서](../50-results/PRJ-001-P07-C-result.md), 브랜치 p07-c)의 두 세션 시험으로 pg_engine 42건 626단언, pg_rails 16건 129단언이 됐다(PR 32 병합). P07-D([결과서](../50-results/PRJ-001-P07-D-result.md), 브랜치 p07-d)의 연결 끊김 복구 시험으로 pg_engine 46건 675단언, pg_rails 20건 170단언, SQLite rails 225건이 된다(클라우드 PostgreSQL 16 실행, 이 PC의 19에서는 P07-C까지 실행했고 P07-D는 아직 실행하지 않음, 아래 실행 기록). PostgreSQL 묶음만 돌릴 때는 `ruby bin/check.rb --only pg_engine,pg_rails`이며, 이때 `DATABASE_URL`이 없으면 SKIP이 아니라 FAIL이다. GitHub CI도 PR마다 `bin/check.rb (SQLite)`와 `bin/check.rb (PostgreSQL 16)`을 따로 돌린다.

아직 판정하지 않은 것: 처리량·마감 기아(P08), 서버 강제 종료·WAL 복구(운영 준비). EX-007 28표 78행 PostgreSQL 대조와 CI PostgreSQL 작업은 P07-B, 두 세션 경합·교착·마감 대기는 P07-C, 연결 끊김 복구(PG-13)는 P07-D에서 했다. 계획은 [P07 시험 계획](PRJ-001-P07-tests.md) PG-01~21, 순서는 [작업서](PRJ-001-P07.md)에 있다.

### 4.1 로컬 실행 방법과 기록 (Windows, PostgreSQL 19)

- 서버: PostgreSQL 19(포트 5433)를 설치해 사용했다. 같은 PC에 18(포트 5432)이 함께 있으면 `localhost:5432`는 18에 붙으므로 **포트를 반드시 확인**한다. 시험은 16 이상이면 어댑터 검사(PG-15)를 통과한다.
- `pg` gem: **`app/wms`** 에서 `$env:BUNDLE_WITH="postgresql"; bundle install`. `app/prj001`에서 실행하면 pg가 설치되지 않는다.
- 접속 주소: `postgres://postgres:<비밀번호>@localhost:5433/postgres`. `<`, `>`는 자리표시이므로 쓰지 않고, `!` 같은 기호는 `%21`처럼 인코딩해야 한다. 비밀번호가 문서·대화·명령 기록에 남지 않게 아래처럼 입력한다(프롬프트 문구에 비밀번호를 쓰지 않는다).

```powershell
# app/prj001
$pw = Read-Host "postgres 비밀번호" -AsSecureString
$plain = [System.Net.NetworkCredential]::new("", $pw).Password
$env:DATABASE_URL = "postgres://postgres:$([uri]::EscapeDataString($plain))@localhost:5433/postgres"
ruby bin/check.rb --only pg_engine,pg_rails
```

- **매번 입력하지 않으려면 `pgpass.conf`** (권장). PostgreSQL 표준 비밀번호 파일로 `psql`과 Ruby `pg`가 모두 읽는다. 위치는 `%APPDATA%\postgresql\pgpass.conf`이며 저장소 밖이라 Git에 올라가지 않는다. 한 줄 형식은 `호스트:포트:DB:사용자:비밀번호`(`*`는 전체)이고, `localhost`와 `127.0.0.1`을 각각 적는다. 이 파일은 비밀번호가 평문이므로 로컬 개발 PC에서만 쓴다. **파일이 이미 있으면 먼저 내용을 확인하고 덮어쓰지 말고 줄을 추가한다.** 만든 뒤에는 URL에 비밀번호를 넣지 않는다.

```powershell
$f = "$env:APPDATA\postgresql\pgpass.conf"
New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
if (Test-Path $f) { "이미 있음: 내용을 확인하고 줄을 추가하세요" } else {
  Set-Content -Path $f -Encoding ascii -Value @("localhost:5433:*:postgres:<비밀번호>", "127.0.0.1:5433:*:postgres:<비밀번호>") }
$env:DATABASE_URL = "postgres://postgres@localhost:5433/postgres"
```

- **URL에 비밀번호가 있으면 `pgpass.conf`보다 URL이 우선한다.** 같은 PowerShell 창에 틀린 비밀번호가 든 `DATABASE_URL`이 남아 있으면 `pgpass.conf`를 만들어도 계속 실패하므로 위 마지막 줄처럼 비밀번호 없는 값으로 덮어쓴다. 설정한 URL은 `$env:DATABASE_URL -replace ':[^:@/]*@', ':***@'`로 비밀번호를 가린 채 확인한다. `PGPASSWORD`가 남아 있어도 같은 문제가 생긴다(`Remove-Item Env:PGPASSWORD`). `DATABASE_URL`을 사용자 환경변수로 영구 설정하는 것은 권하지 않는다(`app/wms`의 SQLite Rails 시험이 PostgreSQL로 붙을 수 있다).
- 비밀번호가 틀리면 Ruby `pg`는 인증 실패 대신 "server closed the connection unexpectedly"로 보일 수 있다(서버 메시지 언어 때문으로 추정, 미확인). 이 문구가 나오면 비밀번호부터 확인한다.
- 시험 뒤 임시 DB가 남지 않았는지는 `psql -h localhost -p 5433 -U postgres -c "select datname from pg_database order by 1"`로 본다(정상이면 postgres, template0, template1만).

실행 기록(2026-12-18, 이 PC, PostgreSQL 19.0 포트 5433, pg gem 1.7.1, Ruby 3.4.8, 모두 `ruby bin/check.rb --only pg_engine,pg_rails`): ① P07-B 병합 전 코드: pg_engine 12건 179단언, pg_rails 5건 43단언 통과, 시험 뒤 임시 DB 0개(P07-A 결과서 16.15 값과 같음). ② **P07-B 병합 뒤 main**: pg_engine 21건 421단언, pg_rails 5건 43단언, 실패·오류·건너뜀 0(기대값과 같고, PG-01·PG-02가 PostgreSQL 19에서 통과). ②의 임시 DB 잔여는 확인하지 않았다. ③ **P07-C 병합 뒤 main**(`pgpass.conf`로 비밀번호 없는 URL 사용): pg_engine 42건 626단언, pg_rails 16건 129단언, 실패·오류·건너뜀 0(시험 뒤 시험용 DB 잔여 없음, 수동 확인용 `prj001_manual`만 남음). 마지막 줄 문구상 연결 끊김 복구(PG-13)와 처리량(P08)은 판정하지 않았다.

### 4.2 데이터를 직접 보고 싶을 때 (수동 확인용 DB)

시험은 DB를 만들어 데이터를 넣고 검사한 뒤 지우므로 끝난 뒤에는 볼 수 없다. EX-007 20단계를 넣은 DB를 남겨 직접 조회하려면 [app/labs/pg_manual/load_ex007.rb](../../app/labs/pg_manual/load_ex007.rb)를 쓴다. 시험이 아니며 시험 코드·DDL·엔진은 바꾸지 않고, 시험이 쓰는 적재·EX-007 실행 코드를 그대로 재사용한다. 만드는 DB 이름은 `prj001_manual`로 시작해야 하고 다른 이름의 DB는 만들거나 지우지 않는다.

```powershell
# app/prj001 (4.1의 DATABASE_URL 설정 뒤)
$env:BUNDLE_GEMFILE="../wms/Gemfile"; $env:BUNDLE_WITH="postgresql"
ruby -Eutf-8:utf-8 -rbundler/setup ../labs/pg_manual/load_ex007.rb              # prj001_manual 생성, STEP 01~20
ruby -Eutf-8:utf-8 -rbundler/setup ../labs/pg_manual/load_ex007.rb --steps 5    # 중간 단계까지만(이미 있으면 --recreate 함께)
ruby -Eutf-8:utf-8 -rbundler/setup ../labs/pg_manual/load_ex007.rb --drop       # 다 보고 나면 삭제
```

성공하면 `사건 11, 원장 14, 오류 뷰 합계 0`과 `표 28개 / 행 78`이 출력된다(20단계 기준). 같은 이름의 DB가 있으면 만들지 않고 멈춘다(`--recreate`로 지우고 다시 만들기).

접속해서 보는 방법(psql 또는 pgAdmin, DB 이름 `prj001_manual`):

```powershell
$env:PGCLIENTENCODING="UTF8"   # 한글 출력이 깨지면
& "C:\Program Files\PostgreSQL\19\bin\psql.exe" -h localhost -p 5433 -U postgres -d prj001_manual
```

```sql
SELECT event_id, event_type, effective_date FROM work_event ORDER BY event_id;      -- 사건 11건
SELECT event_id, leg_no, slice_id, commitment_id, on_hand_delta, commitment_delta
  FROM stock_ledger ORDER BY event_id, leg_no;                                      -- 원장 14행
SELECT slice_id, product_id, location_id, stock_status, on_hand_qty, allocated_qty
  FROM stock_slice ORDER BY slice_id;                                               -- 현재량
SELECT * FROM v_availability;                                                       -- 가용량(최종 10)
SELECT count(*) FROM v_invariant_errors;                                            -- 0이어야 정상
```

20단계 결과: 사건 유형은 RECEIPT → PUTAWAY ×2 → RESERVE → ALLOCATE → PICK → SHIP → HOLD → PICK → SHIP → RELEASE_HOLD 순이고, 최종 보유·가용 10이다. 데이터베이스에는 표가 36개(EX-007 문서의 28개 업무 표 외에 실습·권한 표 포함)가 있으므로 전체 표 개수는 28이 아닐 수 있다.

검증: 2026-12-18 PostgreSQL 19.0 임시 서버(별도 포트, 시험 뒤 삭제)에서 위 명령과 조회를 실행했다(기본 20단계 사건 11·원장 14·28표 78행·오류 뷰 0, `--steps 5`, 이미 있을 때 중단, `prj001_manual` 아닌 이름 거부, `--drop` 확인). 같은 날 이 PC의 PostgreSQL 19(포트 5433)에서도 실행해 사건 11·원장 14·28표 78행·오류 뷰 0, 사건 유형 순서와 최종 가용 10을 확인했다. 이 DB는 확인용으로 남겨 두었으며 다 본 뒤 `--drop`으로 지운다.

### 4.3 엔진이 실행한 SQL 보기 (`--log-sql`)

엔진 구조를 보려면 단계마다 어떤 SQL이 어떤 순서로 나가는지 보는 것이 가장 빠르다. 4.2 스크립트에 `--log-sql`을 주면 그 DB를 만드는 동안 실행된 SQL을 파일로 남긴다(이미 있는 DB는 `--recreate`와 함께).

```powershell
ruby -Eutf-8:utf-8 -rbundler/setup ../labs/pg_manual/load_ex007.rb --recreate --log-sql
ruby -Eutf-8:utf-8 -rbundler/setup ../labs/pg_manual/load_ex007.rb --recreate --steps 4 --log-sql C:\temp\sql.log   # 파일 지정
```

- 기본 파일: `app/labs/pg_manual/out/ex007_sql_<DB>.log`(`out/`은 Git에서 제외된다).
- 형식: `-- STEP n` 머리글 아래에 `[소요 ms] SQL`이 한 줄씩, 바인드 값은 다음 줄 `--   바인드: [...]`. 스키마 조회와 `SHOW`는 뺀다. STEP 0은 준비 단계의 검산 조회다.
- 출력 끝에 단계별 SQL 수가 나온다(20단계 기준 STEP 13이 99개로 가장 많다).
- 읽는 요령: 엔진 한 번 호출은 `BEGIN` → `command_receipt` 조회·INSERT → `be_period ... FOR UPDATE` → 대상 행 잠금(`stock_avail_ctrl`, `stock_slice` 등) → 검증 조회 → `work_event`·업무 표·`stock_ledger` INSERT → `UPDATE stock_slice` → 검산(합계 조회) → `UPDATE command_receipt SET result_data` → `COMMIT` 순이다. STEP 4(반입확정)에서 확인했다. 이 순서는 [동시성제어](../wiki/아키텍처/동시성제어.md)의 잠금 순서와 같이 읽는다.
- 서버 쪽 로그로 보려면 DB만 지정해 켠다: `ALTER DATABASE prj001_manual SET log_statement='all'`(끄기: `RESET log_statement`). 로그는 `C:\Program Files\PostgreSQL\19\data\log\`에 쌓이고 한국어 서버에서는 `명령 구문:`으로 표시된다. 어느 단계의 SQL인지는 구분되지 않아 구조 파악에는 `--log-sql`이 낫다.
- 검증: 2026-12-18 임시 PostgreSQL 19 서버에서 기본 파일, `--steps 3`과 경로 지정, 로그 없이 실행(회귀), `--drop`을 확인했다(20단계 SQL 22·39·47·…·92개, 사건 11·원장 14·28표 78행·오류 뷰 0). 사용자 PC의 5433 서버에서는 아직 실행하지 않았다.

## 5. 결과를 읽는 규칙

- SQLite 통과는 PostgreSQL 잠금·동시성·성능의 통과가 아니다([ADR-DEV-002](../30-decisions/ADR-DEV-002-SQLite-PostgreSQL.md)).
- 실패하면 변경을 멈추고 오류와 경로를 보고한다. 기대값·허용 오차·검증 조건을 완화하지 않는다.
- 실행하지 않은 항목은 결과서에 "미검증"으로 적는다.
- `bin/a7.rb`, `bin/crosswalk.rb`는 `results/`를 덮어쓰므로 시험 용도로 돌리지 않는다.
