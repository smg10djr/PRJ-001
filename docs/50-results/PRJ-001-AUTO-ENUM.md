# AUTO-ENUM · 오케스트레이터 코드값 관리 변경

2026-12-19 · 기준 main 5b998ba88d15ca3c2c5ae173550b2d0d63d2b001 · [AUTO-01](../20-spec/automation/AUTO-01-v1.2.md) · [위키](../wiki/아키텍처/AI개발오케스트레이터.md)

사용자 결정에 따라 오케스트레이터의 고정 코드값에 PostgreSQL 네이티브 ENUM을 사용한다. V1.2 PDF에 남아 있는 varchar + CHECK 제안은 이 결정으로 대체한다. PRJ-001의 WMS 업무 테이블에는 적용하지 않는다.

## 테이블별 타입

[타입 정의 SQL](../../labs/auto03a_lease/enum_types.sql)에 허용값을 한 번만 정의한다. 같은 문자열이더라도 업무 의미가 다르면 별도 타입을 쓴다.

| 테이블 | 컬럼 → ENUM 타입 |
|---|---|
| DEV_TASK | status → dev_task_status, scenario_type → dev_scenario_type |
| TASK_APPROVAL | status → task_approval_status |
| DEV_RUN | status → dev_run_status, trigger_type → dev_trigger_type, fail_category → dev_fail_category |
| RUN_STEP | status → run_step_status, step_type → run_step_type, agent → run_agent, billing_mode → run_billing_mode, cost_kind → run_cost_kind |
| REVIEW_FINDING | status → review_finding_status, severity → review_severity, category → review_category |
| DECISION_REQUEST | status → decision_request_status, reason_code → decision_reason_code |

- [선점 시험 DDL](../../labs/auto03a_lease/fixture.sql)은 DEV_TASK, TASK_APPROVAL, DEV_RUN의 status에 실제 타입을 적용한다. 나머지 13개는 후속 물리 구현용 타입이다. 개발 DB에 기존 구조를 변환하는 마이그레이션을 실행하지 않았다.
- ENUM은 값의 소속만 검사한다. 허용 상태 간 전이는 상태 관리 코드가 검사한다. RUNNING과 선점 컬럼의 관계는 CHECK, 작업당 활성 승인 1건은 부분 유일 인덱스로 유지한다. ENUM 선언 순서로 전이 또는 심각도를 판단하지 않는다.
- task_code, 모델명, 질문별 chosen_option은 가변 식별자다. 임의 문자열인 Codex category는 기록 전 등록값과 대조하고 미등록 값은 자동 변환하지 않는다. 이 매핑은 실연동 단계에서 검증한다.
- run_billing_mode의 API는 과거 사용 이력 표현용이다. [구독 전용 계약](../../labs/auto03b_subscription/contracts/task.schema.json)의 SUBSCRIPTION 고정, API 예산 0 및 유료 전환 금지는 그대로 적용한다.
- 값 추가는 별도 버전의 DDL로 관리하고 커밋 후 새 값을 쓰는 코드를 배포한다. 기존 값 제거는 사용 중인 행과 참조 제약을 먼저 조사하고 변환 계획을 검토한다.

## 재현 결과

Python 3.12.16, psycopg 3.3.10, PostgreSQL 16.2 전용 시험 DB에서 AUTO_TEST_DSN을 지정하고 [시험 코드](../../labs/auto03a_lease/test_lease.py)를 실행했다. 각 스키마에 enum_types.sql → fixture.sql 순서로 적용하며 종료 후 해당 시험 스키마만 제거한다.

~~~sh
python labs/auto03a_lease/test_lease.py
python labs/auto03b_subscription/test_subscription.py
python docs/50-results/automation/check_contracts.py
python docs/50-results/automation/simulate.py
~~~

| 시험 | 기대 | 실제 |
|---|---|---|
| native_status_columns | 세 상태 컬럼의 실제 타입과 스키마 일치 | 통과 |
| all_enum_domains | 16종에 각각 미등록 값 입력 거부 | 통과 |
| wrong_domain_labels | 다른 업무의 값 및 소문자 상태 거부 | 통과 |
| distinct_types_even_for_same_label | 두 RUNNING 값의 타입 간 직접 비교 거부 | 통과 |
| non_enum_constraints | 선점 정보 누락 및 중복 ACTIVE 거부 | 통과 |
| [기존 선점 검증](PRJ-001-AUTO-03A-Lease.md) | 동시 선점·갱신·복구 등 11건 유지 | 통과 |

DB 시험 16건과 별도로 구독 모의 12건, 형식 검사 14건, 판정 모의 31건을 재확인했다. 독립 검토 및 운영 적용은 수행 전이다. [운영지침](../wiki/운영지침.md)과 [PM-03](../40-tasks/PRJ-001-PM-03.md)에 따라 설계·지도·현황·일지를 갱신했다.
