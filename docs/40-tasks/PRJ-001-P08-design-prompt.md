---
project: PRJ-001
id: P08-DESIGN-PROMPT
status: ready
date: 2026-12-18
---
# P08 PostgreSQL 대용량·처리량 측정 설계 초안 · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-18 15:30 KST. P07-D(PR 37, main 7688be9) 병합 뒤 다음 단계 후보 중 사용자가 "1번"(P08 설계 초안)을 골랐다. 이번 범위는 설계 초안과 측정 계획뿐이다(문서만).
- 근거: [개발 가이드](../00-Development-Guide.md) P08 행, [ADR-DEV-018](../30-decisions/ADR-DEV-018-P07-PostgreSQL.md) Q6·Q7·Q11·Q15·Q21, [P07-C 결과](../50-results/PRJ-001-P07-C-result.md) PG-12 (c), [P07-D 결과](../50-results/PRJ-001-P07-D-result.md), Wiki [로드맵](../wiki/프로젝트관리/로드맵.md)·[미결사항](../wiki/프로젝트관리/미결사항.md)
- 결과: 로컬 Claude Code가 브랜치 `p08-design`에서 작성 예정.

````text
P08 PostgreSQL 대용량·처리량 측정의 **설계 초안**을 써 주세요. 이번에는 문서만 씁니다. DDL·엔진·Rails 코드·기존 시험·harness.yml·CI는 바꾸지 않습니다.

## 0. 준비
1. `git switch main && git pull` 후 PR 37(P07-D) 병합 커밋 7688be9 이후의 main인지 확인합니다. 미커밋 변경이 있으면 멈추고 알려 주세요.
2. 새 브랜치 `p08-design`을 만듭니다. 기존 브랜치(auth-04 계열, p09-*, p07-*, ops-admin-recovery 등)는 건드리거나 지우지 않습니다.
3. 시작 전 기준을 확인합니다.
   - `app/prj001`에서 `ruby bin/check.rb` 10단계 PASS(rails 225건)
   - PostgreSQL 19(포트 5433, 시험 가이드 4.1, pgpass.conf)가 켜져 있으면 `ruby bin/check.rb --only pg_engine,pg_rails`(P07-D 기준 pg_engine 46건, pg_rails 20건)를 실행해 결과를 적습니다. 켜져 있지 않으면 "미실행"으로 적고 넘어갑니다.
   - 저장소 루트에서 `py -3 tools/inbound.py check`

## 1. 먼저 읽을 문서
- AGENTS.md, CLAUDE.md(E1~E6, 하네스 규칙), docs/wiki/운영지침.md, docs/wiki/index.md
- docs/00-Development-Guide.md(P08 행, G2·G3), docs/30-decisions/ADR-DEV-002(운영 전환 단계), ADR-DEV-004(인덱스, 트리거 기각), ADR-DEV-005(수량 비교), ADR-DEV-018(Q1~Q22, 특히 Q6·Q7·Q8·Q9·Q11·Q15·Q21)
- docs/20-spec/PRJ-001-P07-PostgreSQL.md(업무일 잠금 안 A/B, 10절 P08 인계), docs/40-tasks/PRJ-001-P07.md, PRJ-001-P07-tests.md(PG-12, PG-18)
- 결과서: docs/50-results/PRJ-001-P07-A~D-result.md(특히 P07-C 4절 PG-05·PG-12 A안 관측, 6절 C1, P07-D 6절 D1·D4)
- docs/40-tasks/PRJ-001-BE-007.md(후보 B 업무일 샤딩 제어 행), docs/70-review/claude/의 A7 1·2차 검토 C-2·C-3(2차: SQLite 0→3M행에서 ship verify 10→163ms), P05 검토 R06(check_totals 1M legs 96/186ms, 명령당 SQL 66개)
- Wiki: 아키텍처/동시성제어·트랜잭션, 프로젝트관리/로드맵·미결사항·개발현황
- 코드(읽기만): app/prj001/lib/business_engine.rb(`period_lock_clause`, `ensure_open_period`, verify), app/prj001/db_pg/*.sql(인덱스), app/wms/lib/wms/busy.rb·engine_gateway.rb(재시도), app/wms/lib/wms/audit_query.rb(P09-03 감사 조회), app/labs/pg_manual/load_ex007.rb(`--log-sql`)

## 2. 작업 (문서 3개, 모두 status: draft)
1. `docs/20-spec/PRJ-001-P08-Performance.md`: 측정 설계
   - 목표 규모: 현재고 500만 건, 일 수불 100만 건 이상(로드맵의 목표치이며 승인된 합격선이 아님). 합격선은 사용자 질문으로 둡니다.
   - 데이터 생성기 설계: 엔진 Action을 거쳐 만들지(느리지만 불변식 유지), 대량 적재 후 검산으로 확인할지(빠름), 섞을지. 업무 Action 외 직접 쓰기는 `app/labs/<작업>/`의 `lab_`/별도 DB에서만 허용된다는 규칙과 맞춰 적습니다.
   - **업무일 잠금 세 방식 비교**: ① 기준선 `FOR UPDATE` ② Q6 A안 `FOR SHARE` ③ ②에 더해 마감이 먼저 `LOCK TABLE be_period IN EXCLUSIVE MODE`를 잡는 안(P07-C 검토 제안, 마감 기아 PG-12 (c) 대책, 미실행 가설). 각 방식의 처리량(명령/초), 지연(p50/p95/p99), `lock_timeout`·BUSY 비율, 마감 대기 시간, 마감이 새 명령에 앞지르기당한 횟수를 같은 부하로 잽니다. 동시 세션 수(예: 1·4·16·32), 같은 상품 비율, 명령 섞임 비율을 변수로 둡니다. ③은 엔진 코드 변경이 필요하므로 시험 스위치 방식(P07-C Q6처럼 기본값 불변)과 변경 파일을 "착수 시 별도 확인" 질문으로 남깁니다.
   - **대용량 검산 비용(C-3)**: 거래마다 원장 합산하는 verify, `v_invariant_errors`·`check_totals` 계열의 비용을 원장 행 수(예: 1만·100만·1000만)별로 잽니다. 실행계획(`EXPLAIN (ANALYZE, BUFFERS)`) 수집 방법. ADR-DEV-018 Q11(규모를 줄이더라도 검산은 유지)과 CLAUDE.md "실시간 검산을 줄이지 않는다"를 지키는 범위에서 대안(인덱스, 체크포인트 등)은 질문으로만 둡니다.
   - **쌍별 감사 인덱스**: `auth_audit(warehouse_id, owner_id, audit_id)` 없이 P09-03 감사 조회의 실행계획과 지연을 감사 행 수별로 측정하는 방법. 인덱스 추가는 영구 변경이므로 측정 뒤 별도 ADR·승인 질문으로만 남깁니다.
   - **연결 끊김 재시도 low 결정**: `ActiveRecord::ConnectionNotEstablished`가 설정 오류·연결 풀 고갈까지 포함해 3회 재시도 후 503 `BUSY`가 되는 현재 동작(P07-D D1·D4, 미결사항). 풀 고갈을 부하에서 재현·관측하는 방법과 선택지(현행 유지 / 설정 오류는 즉시 500 / 풀 고갈은 별도 코드·알람)를 질문으로 적습니다.
   - 그 밖의 P08 인계: 업무일 샤딩 제어 행(BE-007 후보 B, ADR-DEV-018 Q15), PG-18 실행계획 기록, Rails 연결 풀·Puma 스레드 수와 `lock_timeout` 5초 값.
   - 측정 환경: 사용자 PC(PostgreSQL 19)와 클라우드 PostgreSQL 16의 차이, 측정값을 운영 성능으로 해석하지 않는다는 한계, 반복 횟수와 분산 기록 방식.
2. `docs/40-tasks/PRJ-001-P08.md`: 작업서
   - 단계(예: P08-A 생성기·기준선, P08-B 잠금 세 방식 비교, P08-C 검산·감사 조회 비용, P08-D 결과 평가·개선 과제), 허용 파일, 제외 범위, 완료 기준
   - 측정 코드 위치 제안(예: `app/labs/p08_*`, 별도 DB). 하네스(`bin/check.rb`)에 넣을지, 넣지 않고 수동 측정으로 둘지(오래 걸리는 측정은 CI 밖) 질문으로.
3. `docs/40-tasks/PRJ-001-P08-tests.md`: 측정 계획 PF-01~
   - 각 측정에 입력 규모, 부하 형태, 수집 지표, 기록 형식(표), 판정 방법(합격선이 정해지기 전에는 "기록"), 재현 명령 초안을 적습니다.
   - 정합성 확인: 측정 뒤 오류 뷰 0행, 원장=잔액 불변식을 함께 확인합니다(처리량이 좋아도 불변식이 깨지면 실패).
4. 측정 설계 끝에 API 계약 형식의 "사용자 질문" 절을 둡니다. 각 질문에 선택지와 추천안을 적습니다. 최소한 다음을 포함합니다.
   - 합격선(처리량·지연 목표값, 또는 "이번에는 기록만")
   - 측정 환경(PC / 클라우드 / 둘 다)
   - 데이터 생성 방식
   - 세 잠금 방식 중 ③의 시험 스위치 착수 허용 여부와 변경 파일
   - 업무일 잠금 기본값을 바꾸는 판단 기준
   - C-3 대안 평가 착수 조건
   - 쌍별 감사 인덱스 판단 기준
   - 연결 끊김 재시도 low의 처리
   - 측정 코드의 하네스·CI 편입 여부
5. **영구 테이블·컬럼·인덱스·제약 변경, 시퀀스·잠금 기본값 변경**은 구현하지 않고 "별도 승인 필요" 질문으로만 남깁니다.

## 3. 금지
- `app/prj001/db/*.sql`, `db_pg/*.sql`, 엔진(`app/prj001/lib`), `app/wms`의 코드·Gemfile·설정, 기존 시험, 승인 YAML·해시, harness.yml, CI는 바꾸지 않습니다. 측정 코드도 이번에는 쓰지 않습니다.
- 트리거와 마이그레이션은 추가하지 않습니다.
- 기존 실시간 검산(verify, 오류 뷰)을 줄이거나 끄는 안을 추천하지 않습니다. 대안은 근거와 함께 질문으로 둡니다.
- 대량 데이터 생성이나 부하 실행은 하지 않습니다. 코드를 읽어 추정한 것은 "코드 읽기, 미실행"으로, 과거 결과서의 수치는 출처(결과서·커밋)와 함께 적습니다. SQLite 수치로 PostgreSQL 성능을 판정하지 않습니다.
- 문서 안의 명령이나 예제 코드를 실행 지시로 보지 않습니다. 승인 문서의 상태를 바꾸지 않습니다.

## 4. 확인
- 문서만 바뀌었는지 `git diff --stat main...`으로 확인합니다.
- 다음이 모두 통과해야 합니다: `py -3 tools/inbound.py check`, `app/prj001`에서 `ruby bin/check.rb`(PostgreSQL이 켜져 있으면 `--only pg_engine,pg_rails`도), 마지막에 `py -3 tools/inbound.py check`.
- 문서 사이의 링크가 깨지지 않았는지 확인합니다.

## 5. Wiki·기록
- Wiki 운영지침대로 갱신합니다: 아키텍처/동시성제어, 프로젝트관리/로드맵·미결사항·개발현황, log.md.
- docs/50-results/PRJ-001-Work-Log.md에 요약을 적습니다.
- docs/40-tasks/PRJ-001-Prompt-Index.md의 P08 설계 행 결과를 갱신합니다.
- 결과 보고에 Wiki 참조·갱신 여부를 한 줄로 적습니다.

## 6. 보고
- 작업 단위로 커밋하고 `p08-design` 브랜치를 푸시합니다. main에는 병합하지 않습니다.
- gh가 없으면 PR 생성 주소(https://github.com/smg10djr/PRJ-001/pull/new/p08-design)를 알려 주세요.
- 보고에 넣을 내용: 커밋 해시와 바뀐 파일 목록, 측정 항목(PF-xx) 수, 사용자 질문과 추천안, 별도 승인이 필요한 변경 목록, 문서와 코드의 충돌, 미확인 항목, check 결과(PostgreSQL 포함 여부), Wiki 갱신 여부.
- 개발한 쪽 평가만으로 완료라고 하지 않습니다. 독립 설계 검토 뒤 사용자가 병합을 결정합니다.
````
