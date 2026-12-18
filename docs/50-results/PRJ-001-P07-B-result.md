---
id: PRJ-001-P07-B-result
status: draft
date: 2026-12-18
database: SQLite + PostgreSQL 16 (단일 세션)
---
# P07-B PostgreSQL EX-007 대조 결과 (+ P07-A 검토 Low 4건, PostgreSQL CI)

[작업서](../40-tasks/PRJ-001-P07.md) · [시험 계획](../40-tasks/PRJ-001-P07-tests.md) · [P07-A 결과](PRJ-001-P07-A-result.md) · [ADR-DEV-018](../30-decisions/ADR-DEV-018-P07-PostgreSQL.md) · [ADR-DEV-005](../30-decisions/ADR-DEV-005-Quantity-Rounding.md) · [지시 기록](../40-tasks/PRJ-001-P07-B-prompt.md) · 브랜치 `p07-b` (main에 병합하지 않음)

## 1. 요약

같은 EX-007 입력(STEP 01~20)을 PostgreSQL 16과 SQLite에서 실행해 **28표 78행, 단계별 요약, 엔진 응답이 업무 식별자 기준으로 모두 같다**(PG-01). 소수 3자리·12자리 정수 재현, 13자리·소수 4자리·음수 거절, 0.001 차이 탐지도 PostgreSQL에서 SQLite와 같다(PG-02). P07-A 독립 검토 Low 4건(L1~L4)을 처리했고, PostgreSQL CI 작업을 P07-D에서 앞당겨 켰다. 첫 CI 실행에서 SQLite 작업과 PostgreSQL 16 작업이 둘 다 통과했다.

불일치는 0건이었다. 기대값·검산 조건은 바꾸지 않았다.

**판정하지 않은 것**: 다중 세션 경합·교착·마감 대기(P07-C), 연결 끊김 복구(PG-13, P07-D), 처리량(P08), Windows에서의 pg gem 실행. PostgreSQL 결과는 단일 세션 기능 확인이다.

|항목|값|
|---|---|
|기준 SHA|main `e539e04`(PR 26, P07-A 병합)|
|구현 SHA|`2ae164e`(코드·시험·CI). 이 결과서와 문서는 그 뒤 커밋|
|환경|Linux 클라우드 컨테이너, Ruby 3.3.6, Active Record 8.0.2, sqlite3 gem 2.10.2(SQLite 3.54.1), pg gem 1.7.1, PostgreSQL 16.15. CI는 GitHub Actions `postgres:16` 서비스|

## 2. 변경 파일

- 신규 시험: `app/prj001/test_pg/pg01_ex007_test.rb`(PG-01), `pg02_precision_test.rb`(PG-02, L3 관측 포함).
- 시험 보강: `test_pg/pg03_schema_test.rb`(L4 `test_04_sqlite_minimum_version_guard`), `test_pg/pg15_adapter_check.rb`(엔진 허용 판정을 `lab_database?`로).
- 엔진(L4): `lib/business_engine.rb`(`SQLITE_MIN_VERSION = "3.39.0"`, `BusinessEngine.lab_database?`), `lib/documents.rb`·`lib/receipt_document.rb`(같은 판정 사용, 1줄씩).
- 하네스(L1·L2): `app/prj001/bin/check.rb`(완료 문구, `--only`로 지정한 PostgreSQL 묶음이 환경 변수 없으면 FAIL).
- CI(L2, 앞당김): `.github/workflows/check.yml`에 작업 `bin/check.rb (PostgreSQL 16)` 추가. 기존 주석 템플릿은 실제 작업으로 바뀌어 지웠다.
- 바꾸지 않음: `app/prj001/db/*.sql`, `db_pg/*.sql`, 기존 시험과 기대값, 승인 YAML·해시, 트리거(0), 마이그레이션, `harness.yml`, `tools/inbound.py` 입력, 실시간 검산.

## 3. 실행한 명령과 결과

|명령(app/prj001)|결과|
|---|---|
|`ruby bin/check.rb` (`DATABASE_URL` 없음)|**CHECK PASS (10 steps, skipped: pg_engine, pg_rails)**. a7 150건 2139단언, precision 5, reservation 7, daily 9, recheck 7, p06 16, rails 222건 6195단언, auth 13, EX-007 28표 78행·불변식 PASS. P07-A와 같은 수|
|`DATABASE_URL=... ruby bin/check.rb`|**CHECK PASS (12 steps)**. SQLite 10단계 같은 수 + **pg_engine 21건 421단언**(P07-A 12건 179단언에서 PG-01 1건, PG-02 7건, PG-03 1건 추가) + pg_rails 5건 43단언|
|`DATABASE_URL=... ruby bin/check.rb --only pg_engine,pg_rails`|PASS. 끝 줄 "PostgreSQL suites (pg_engine, pg_rails) passed. ... SQLite steps did not run."(L1)|
|`ruby bin/check.rb --only pg_engine` (`DATABASE_URL` 없음)|**FAIL** "DATABASE_URL not set but --only asked for pg_engine", 종료코드 1(L2 오탐 방지)|
|`ruby bin/check.rb --fast`|PASS|
|`test_pg/run.rb --seed` 5개 값|5회 모두 21건 421단언 통과, 잠금 호출 지점 42/42|
|`python3 tools/inbound.py check`|PASS 11 sources / 8 entities|
|GitHub Actions(PR 28, `2ae164e`)|`bin/check.rb (SQLite)` success, `bin/check.rb (PostgreSQL 16)` success|

## 4. 시험별 기대값과 실제값 (PostgreSQL)

|시험|기대값(시험 계획)|실제값|판정|
|---|---|---|---|
|PG-01 문서 대조|EX-007 V2.3 문서 28표 78행(`Reconcile#compare_tables`), 단계별 19값 요약(`compare_step`, 오류 뷰 4개와 `14_event_checks` 0행 포함)|20단계 모두 일치, 28표 78행|통과|
|PG-01 최종값|보유·가용 10, 사건 11, 원장 14, 오류 뷰 0, `05/09/11/13/14` 점검 SQL 실행, `14_event_checks` 위반 0|일치|통과|
|PG-01 SQLite 대조|같은 입력의 SQLite(메모리 DB, 같은 `db/*.sql`) 결과와 정규화 표·단계 요약·엔진 응답이 업무 키 기준으로 같음. 시퀀스 번호는 비교하지 않음|세 값 모두 같음|통과|
|PG-01 드리프트|표·열·열 순서·인덱스 대응|PG-03 drift 시험(P07-A)으로 계속 확인, 통과|통과|
|PG-02 소수 3자리 재현|EX-007 수량을 ÷1000, ×0.037, 12자리 정수+소수로 바꿔 20단계 실행. 매 단계 오류 0, 최종 구획·반출·가용·사건·원장 값이 변환값과 같음|3가지 모두 일치|통과|
|PG-02 0.001 탐지|구획 보유에 0.001을 더하면 `R1_LEDGER` 탐지|탐지|통과|
|PG-02 엔진 거절|`1000000000000`(13자리), `0.0005`, `0.0004`(4자리), `-1`은 `PRECISION`/`QTY`/`LINE_FIELDS`로 거절, 모든 표 불변. 반입확정 `1000000000000.001`은 `PRECISION`, 불변|일치|통과|
|PG-02 numeric 직접 저장(엔진 밖)|소수 4자리는 반올림, 16자리 정수는 22003(관측 기록)|`0.0005`→`0.001`(0에서 먼 쪽 반올림), `0.0004`→`0`, 15자리 `999999999999999.999` 저장, `1000000000000000`→`RangeError` SQLSTATE 22003|관측 기록|
|L3 날짜 시각|엔진은 `YYYY-MM-DD`만 받음|`"2026-12-15 10:00:00"`, `"2026-12-15T10:00:00Z"`, `"2026-12-15 "` 모두 `DATE` 거절, 표 불변. 엔진 밖 직접 INSERT `'2026-12-15 10:00:00'`은 오류 없이 `2026-12-15`로 저장(관측)|통과 + 관측 기록|
|L4 SQLite 버전|`lab_database?`가 3.39 미만 SQLite와 허용 목록 밖 어댑터를 거절(세 진입점은 이 판정이 거짓이면 `UNSUPPORTED_LAB_DATABASE`)|버전 `3.38.5` 가짜 연결·Mysql2 거절, `3.39.0`·현재 SQLite 3.54.1·PostgreSQL 허용|통과|

## 5. Low 4건 처리

|번호|검토 내용|처리|
|---|---|---|
|L1|`--only pg_engine,pg_rails`만 돌려도 "SQLite steps ... passed"로 나옴|끝 줄을 실제로 돈 묶음 이름으로 만든다. SQLite 단계가 하나도 안 돌면 "SQLite steps did not run."을 붙인다|
|L2|CI에 PostgreSQL이 없어 PR 초록 체크가 PostgreSQL 검증이 아님|CI에 `postgres:16` 서비스 작업을 추가(지시대로 P07-D에서 앞당김). `--only pg_engine,pg_rails`로 실행하고, 환경 변수가 빠지면 SKIP이 아니라 FAIL이 되게 했다. 어댑터·버전 단언은 PG-15가 묶음 첫 단계에서 한다|
|L3|PostgreSQL `date`가 시각을 조용히 잘라 받음(SQLite는 `trunc` CHECK로 거절)|코드·DDL은 바꾸지 않았다. 엔진 입력 경로는 `DATE`로 거절함을 시험으로 고정했고, 엔진 밖 직접 SQL이 잘라 저장하는 동작은 관측값으로 기록했다. CHECK를 되살리는 것은 영구 제약 변경이라 ADR-DEV-018 Q16(CHECK 제거, date 형으로 대체)의 재결정이 필요하다. 미결사항에 남긴다|
|L4|`IS NOT DISTINCT FROM`에 필요한 SQLite 3.39 이상 확인 없음|엔진 허용 판정을 `BusinessEngine.lab_database?` 하나로 모으고 SQLite는 3.39.0 이상만 허용한다. 세 진입점(엔진·문서·다건 반입)이 같은 판정을 쓴다|

## 6. 작업서와 달라진 점

|번호|내용|이유|
|---|---|---|
|B1|작업서 P07-B 허용 파일은 `test_pg/*`와 결과서뿐인데, `business_engine.rb`·`documents.rb`·`receipt_document.rb`(L4), `bin/check.rb`(L1), `.github/workflows/check.yml`(L2)을 고쳤다|사용자가 "추천대로"로 Low 4건 처리와 PostgreSQL CI 앞당김을 함께 지시했다([지시 기록](../40-tasks/PRJ-001-P07-B-prompt.md)). 엔진 변경은 허용 판정 1곳 추가와 호출 2줄이다|
|B2|CI 활성화는 작업서상 P07-D 범위다|위 지시. P07-D에는 PG-13 복구 시험과 복구 후 PG-01 재실행이 남는다|
|B3|PG-01의 SQLite 기준은 커밋된 결과 파일이 아니라 같은 시험 안에서 메모리 SQLite로 다시 실행한 값이다|`bin/a7.rb`는 커밋된 `results/`를 덮어쓰므로 쓰지 않는다. 같은 `FullLab`과 같은 `db/*.sql`을 써서 비교 대상이 같다|

## 7. 미검증·남은 일

- P07-C: PG-04~PG-14(두 세션 순서 제어는 정책 `record_success!` 훅, FOR SHARE 스위치는 착수 때 허용 파일 확인), Q18 `next_user_id` 경합.
- P07-D: PG-13 연결 끊김·응답 유실 복구, 복구 뒤 PG-01 재실행.
- L3 CHECK 재도입 여부(Q16 재결정 필요, 현재는 관측만).
- Windows 로컬의 pg gem·PostgreSQL 실행은 확인하지 않았다(클라우드와 CI만).

## 8. Wiki

[운영지침](../wiki/운영지침.md)·[지식 지도](../wiki/index.md)를 읽고 적용했다. 갱신: [개발현황](../wiki/프로젝트관리/개발현황.md), [시험 방법](../wiki/프로젝트관리/테스트방법.md)과 [시험 실행 가이드](../40-tasks/PRJ-001-Test-Guide.md)(main 병합 후 PostgreSQL 절 보정), [동시성제어](../wiki/아키텍처/동시성제어.md), [로드맵](../wiki/프로젝트관리/로드맵.md), [미결사항](../wiki/프로젝트관리/미결사항.md), [log](../wiki/log.md).
