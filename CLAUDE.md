# CLAUDE.md

**문서 작성·수정 전 필수** — 저장소의 모든 문서 작업마다 [Wiki 운영지침](docs/wiki/운영지침.md)과 [지식 지도](docs/wiki/index.md)를 먼저 읽는다. 기존 개발 지침과 승인 범위를 유지하고 관련 주제·근거·링크를 점검한다. 변경 지식은 기존 주제에 통합하고 결과에 참조·반영 여부를 기록한다.

[DB 결정](docs/30-decisions/ADR-DEV-002-SQLite-PostgreSQL.md)에 따라 프로토타입은 SQLite 전용으로 개발하고 기능 확인 후 PostgreSQL로 전환한다. 과거 DDL, 검토서, 실습 기록의 DB 지시보다 이 결정을 우선한다. SQLite 결과로 PostgreSQL 행 잠금과 운영 성능을 판정하지 않는다.

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

@AGENTS.md

## SQL 작성 및 검토

@docs/20-spec/PRJ-001-SQL-Principles.md

SQL·Active Record·뷰 변경 전에 SQL-01~12를 적용한다. 결과에 업무 호출당 조회 범위, 반복 집계, 시험 검산과 분리한 측정값 또는 미측정 사유를 기록한다. 기존 실시간 검산의 탐지 범위와 차단 시점을 유지한다.

작업 시작 시 `docs/00-Development-Guide.md`와 `docs/40-tasks/PRJ-001-Prototype-Progress.md`를 직접 읽는다. 개발 방향은 해당 가이드, 작업 승인 범위는 개별 ADR/작업서를 따른다.

검증 구조 전환 시 [ADR-DEV-019](docs/30-decisions/ADR-DEV-019-SQL-Verification.md)와 [SV-01~05 작업서](docs/40-tasks/PRJ-001-SQL-Verification-Plan.md)를 먼저 읽는다. 첫 PR은 SV-01 계측과 회귀시험이다. 기존 검산 유지 규칙은 후속 승인으로 전환된 경로에 한해서만 변경한다.

## 화면 개발 표준

화면 작업 전에 [ADR-DEV-020](docs/30-decisions/ADR-DEV-020-UI-Stack.md)을 읽는다. Rails 8 + Hotwire(Turbo·Stimulus) + daisyUI(Tailwind CSS) + ViewComponent + AG Grid Community를 적용한다. 첫 공통 화면부터 ViewComponent로 작성하고 상태별 렌더링을 시험한다.

## 명령

Python 3.9 이상 필요. 프로젝트 루트에서 실행한다.

```powershell
# 최초 1회: 반입 ERD V1.2 검토본 생성 (docs/50-results/INBOUND-ERD-check-v1.2.md)
py -3 tools/inbound.py build

# 반입 작업 전후: 11개 소스·8개 엔터티 일치 확인
py -3 tools/inbound.py check

# 단위 테스트: 차단 조건 3종 검증
py -3 tools/test_inbound.py -v
```

```powershell
# A7 실행본 전체 검증 (app/prj001에서): 기존 시험 151건 + EX-007 + 원장·잔액 불변식. 실패 시 종료코드 1
ruby bin/check.rb            # Windows: check.cmd, 약 20초
ruby bin/check.rb --fast     # EX-007 + 불변식만, 약 3초
ruby bin/check.rb --list     # 단계 목록, --only a7,invariants 로 일부만 실행
```

`check` 실패 시 변경을 멈추고 오류와 경로를 보고한다. 검사 우회, 기준 해시 변경, 생성본 삭제·직접 편집은 금지한다.

## 현재 상태

목표 스택: Rails 8 + Hotwire (프로토타입 SQLite → 이후 PostgreSQL). 기본 WMS Prototype V1.0 개발 우선, 자동화 물류 확장은 이후. 설계 기준은 A7 V2.6 / 통합 ERD V2.3 / EX-007 V2.3. 반입 V1.2 승인 범위는 그대로이며 반출 V1.4 및 공통 물류작업의 미결 정책은 별도 확인한다. 구 ADR-001의 미결 항목은 역사 및 세부 결정 대상으로 보존한다.

Git `BusinessEngine/be`는 A8 V2.5 BE-001 예제이다. 독립 검토 C-1은 P01에서 해소했다. A7은 app/prj001에서 검토하고 docs/50-results/PRJ-001-REVIEW-003.md와 docs/40-tasks/PRJ-001-Prototype-Progress.md에서 SQLite 검증 결과와 남은 업무를 확인한다. A7 설계 검증과 실제 실행을 혼동하지 말 것. 기존 예제 ZIP은 실행 근거가 아니다. PostgreSQL / Rails 어댑터 / 동시성 / 대용량 실측은 미검증이다.

## 개발 하네스 규칙 (2026-12-17)

- 실행 소스는 `app/prj001`이다. `BusinessEngine/be`, `db001~003`, `app/prj001/db003`, `test/oracle_*.rb`는 과거 자료이므로 고치거나 새 구현의 입력으로 쓰지 않는다.
- 완료 기준은 `app/prj001`의 `ruby bin/check.rb` 통과다. 통과 결과를 결과 문서에 적고, 실행하지 않은 항목은 미검증으로 적는다. SQLite 통과는 PostgreSQL 잠금·동시성 통과가 아니다.
- `bin/a7.rb`, `bin/crosswalk.rb`는 커밋된 `results/`를 덮어쓴다. 결과 갱신이 작업 범위일 때만 실행한다.
- 트리거를 추가하지 않는다 (ADR-DEV-004에서 28개 기각). 영구 테이블·컬럼·인덱스·제약 변경과 `app/prj001/db/*.sql` 수정은 ADR과 사용자 승인 후에만 한다.
- 기존 실시간 검산(엔진 `verify`, `v_invariant_errors` 등)을 줄이거나 끄지 않는다. 테스트를 통과시키려고 기대값·검증 조건·허용 오차를 완화하지 않는다. EX-007 행 수가 바뀌면 원인과 승인 여부를 먼저 보고한다.
- 수량 비교는 ADR-DEV-005를 따른다: 소수 3자리 `ROUND(a-b,3)` 비교, SQLite 입력은 정수 12자리까지. 엔진은 BigDecimal로 읽는다.
- 반례·검토·성능 실험은 `app/labs/<작업>/`에 격리하고 `lab_` 테이블이나 메모리 DB만 쓴다. 업무 소스와 설계서는 검토 중 고치지 않는다.
- 검토 보고서는 `docs/70-review/claude/`에 둔다. ChatGPT 교차 검토는 `docs/70-review/chatgpt/`에 있다.
- 업무 정책은 승인된 ADR-DEV-003(POL-01~10), ADR-DEV-006, ADR-DEV-007 범위에서만 구현하고, 없는 정책은 질문으로 남긴다.

## P09 엔진 연결 규칙 (2026-12-17)

Rails API·화면에서 `app/prj001` 엔진을 부를 때 지킨다. 근거와 확인 방법은 [P09 작업 문서](docs/40-tasks/PRJ-001-P09.md)에 있다.

- E1 `authorize`, `approval`, `partial_policy`, `business_day`는 서버가 만든다. 요청 파라미터에서 받지 않는다. 실제 역할·증빙 검사 연결 전에는 실사·검수 처분 화면을 시험용으로만 연다.
- E2 엔진 호출을 `transaction`으로 감싸지 않는다(`OUTER_TRANSACTION`). 엔진 호출 시험은 transactional tests를 끈다.
- E3 `request_key`는 폼 생성 시 발급하고 재전송 때 그대로 보낸다. `REQUEST_CONFLICT`는 사용자에게 알린다.
- E4 엔진 사유 코드, `RecordNotFound`, SQLite BUSY를 한 곳에서 API 응답으로 바꾼다. BUSY만 같은 키로 제한 재시도한다.
- E5 SQLite는 기능 확인용이다. 동시성·성능 판정은 P07·P08(PostgreSQL)에서 한다.
- E6 (AUTH-04) `authorize:` 자리에는 요청마다 만든 정책 객체(`Wms::ExecutionPolicy`, 다섯 훅)를 넘긴다. user 모드에서 Proc를 엔진에 넘기지 않는다(Proc는 legacy 모드와 기존 시험 전용이며 엔진이 `Legacy`로 감싼다). 성공·재현 감사 행은 엔진 트랜잭션 안에서 쓰고, 거절 감사 행은 롤백 뒤 새 트랜잭션에서 쓴다. BUSY 재시도는 정책 객체를 새로 만든다. 권한 3표에 `REPLACE`·`DELETE`를 쓰지 않는다.
- 허용 범위 밖 실사 결과는 [ADR-DEV-008](docs/30-decisions/ADR-DEV-008-Count-Out-Of-Range.md)에 따라 `COUNT_VARIANCE`로 거절한다. 화면은 사유와 허용 범위를 보여 주고, 범위 밖 처리를 새로 구현하지 않는다.

`.claude/settings.json`의 훅이 이 규칙 일부를 자동 확인한다. DDL 폴더 수정, `CREATE TRIGGER`, 업무 코드의 스키마 변경 구문은 실행 전에 사용자 확인을 묻는다. `app/prj001`의 코드·설정·DDL을 고친 뒤에는 빠른 검사와 관련 시험이 돌고, 실패하면 결과가 Claude에게 돌아온다. 여러 파일을 한꺼번에 고칠 때는 `PRJ001_HOOK_TESTS=0`으로 끄고 마지막에 `bin/check.rb`를 실행한다. 훅은 Ruby만 쓰므로 Windows에서도 `ruby`가 PATH에 있으면 동작한다.

하네스 구성 (2026-12-17):

- **완료 명령은 하나다.** P09 Rails 앱 등 새 시험 묶음은 별도 명령을 만들지 말고 루트 `harness.yml`의 `suites`에 등록한다. `bin/check.rb`, 편집 훅(`watch` 경로), CI가 모두 이 파일을 읽는다. Rails 앱을 만들면 같은 작업에서 등록한다.
- Rails의 `db/migrate`, `db/schema.rb`, `rails db:migrate` 같은 명령도 영구 스키마 변경이므로 훅이 확인을 묻는다.
- CI: `.github/workflows/check.yml`이 PR과 main 푸시마다 SQLite와 PostgreSQL 16 작업을 분리해 실행한다. PM-02는 main 시험 결과를 위키에 집계한다. CI 실패는 병합 전에 원인을 고친다.
- 스킬(`.claude/skills`): `add-scenario`(시나리오·Action 추가), `counterexample-review`(격리 반례 검토), `write-adr`(ADR 기록), `review-report`(검토 보고서 형식).
- 서브에이전트(`.claude/agents`): `critical-reviewer`(파일 수정 없이 독립 검토), `test-writer`(시험만 작성, 업무 소스 수정 금지). 개발한 쪽의 자체 평가만으로 완료를 선언하지 않는다(DP-12).

## 문서 구조

`docs/`는 Obsidian 보관함이다. `[[이름]]` 링크는 폴더와 무관하게 파일명으로 연결되므로 파일명을 중복시키거나 바꾸면 링크가 깨진다. frontmatter의 `status`는 study(참고) → draft(제안) → approved(승인) → implemented(구현 근거 연결) / deprecated(대체됨)이다(`10-study/Guide.md`).

추적 흐름은 `INT-00x`(인터뷰, 10-study) → `REQ-00x`와 `TC-00x`(20-spec) → `JOB-00x`(40-tasks) → 결과(50-results, 양식은 `Result.md`)이며 번호가 서로 대응한다. 색인은 `20-spec/Trace.md`, 미결 쟁점은 `30-decisions/Decision.md`다.

현재 구현 경로는 개발 가이드 P01~P10을 따른다. 과거 TASK-001/002 및 JOB-002/007은 반입 설계의 추적 자료로 보존하고, 현행 작업에서 필요한 요구사항과 테스트만 연결한다. 이전 구현물을 확인하지 않고 중복 개발하지 않는다.

`PRJ-001-Obsidian-Review/`는 `docs/`의 복습 노트와 점검 결과를 복사한 묶음이다. 원본은 `docs/` 쪽이다.

## 도메인 모델의 큰 그림

- 현행 A7 설계는 `COMMAND_RECEIPT`, `WORK_EVENT`, `STOCK_LEDGER`, `STOCK_SLICE`, `STOCK_COMMITMENT`, `STOCK_AVAIL_CTRL`, `STOCK_HOLD`의 7개 엔진 테이블과 전체 28개 기본 업무 엔터티다. 별도 실습 제어 테이블은 업무 엔터티 수에 포함하지 않는다.
- `STOCK_SLICE`에 보유·할당 현재량을 유지한다. `STOCK_LEDGER`는 `ON_HAND_DELTA`와 `COMMITMENT_DELTA`를 구분하는 통합원장이다. 구 A8 원장 구조와 혼용하지 않는다. `WORK_EVENT.SOURCE_KEY`는 전역 사건키이며 원천시스템은 명령에서 조회한다.
- 명령당 다중 사건, 사건당 다중 leg를 지원한다. 보류 사건은 원장 0행을 허용한다. 명령·사건·원장·전표·현재량을 같은 로컬 트랜잭션으로 반영한다. 현재 잠금 규약의 성능 문제는 ADR 및 실제 동시성 시험 후 변경한다.
- 도착·검수는 확정 보유량을 늘리지 않는다. 반입확정, 분할 적치, 예약, 할당, 피킹, 반출, 보류·해제를 EX-007 V2.3에 맞춰 검증한다. 검수 잔량 등 업무 검증 책임은 해당 Action/서비스에 있다.
- 역사 ERD V0.1/V1.1 및 반입 승인 카드의 범위는 현행 통합 모델과 다르다. 기존 반입 검사기 입력은 임의 수정하지 않는다. 전체 모델에 대해 `docs/25-model/PRJ-001-Integrated-ERD-v2.3.md`와 개별 승인 범위를 함께 읽는다.
- 확장 사례는 `docs/60-extension/PRJ-001-Extension-Backlog.md`에 관리하고 고객 원본은 공개 Git에서 제외한다.

## 작업 기록

PRJ-001 작업을 마치면 [공통 지침](AGENTS.md)의 작업 기록 절차를 따른다. [작업 일지](docs/50-results/PRJ-001-Work-Log.md)에는 프로젝트에 필요한 요약과 증적만 기록한다.

## PM-03 · 작업 종료

변경 작업을 마칠 때 [공통 종료 절차](docs/40-tasks/PRJ-001-PM-03.md)를 적용한다. [개발현황](docs/wiki/프로젝트관리/개발현황.md)의 해당 과제에서 산출물·시험·독립 검토·승인·Git 상태를 근거별로 갱신한다. 위키 첫 화면의 PM-02 자동 구간은 보존한다. 읽기 전용 요청에는 파일을 변경하지 않는다.
