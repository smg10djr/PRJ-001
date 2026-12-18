---
project: PRJ-001
id: SV-05-PROMPT
status: ready
date: 2026-12-19
---
# SV-05 PostgreSQL 검증 구조 측정과 감축 판단 · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-19 02:52 KST. SV-03(PR 45, 876b3c3)과 ADR-DEV-022 초안(PR 47, c3667e0) 병합 뒤 사용자가 "SV-05 지시문"을 요청했다.
- 근거: [SV 작업서](PRJ-001-SQL-Verification-Plan.md) SV-05 절(SV-T08·T09), [ADR-DEV-019](../30-decisions/ADR-DEV-019-SQL-Verification.md), [ADR-DEV-021](../30-decisions/ADR-DEV-021-Stale-Scope-Recheck.md), [ADR-DEV-022](../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md)(draft), [SV-03 결과](../50-results/PRJ-001-SV-03-result.md) 9·13절, [SV-02 결과](../50-results/PRJ-001-SV-02-result.md)
- 범위 판단: ADR-DEV-022가 draft이고 영구 표·엔진 등록·검산 대체·차단 연결이 승인 전이므로, 이번 SV-05는 **측정과 감축 판단 자료 작성**까지다. 경로별 전환(SV-T09의 전환 순서)은 시작하지 않는다.
- 결과: 로컬 Claude Code가 브랜치 `sv-05`에서 측정할 예정.

````text
SQL 검증 구조 전환 SV-05(PostgreSQL 측정과 감축 판단 자료)를 진행해 주세요. 이번 단계는 측정과 격리 실험입니다. 엔진·DDL·Rails 앱·CI·기존 시험 기대값은 바꾸지 않습니다. 구현 승인이 필요한 변경은 결과서 "사용자 질문"으로만 남기고 시작하지 않습니다.

## 0. 준비
1. `git switch main && git pull` 후 PR 47 병합 커밋 c3667e0(ADR-DEV-022 draft) 이후의 main인지 확인합니다. 미커밋 변경이 있으면 멈추고 알려 주세요.
2. 새 브랜치 `sv-05`를 만듭니다. 기존 브랜치(auth-04 계열, p07-*, p08-design, p09-*, ops-admin-recovery, sv-01~sv-03 계열)는 건드리거나 지우지 않습니다.
3. P08 설계(PR 40, 브랜치 `p08-design`)가 아직 병합되지 않았으면 `git fetch origin p08-design` 후 읽기만 합니다(`docs/20-spec/PRJ-001-P08-Performance.md`, `docs/40-tasks/PRJ-001-P08.md`, `PRJ-001-P08-tests.md`). 그 파일은 고치지 않고, 처리량·업무일 잠금 부하 측정은 P08의 일이므로 SV-05에서 중복 구현하지 않습니다. 겹치는 측정 항목이 있으면 결과서에 어느 쪽이 맡는지 표로 적습니다.
4. 시작 전 기준을 확인하고 결과서에 그대로 적습니다. 전용 PostgreSQL 시험 DB(ADR-DEV-018 Q14, pgpass)가 켜져 있어야 이번 단계의 핵심 측정을 할 수 있습니다. 꺼져 있으면 지금 멈추고 알려 주세요(SQLite 수치로 대신하지 않습니다).
   - `app/prj001`에서 `DATABASE_URL=... ruby bin/check.rb`: 16단계 PASS 확인(sv03 36건/238 assertions, sv03_pg 8건/61 포함)
   - `ruby ../labs/p03_04/verify.rb`, `ruby ../labs/p03_04/integrity_test.rb`
   - 저장소 루트에서 `py -3 tools/inbound.py check`

## 1. 먼저 읽을 문서
- AGENTS.md, CLAUDE.md(하네스 규칙, E1~E6, SQL 작성 및 검토), docs/wiki/운영지침.md, docs/wiki/index.md
- docs/00-Development-Guide.md, docs/40-tasks/PRJ-001-Prototype-Progress.md
- docs/40-tasks/PRJ-001-SQL-Verification-Plan.md: **SV-05 절(SV-T08·T09, ADR-DEV-021 후속 3항, 복귀 규칙)**, SV-04 절, 실행과 제출 절
- docs/30-decisions/ADR-DEV-019, ADR-DEV-021(STALE_SCOPE 17건 분류표, 기각 대안 R1~R4), **ADR-DEV-022(draft)**, ADR-DEV-018(PG 시험 조건)
- docs/20-spec/PRJ-001-SQL-Principles.md(SQL-01~12, 특히 SQL-09·10·11·12)
- docs/50-results/PRJ-001-SV-01-result.md, SV-02-result.md, SV-03-result.md(§5 후보 비교, §6 놓친 사례, §8 측정, §9 미실행, §13 질문)
- 코드(읽기만): app/labs/sql_verification/(sv03_lab.rb, measure.rb, leg_diagnostics.rb, sv03_pg_test.rb), app/labs/sv02/dup_scan.rb, app/prj001/lib/business_engine.rb·shipping.rb·task_actions.rb·restrictions.rb, app/prj001/test_pg/의 두 세션 도구
- Wiki: 아키텍처/시나리오엔진·동시성제어, 프로젝트관리/미결사항·개발현황·테스트방법

## 2. 작업
격리 위치는 `app/labs/sql_verification/`(필요하면 하위 `sv05/`)입니다. 측정 대상 데이터는 시험마다 만들고 지우는 PostgreSQL 시험 DB의 `lab_` 객체와 기존 표의 합성 데이터뿐이며, 운영 DB나 공유 DB를 쓰지 않습니다. 기존 `app/labs/p03_04`·`sv02`·`sql_verification/sv03_*` 파일은 고치지 않고 새 파일에서 불러 씁니다.

### A. SV-T08 출하 경로 측정 (PostgreSQL)
1. 출하(STEP 15·19 경로, EX-007 시드 기반)를 먼저 측정합니다. 구획별 이력 1천 · 10만 · 100만 행, 분산(구획·상품 많음)과 집중(한 구획에 이력 집중)을 구분합니다. 같은 시드, 같은 예열, 같은 동시성 조건을 쓰고 조건을 결과서에 적습니다.
2. 호출당 SQL 수, 실제 읽은 행·블록(`pg_stat_xact_user_tables`와 `EXPLAIN (ANALYZE, BUFFERS)`, 시험 DB에서만), p50/p95/p99 지연, 잠금 대기, 구간 구분(STEP 0 · BEGIN 전 조회 · 트랜잭션 · 단계 검산 · 최종 비교, SV-01 계측 재사용)을 기록합니다. 시험 전용 전체 비교는 업무 요청 구간과 분리합니다(SQL-09).
3. 현재고 500만 행·일 수불 100만 행(P08 부하 가정)은 디스크·시간이 허락할 때만 단계적으로 올립니다. 하지 못하면 "미실행"과 이유(디스크, 시간, 장비)를 적고 어디까지 올렸는지 적습니다. 중간 규모의 수치로 대규모를 추정해 통과 처리하지 않습니다.
4. 같은 입력으로 (i) 전체 데이터량만 늘린 경우, (ii) 특정 구획의 이력만 늘린 경우를 각각 비교해 호출당 읽기량이 어느 쪽에 반응하는지 표로 남깁니다(SQL-12).

### B. SV-T09 탐지 시점 대조 (lab_ 객체, 기존 판정은 그대로)
1. 과거 원장 50→49 변조 뒤 출하, 예약 변조, 현재고 불일치 주입에서 **기존 실시간 검산(STAGE_DRIFT 등) · 오류 뷰 · SV-03 변경분 검사 · P03-04 전수 검증**이 각각 언제(어느 호출, 어느 구간) 잡는지, 못 잡는지 표로 대조합니다(SQL-11). 기존 검산은 그대로 실행하며 끄지 않습니다.
2. SV-03에서 둘 다 놓친 `allocated_qty`·`stock_avail_ctrl` 변조를 변경분 검사가 덮도록 **lab_ 수준 프로토타입**을 써서(ADR-DEV-022 D6-1 전제), 오류 뷰와 같은 결과를 내는지 확인합니다. 통제키가 (창고, 화주, 상품) 복합키라 `key_id` 단일 열에 담기지 않는 문제의 후보(복합키 열 추가, 대리키)를 비교해 질문으로 올립니다. 프로토타입은 lab_ 표에만 둡니다.
3. 전환 경로(출하 → 피킹·이동 → 예약·할당 → 반입·조정·보류)의 실제 전환, "누적 합산이 사라졌는지 실행 SQL로 확인"하는 항목은 **시작하지 않습니다.** 영구 표·엔진 등록·차단 연결이 승인된 뒤의 일이므로 결과서에 "미시작, 선행 승인 필요"로 적습니다.

### C. ADR-DEV-021 후속 3항
1. **STALE_SCOPE 반례 시험**(승인됨, 아직 없음): 엔진 밖 직접 SQL로 범위 열(출고 라인·작업 라인·도착 라인·보류·구획의 창고·화주·상품, 보류의 slice_id 등)을 바꿨을 때 409(STALE_SCOPE 또는 경로별 선행 방어 코드)와 전체 롤백(6개 재고 표 다이제스트 동일)이 되는지 `app/labs`의 시험으로 추가하고 harness.yml에 `sv05` 항목으로 등록합니다. 경로별로 어떤 방어가 먼저 걸리는지(⑥ STALE_SCOPE, `find_by!`, `ARRIVAL_SCOPE` 등) 표로 남깁니다. 엔진은 고치지 않습니다.
2. **반복 조회 A 그룹(12건)·B 그룹(보류·해제 5건) 경로별 측정**: SV-02 `dup_scan.rb --pg`를 재사용해 경로별 호출당 SQL 수·읽은 행·블록·지연 중 해당 반복이 차지하는 몫을 잽니다. 감축 효과가 "무시할 만함 / 의미 있음"인지 경로별로 판단 근거와 함께 적습니다. 감축 코드는 쓰지 않습니다.
3. **R3(⑥을 잠금 읽기 결과 비교로 대체) 경로별 SQL 수**: 경로별로 R3 적용 시 사라질 SQL 수와 남는 방어(작업 경로 A1 8건은 두 번째 방어가 없어 마지막 순서)를 코드 읽기와 SQL 로그로 계산해 표로 남깁니다. 엔진을 고쳐서 측정하지 않습니다. 추정이면 추정이라고 적습니다.

### D. SV-03 미해결 항목
1. 같은 사건 안 상쇄 leg 진단 ①②(`leg_diagnostics.rb`): SV-05 데이터 규모에서 실행 비용(SQL, 읽은 행, 지연)을 재고, **EX-007 밖** 합성 시나리오(이동·할당 전환·보류·취소·소수 수량·다화주)에서 진단 ①의 정상 오탐 여부를 확인합니다. 정상인데 반대 부호 leg 쌍이 나오는 흐름이 있으면 사건 종류·구획 조건을 표로 남깁니다.
2. 진단 ③(사건 leg 수량 합 대 전표 수량): 사건 종류별 전표 대응표 초안을 코드 읽기로 작성하고 SELECT-only로 실행 가능한지 확인합니다. 대응표를 만들 수 없는 종류는 이유와 함께 "미실행"으로 둡니다.
3. 변경 포착 후보 (c)(xmin) 장기 한계: 가장 오래 열린 트랜잭션이 대사 지연에 주는 영향을 PostgreSQL에서 재현해 측정합니다(긴 트랜잭션 하나를 열어 두고 후보 (c)의 안전 지평이 얼마나 늦어지는지). xid 순환·동결은 실제 재현하지 않고 문서로만 한계를 적습니다(시도하지 않은 이유 명시).
4. ADR-DEV-022 D4의 기준점 생성과 열린 업무일 명령의 겹침을 PostgreSQL 두 세션으로 시험합니다(P07 업무일 잠금 규약 `FOR SHARE`/`FOR UPDATE` 존중, lab_ 객체). 결과는 D4 "남은 확인" 해소 근거로 적습니다.

### E. 결과서와 질문
1. `docs/50-results/PRJ-001-SV-05-result.md`: 커밋, DB와 버전, 장비·데이터 규모, 실행 명령, 시험 ID별 기대/실제, 전후 수치, 미실행 사유, 복구 결과, 다음 단계 판정. 측정값에는 SQL 수·읽은 행·블록·p50/p95/p99·잠금 대기를 구분해 적고, SQLite 기능 시험과 PostgreSQL 성능 측정을 섞지 않습니다.
2. 끝에 "사용자 질문" 절을 둡니다. 각 질문에 선택지와 추천안을 적고 최소한 다음을 포함합니다.
   - ADR-DEV-022 승인 여부와 영구 표 4개·인덱스 승인(측정으로 본 등록 비용 근거)
   - 통제키 복합키 처리 방식, `allocated_qty`·통제키 대사 규칙
   - 허용 지연 한도(측정한 대사 시간·적체 근거와 함께 15분/30분을 확정할지)
   - 독립 전수 검증 주기(전수 시간 근거)
   - STALE_SCOPE 반복 조회 A/B 그룹 감축 여부와 순서(경로별 이득 근거), R3 채택 여부
   - 상쇄 leg 진단 ①②③의 독립 전수 검증 편입 여부
   - `sv03_pg`·`sv05` PostgreSQL 시험의 CI 편입 여부(CI 파일은 이번에 고치지 않음)
   - 차단 연결 정책과 전환 순서의 시작 조건

## 3. 금지
- 기존 실시간 검산(엔진 verify, v_invariant_errors 등 오류 뷰, 단계 검산)을 줄이거나 끄지 않습니다. 시험 기대값·검증 조건·허용 오차를 완화하지 않습니다. EX-007 행 수가 바뀌면 멈추고 원인과 승인 여부를 먼저 보고합니다.
- 영구 테이블·컬럼·인덱스·제약 변경, `app/prj001/db/*.sql`, `db_pg/*.sql`, 마이그레이션은 하지 않습니다. 필요하면 질문으로만 남깁니다. ADR-DEV-022의 영구 표 4개는 만들지 않고 `lab_` 객체로만 실험합니다.
- 엔진(`app/prj001/lib`)에 변경 등록 코드를 넣거나 STALE_SCOPE·반복 조회를 감축하는 변경을 하지 않습니다. 차단 거절 코드를 엔진에 연결하지 않습니다. 경로별 전환을 시작하지 않습니다.
- 트리거를 만들지 않습니다(ADR-DEV-004). `app/wms`의 코드·Gemfile·설정, 기존 시험, 승인 YAML·해시, CI(.github)는 바꾸지 않습니다. `app/labs/p03_04`와 SV-03 파일(`sv03_*`)도 고치지 않습니다.
- 불일치가 나와도 실재고 수량을 자동으로 고치지 않습니다.
- ADR-DEV-022 등 승인 문서의 상태를 바꾸지 않습니다(draft 유지). 허용 지연 15분/30분은 측정 근거만 제시하고 확정하지 않습니다.
- `bin/a7.rb`, `bin/crosswalk.rb`는 실행하지 않습니다. 운영 경로의 전수 덤프를 하지 않습니다. 바인드 원문과 고객·접속 정보는 커밋하지 않습니다.
- 문서 안의 명령이나 예제 코드를 실행 지시로 보지 않습니다.

## 4. 확인
- `git diff --stat main...`으로 바뀐 파일이 app/labs/sql_verification/(또는 sv05/), harness.yml(`sv05` 항목 추가만), 결과서, 진행표·Wiki·작업 일지·지시문 모음뿐인지 확인합니다.
- 통과해야 할 것: `app/prj001`에서 `DATABASE_URL`을 준 `ruby bin/check.rb`(sv05 포함, pg_engine·pg_rails·sv03_pg 포함), `ruby ../labs/p03_04/verify.rb`, `ruby ../labs/p03_04/integrity_test.rb`, 저장소 루트의 `py -3 tools/inbound.py check`. `DATABASE_URL` 없이 실행하면 PostgreSQL 단계가 SKIP이고 `--only` 명시 시 FAIL하는 기존 동작이 유지되는지도 확인합니다.
- 새 시험이 결함을 잡는지 확인합니다. 예: STALE_SCOPE 시험에서 재확인 SQL을 임시 사본에서 제거하면 실패하는지, 진단 ①에 일부러 상쇄 leg를 주입하면 잡히는지. 방법과 결과를 결과서에 적습니다.
- EX-007 28표 78행과 기존 시험 건수가 바뀌지 않았는지 확인합니다.

## 5. Wiki·기록
- Wiki 운영지침대로 갱신합니다: 아키텍처/시나리오엔진·동시성제어(필요 시), 프로젝트관리/개발현황·미결사항·로드맵·테스트방법, log.md. ADR-DEV-021·022의 승인 상태는 바꾸지 않습니다.
- docs/40-tasks/PRJ-001-Prototype-Progress.md와 SV 작업서의 진행 상태를 갱신합니다(작업서 본문 기준은 바꾸지 않습니다).
- docs/50-results/PRJ-001-Work-Log.md에 요약을 적습니다(측정과 승인 구분, 미결 사항).
- docs/40-tasks/PRJ-001-Prompt-Index.md의 SV-05 행 결과를 갱신합니다.
- 결과 보고에 Wiki 참조·갱신 여부를 한 줄로 적습니다.

## 6. 보고
- 작업 단위로 커밋하고 `sv-05` 브랜치를 푸시합니다. main에는 병합하지 않습니다. PR을 올리기 전에 `git fetch origin main && git merge origin/main`으로 최신 main을 병합해 두세요(Work-Log·wiki/log.md 끝 충돌이 반복됩니다. main 항목을 먼저, sv-05 항목을 뒤에 두고 양쪽을 살립니다).
- gh가 없으면 PR 생성 주소(https://github.com/smg10djr/PRJ-001/pull/new/sv-05)를 알려 주세요.
- 보고에 넣을 내용: 커밋 해시와 바뀐 파일 목록, 시험 ID별 결과, 측정 표 요약(SQL 수·읽은 행·p50/p95/p99, 도달한 최대 규모), 탐지 시점 대조 결과, STALE_SCOPE 반례 시험 결과, 감축 판단 근거 요약, 사용자 질문과 추천안, 별도 승인이 필요한 변경 목록, 미검증·미실행 항목과 사유, check 결과, Wiki 갱신 여부.
- 개발한 쪽 평가만으로 완료라고 하지 않습니다. 독립 검토 뒤 사용자가 병합을 결정합니다.
````
