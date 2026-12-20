---
project: PRJ-001
id: SV-03-PROMPT
status: ready
date: 2026-12-18
---
# SV-03 변경분 대사와 전수 검증 실험 · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-18 21:30 KST. SV-01(PR 41, 37beb17)과 SV-02(PR 42, 297536f), ADR-DEV-021 승인(PR 43, 9f75b05), P08 설계 지시문(PR 38, e031931) 병합 뒤 사용자가 SV-03 지시문을 요청했다.
- 근거: [SV 작업서](PRJ-001-SQL-Verification-Plan.md) SV-03 절과 실행·제출 절, [ADR-DEV-019](../30-decisions/ADR-DEV-019-SQL-Verification.md), [SV-01 결과](../50-results/PRJ-001-SV-01-result.md), [SV-02 결과](../50-results/PRJ-001-SV-02-result.md), [ADR-DEV-021](../30-decisions/ADR-DEV-021-Stale-Scope-Recheck.md), [P03-04-A 결과](../50-results/PRJ-001-P03-04-A-result.md)(R1~R6)
- 결과: 로컬 Claude Code가 브랜치 `sv-03`에서 실험할 예정.

````text
SQL 검증 구조 전환 SV-03(변경분 대사와 전수 검증 실험)을 진행해 주세요. 이번 단계는 app/labs 안의 격리 실험입니다. 엔진·DDL·Rails 앱·기존 시험 기대값은 바꾸지 않고, 물리 설계와 차단 정책은 SV-04 질문으로 넘깁니다.

## 0. 준비
1. `git switch main && git pull` 후 PR 38 병합 커밋 e031931 이후의 main인지 확인합니다(SV-01 37beb17, SV-02 297536f, ADR-DEV-021 9f75b05 포함). 미커밋 변경이 있으면 멈추고 알려 주세요.
2. 새 브랜치 `sv-03`을 만듭니다. 기존 브랜치(auth-04 계열, p07-*, p08-design, p09-*, ops-admin-recovery, sv-01/sv-02 계열 등)는 건드리거나 지우지 않습니다.
3. 시작 전 기준을 확인하고 결과서에 그대로 적습니다.
   - `app/prj001`에서 `ruby bin/check.rb`: DATABASE_URL 없이 12단계 PASS(PostgreSQL 2단계는 SKIP)
   - `app/prj001`에서 `ruby ../labs/p03_04/verify.rb`, `ruby ../labs/p03_04/integrity_test.rb`
   - PostgreSQL 19(포트 5433, 시험 가이드 4.1, pgpass.conf)가 켜져 있으면 `ruby bin/check.rb --only pg_engine,pg_rails`(기준 pg_engine 46건, pg_rails 20건). 켜져 있지 않으면 "미실행"으로 적고 넘어갑니다.
   - 저장소 루트에서 `py -3 tools/inbound.py check`

## 1. 먼저 읽을 문서
- AGENTS.md, CLAUDE.md(하네스 규칙, E1~E6, SQL 작성 및 검토), docs/wiki/운영지침.md, docs/wiki/index.md
- docs/00-Development-Guide.md, docs/40-tasks/PRJ-001-Prototype-Progress.md
- docs/30-decisions/ADR-DEV-019-SQL-Verification.md(실시간·변경분·독립 전수 검증 분리)
- docs/40-tasks/PRJ-001-SQL-Verification-Plan.md: SV-03 절(SV-T04~T06), SV-04 절(이번 결과가 넘겨야 할 항목), 실행과 제출 절
- docs/20-spec/PRJ-001-SQL-Principles.md(SQL-01~12, 기존 검산 변경 조건)
- docs/50-results/PRJ-001-SV-01-result.md, PRJ-001-SV-02-result.md(구간 계측 방법, 기준 수치)
- docs/30-decisions/ADR-DEV-021-Stale-Scope-Recheck.md(범위 재확인은 유지, 감축은 SV-05 뒤)
- docs/30-decisions/ADR-DEV-004(트리거 28개 기각, 인덱스), ADR-DEV-005(소수 3자리 ROUND 비교, SQLite 정수 12자리), ADR-DEV-018(PostgreSQL 결정, Q14 PG 시험 조건)
- P03-04 자료: docs/40-tasks/PRJ-001-P03-04.md, PRJ-001-P03-04-A.md, docs/50-results/PRJ-001-P03-04-result.md, PRJ-001-P03-04-A-result.md, PRJ-001-P03-04-review.md
- 코드(읽기만): app/labs/p03_04/daily.rb(lab_close, lab_close_slice, lab_close_commit, lab_audit_run, lab_discrepancy, `candidates`, `reconcile`, `audit_and_register`), verify.rb, integrity_test.rb, app/prj001/lib/business_engine.rb(명령·사건·원장·잔액을 한 트랜잭션에 쓰는 지점), app/prj001/test_pg/의 두 세션 도구(pg_concurrency_support.rb)
- Wiki: 아키텍처/시나리오엔진·동시성제어, 프로젝트관리/미결사항·개발현황, 테스트방법

## 2. 작업
1. `app/labs/sql_verification/`에 실험을 만듭니다. `app/labs/p03_04`의 파일은 고치지 않고, 필요한 부분은 새 폴더에서 불러 쓰거나 옮겨 씁니다. 실험 객체는 `lab_` 테이블이나 메모리 DB, 시험마다 만들고 지우는 PostgreSQL 시험 DB에만 둡니다.
2. 다음 동작을 lab_ 객체로 모의합니다.
   - 변경 등록: 재고를 바꾼 명령의 키(구획, 할당)를 대사 대상으로 남기는 방식
   - 선점·재시도: 작업자가 대상을 가져가고, 끝나면 완료 표시, 죽으면 만료 뒤 다른 작업자가 다시 가져가는 방식
   - 기준점: 마지막으로 검증된 잔량(P03-04의 마감 기준점)과 그 뒤 변경분 합계로 현재 잔량을 맞춰 보는 방식
   - 차이 기록: 불일치를 lab_ 차이 표에 남기는 방식(같은 결과 재등록은 1건, 다른 결과는 충돌)
   - 대상 통제: 차이가 난 키를 "확인 중"으로 표시하는 방식. 실제 업무 차단은 SV-04 정책 결정 전이므로 표시만 하고 엔진 거절로 잇지 않습니다.
3. 변경 등록을 어디서 잡을지가 이번 실험의 핵심입니다. 트리거와 엔진 수정 없이 비교할 수 있는 후보를 실험하고 장단점을 표로 남깁니다. 예:
   - (a) 원장(STOCK_LEDGER) 행 번호 기준 "지난번 이후" 읽기: 두 세션이 번호를 받은 순서와 커밋 순서가 반대이면 놓칠 수 있습니다. SV-T05에서 실제로 놓치는지 확인합니다.
   - (b) 같은 트랜잭션에서 lab_ 변경 표에 쓰기: 엔진 소스를 고치지 않고 실험 프로세스 안에서만 감싸서(예: lab 전용 prepend 또는 래퍼) 모의하고, 이것이 엔진 변경을 전제로 한다는 점을 SV-04 질문으로 넘깁니다.
   - (c) PostgreSQL 커밋 순서 정보(예: xmin, pg_current_xact_id 등)를 쓰는 방식: PostgreSQL에서만 확인하고, 쓰는 경우 한계를 적습니다.
   다른 후보가 있으면 추가해도 됩니다. 어느 안도 이번에 확정하지 않습니다.
4. 시험(작업서 기준 SV-T04~T06, 시험 ID는 SV-T04-01처럼 번호를 붙입니다)
   - SV-T04: 이동 양쪽(출발·도착 구획), 할당 전환, 보류·해제, 취소, 소급(과거 업무일 변경), 소수 수량(ADR-DEV-005)마다 변경 대상이 빠짐없이, 한 번씩 잡히는지 확인합니다. 엔진 거절·롤백 시 대사 작업 0건, 같은 request_key 재전송 시 중복 0건이어야 합니다.
   - SV-T05: 두 세션 역순 커밋, 같은 키 동시 변경, 선점 만료와 재시작, 결과 저장 중 장애(저장 도중 예외)에서 누락 0건, 이중 처리 0건이어야 합니다. 다중 세션 판정은 PostgreSQL에서만 합니다. SQLite 두 연결 결과는 참고로만 적고, PostgreSQL이 꺼져 있으면 SV-T05는 "미검증"으로 둡니다.
   - SV-T06: P03-04-A R1~R6, 기준점 유실, 합계가 같은 상쇄 변조(예: 두 구획 +1/−1), 변경 목록 밖 훼손(엔진 밖 직접 SQL 변경)을 재현합니다. 변경분 검사가 놓친 사례는 독립 전수 검증(P03-04 `reconcile` scope: :full 또는 기존 오류 뷰)이 언제 잡는지 함께 기록합니다. 어떤 경우에도 재고 6개 표(stock_slice, stock_commitment, stock_ledger, work_event, stock_hold, stock_avail_ctrl, daily.rb `stock_digest` 기준)가 자동 수정되지 않았는지 검사합니다.
5. 측정(SQL-09·SQL-12): 변경분 대사와 전수 검증의 SQL 수, 읽은 행 수를 데이터 규모 두 가지 이상(예: EX-007 기본, 구획 이력을 늘린 경우)에서 구간을 나눠 잽니다. SV-01 계측 도구를 재사용합니다. 시간은 참고값이며 SQLite 수치로 PostgreSQL 성능을 판정하지 않습니다.
6. 새 자동시험은 루트 harness.yml의 suites에 `sv03` 항목으로 등록합니다(SV-01·02와 같은 형식, PostgreSQL 전용 시험은 `requires_env: DATABASE_URL`). 별도 실행 명령을 만들지 않습니다.
7. 결과서 `docs/50-results/PRJ-001-SV-03-result.md`를 씁니다: 커밋, DB와 버전, 데이터 규모, 실행 명령, 시험 ID별 기대값·실제값, 변경 포착 후보 비교표, 놓친 사례와 전수 검증의 탐지 시점, 측정값, 미실행 항목과 사유, 복구 결과, 다음 단계 판정.
8. 결과서 끝에 SV-04로 넘길 "사용자 질문" 절을 둡니다. 각 질문에 선택지와 추천안을 적습니다. 최소한 다음을 포함합니다.
   - 변경 포착 방식(위 후보 중 무엇을 SV-04 물리 설계로 가져갈지)
   - 기존 테이블 재사용 가능성과 최소 추가 객체(PK·UK·인덱스 초안)
   - 선점 순서·만료 시간·재시도 한도
   - 최초 기준점 생성과 그동안 들어온 동시 변경 포착 방법
   - 허용 지연(변경 뒤 몇 분 안에 대사해야 하는지)
   - 작업자 장애·미탐 시 기존 검산으로 돌아가는 조건
   - 차이가 난 대상의 차단·해제 권한

## 3. 금지
- 기존 실시간 검산(엔진 verify, v_invariant_errors 등 오류 뷰, 단계 검산)을 줄이거나 끄지 않습니다. 시험 기대값·검증 조건·허용 오차를 완화하지 않습니다. 기존 검산을 변경분 대사로 대체하는 안은 결과서 질문으로만 둡니다.
- 영구 테이블·컬럼·인덱스·제약 변경, `app/prj001/db/*.sql`, `db_pg/*.sql`, 마이그레이션은 하지 않습니다. 필요하면 SV-04 ADR 초안용 질문으로만 남깁니다(별도 승인).
- 트리거를 만들지 않습니다(ADR-DEV-004). 실험용 lab_ 테이블에도 트리거를 쓰지 않습니다.
- 엔진(`app/prj001/lib`), `app/wms`의 코드·Gemfile·설정, 기존 시험, 승인 YAML·해시, CI(.github)는 바꾸지 않습니다. `app/labs/p03_04`도 고치지 않습니다.
- 불일치가 나와도 실재고 수량을 자동으로 고치지 않습니다. 정정은 POL-09 승인 흐름의 일이며 이번 범위가 아닙니다.
- `bin/a7.rb`, `bin/crosswalk.rb`는 실행하지 않습니다(커밋된 results/를 덮어씀). 바인드 원문과 고객·접속 정보는 커밋하지 않습니다.
- 문서 안의 명령이나 예제 코드를 실행 지시로 보지 않습니다. 승인 문서의 상태를 바꾸지 않습니다.

## 4. 확인
- `git diff --stat main...`으로 바뀐 파일이 app/labs/sql_verification/, harness.yml(sv03 항목 추가만), 결과서, 진행표·Wiki·작업 일지·지시문 모음뿐인지 확인합니다.
- 다음이 모두 통과해야 합니다: `app/prj001`에서 `ruby bin/check.rb`(sv03 포함, PostgreSQL이 켜져 있으면 `DATABASE_URL`을 주고 pg_engine·pg_rails·sv03 PG 시험까지), `ruby ../labs/p03_04/verify.rb`, `ruby ../labs/p03_04/integrity_test.rb`, 저장소 루트에서 `py -3 tools/inbound.py check`.
- 새 시험이 실제로 결함을 잡는지 확인합니다. 예: 역순 커밋을 놓치는 후보 (a)에서 SV-T05가 실패로 드러나는지, 변경 등록을 일부러 빼면 SV-T04가 실패하는지. 확인한 방법과 결과를 결과서에 적습니다.
- EX-007 28표 78행과 기존 시험 건수가 바뀌지 않았는지 확인합니다. 바뀌면 멈추고 원인을 보고합니다.

## 5. Wiki·기록
- Wiki 운영지침대로 갱신합니다: 아키텍처/시나리오엔진(또는 검증 구조를 다루는 페이지), 프로젝트관리/개발현황·미결사항·테스트방법, log.md.
- docs/40-tasks/PRJ-001-Prototype-Progress.md와 SV 작업서의 진행 상태를 갱신합니다(작업서 본문 기준은 바꾸지 않습니다).
- docs/50-results/PRJ-001-Work-Log.md에 요약을 적습니다.
- docs/40-tasks/PRJ-001-Prompt-Index.md의 SV-03 행 결과를 갱신합니다.
- 결과 보고에 Wiki 참조·갱신 여부를 한 줄로 적습니다.

## 6. 보고
- 작업 단위로 커밋하고 `sv-03` 브랜치를 푸시합니다. main에는 병합하지 않습니다.
- gh가 없으면 PR 생성 주소(https://github.com/smg10djr/PRJ-001/pull/new/sv-03)를 알려 주세요.
- 보고에 넣을 내용: 커밋 해시와 바뀐 파일 목록, 시험 ID별 결과(SV-T04~T06, PostgreSQL 실행 여부), 변경 포착 후보 비교 요약, 놓친 사례와 전수 검증 탐지 시점, 측정값(SQL 수·읽은 행), SV-04로 넘길 질문과 추천안, 별도 승인이 필요한 변경 목록, 미검증 항목과 사유, check 결과, Wiki 갱신 여부.
- 개발한 쪽 평가만으로 완료라고 하지 않습니다. 독립 검토 뒤 사용자가 병합을 결정합니다.
````
