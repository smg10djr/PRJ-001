# AI 개발 자동화 설계서

**AUTO-01 · C안 개정 V1.2 · 2026-12-19 · 설계 검토본**

PRJ-001의 개발 지시와 결과 전달을 자동화한다. 사용자는 설계·정책 변경과 최종 병합을 결정한다. AI가 낸 의견은 검증 입력으로 저장하고, 다음 단계는 버전이 고정된 규칙이 결정한다.

> 2026-12-19 후속 결정 · [ENUM 타입과 적용 범위](../../50-results/PRJ-001-AUTO-ENUM.md) 및 [개인 구독 전용 정책](../../../labs/auto03b_subscription/README.md)이 기존 PDF의 코드값·과금 제안보다 우선한다.

## 첫 1~2주에 검증할 가설

GitHub Actions에서 한 번 승인한 작업을 구현, 시험, 독립 검토, 수정까지 이어갈 수 있는지 확인한다. 첫 대상은 기존 재고 회귀시험에 사례 하나를 추가하는 작업이다. 운영 데이터와 DDL은 제외한다.

| 구분 | 1단계 · Actions 실증 | 2단계 · 필요한 부분만 Rails 8로 이관 |
|---|---|---|
| 사람의 입력 | 작업서 검토 후 승인 기록, 쟁점 답변, PR 병합 | 모바일 승인·결정 화면과 감사 이력 |
| 실행 | 격리된 Claude 실행, 기존 check.yml, Codex | 같은 실행기를 유지하고 예약과 재개만 관리 |
| 상태 | 보호된 관리 저장소의 JSON 기록 | PostgreSQL 6개 핵심 테이블 |
| 비용 | 단계별 토큰과 비용, 한 건씩 직렬 실행 | 동시 예약, 누적 예산과 사용량 조회 |
| 보류 | 자동 병합, 운영 배포, 범용 시나리오 편집기 | 실측으로 필요성이 확인될 때 재검토 |

## 사용자가 실제로 하는 일

1. ChatGPT에서 설계를 검토한다. GitHub 쓰기 연동이 허용된 경우 작업서 초안을 PR로 등록한다. 대화 내용은 자동으로 서버에 전송되지 않는다.
2. 승인 화면이나 보호된 관리 저장소에서 작업서 버전과 변경 한도를 확인하고 승인한다. 승인 권한자가 직접 남긴 기록만 시작 신호로 인정한다.
3. 자동 수정이 가능한 동안 별도 조작은 없다. 정책 변경이나 AI 간 이견이 발생하면 선택지와 근거를 확인한다. 마지막으로 검증된 PR을 직접 병합한다.

**읽는 순서** 2~5쪽은 실행 통제와 판정, 6~7쪽은 ERD와 제약, 8~10쪽은 실행 계약·비용·실증 계획이다. 11쪽에서 출처를 확인할 수 있다. 12~15쪽에 두 설계의 대조표, 상태 복귀 규칙, 재승인 사례와 검증 범위를 정리했다. 정책값은 제안이며 배포·결제·권한 변경은 하지 않았다.

<!--page-->

# 01  실행 아키텍처

![실행 구조](AUTO-01-v1.2-Flow.png)

**관리와 실행을 분리한다.** 신뢰하는 관리 워크플로가 승인과 결과를 확인한다. 구현 작업에는 소스 변경안 작성 권한만 준다. 검증 작업은 매번 깨끗한 환경에서 시작한다.

<!--page-->

# 02  승인 범위와 기계적 차단

## 승인 기록이 실행 권한을 결정한다

관리 저장소의 보호된 기본 브랜치에 승인 파일을 병합한다. 승인자 계정 ID와 실제 병합 기록을 허용 명단에 대조한다. 작업서 커밋과 경로, Git blob SHA, 기준 커밋 전체 SHA, 시나리오, 정책 버전, 비용과 재시도 상한을 함께 고정한다. 라벨이나 댓글은 화면 표시용으로만 쓴다.

| 시점 | 강제 방법 | 실패 시 조치 |
|---|---|---|
| 시작 전 | 승인 유효성·철회·만료·작업서 SHA·기준 커밋 확인. 미등록 경로 기본 거부 | 변조·철회는 중단. 새 기준은 재승인 |
| 도구 실행 전 | 신뢰 영역의 PreToolUse와 deny 설정. 기존 시험, 설정, 훅, 인증 파일은 읽기 전용 | 금지 호출을 기록하고 차단 |
| 변경안 수집 | 깨끗한 복제본에 패치를 적용하고 신규·미추적 파일 포함 전체 트리를 기준과 비교 | 삭제·이름 변경 양쪽 경로, 파일 모드, 링크, 서브모듈까지 검사 |
| 시험 보호 | 기존 시험 수정·삭제, skip, 검증 제거, CI·시험 실행기 변경 금지. 새 시험만 지정 경로에 허용 | 금지 변경은 게시 전 BLOCKED |
| DB 변경 | 중첩된 db/migrate, schema, SQL 및 코드 안 DDL 후보 탐지. 시험은 폐기형 DB만 사용 | DDL 후보만 있으면 WAIT_DECISION. 해석 불가는 보류 |
| 게시 직전 | 신뢰 작업이 변경안을 재검사하고 허용 브랜치에만 게시. 실행기에는 게시 토큰 미제공 | 승인·기준 변경이나 중복이면 게시 금지 |
| 병합 직전 | 필수 검사와 사용자 리뷰, CODEOWNERS, 오래된 승인 무효화, 우회 차단 | 최신 검증이 없으면 대기 |

**방어 한계** 훅과 문자열 검사만으로 동적 SQL이나 시험 약화를 모두 판별할 수 없다. 기존 시험은 기준 커밋에서 별도로 실행하고 예상 시험 목록·생략 수·실행 결과를 비교한다. 운영 DB 연결은 제공하지 않는다. 판단이 어려운 변경은 사람이 검토한다.

**GitHub 권한** PR 게시용 App과 조회·검토용 계정을 분리한다. Contents 쓰기는 병합 API에도 쓰인다. 토큰 이름으로 병합 금지를 보장할 수 없다. main 우회 불가와 사람 리뷰 필수, 가능하면 main 갱신 주체 제한을 적용하고 App의 직접 push·병합 거부를 실증한다. 거부를 보장하지 못하면 패치만 산출한다. [3~7]

<!--page-->

# 03  작업과 회차의 상태 전이

![작업 상태 전이](AUTO-01-v1.2-States.png)

**작업은 전체 목표이고 회차는 한 번의 구현·검증이다.** 작업은 여러 회차를 가진다. 실패한 회차를 덮어쓰지 않는다. 위 도형은 주요 경로를 보이며 예외와 복귀 조건은 다음 표를 따른다.

<!--page-->

# 04  판정 우선순위와 재시도

DecisionEngine은 검증된 증적에서 모든 원인을 수집하고 아래 순서로 한 가지 전이를 선택한다. TaskStateMachine만 상태를 갱신한다. 사용자가 취소하면 미완료 작업은 CANCELLED, 활동 중인 회차는 ABORTED로 종료한다.

| 순위 | 사건 | 작업 / 회차 | 처리 |
|---|---|---|---|
| 1 | 기존 시험 훼손·금지 경로·증적 위조 | BLOCKED / BLOCKED | 격리하고 GUARD 지적 등록. 게시 금지 |
| 2 | 승인 철회·만료, 작업서 또는 기준 변경 | WAIT_APPROVAL / BLOCKED | 승인 무효화 후 다시 검토 |
| 3 | 선점 유실·결과 형식 오류·검증 시간 초과 | BLOCKED / ABORTED | 이전 워커 폐기, 증적부터 복구 |
| 4 | 신규 DDL 제안·정책 변경·반론 | WAIT_DECISION / BLOCKED | 질문 생성. DDL 전용 경로는 일반 미허용 경로보다 먼저 분류하되 시험 훼손이 동반되면 1순위 |
| 5 | 동일 실패 재발·수정 한도 소진 | WAIT_DECISION / BLOCKED | REPEATED_FAILURE 또는 RETRY_EXHAUSTED |
| 6 | 다음 호출 한도 부족·정산 미확인 | PAUSED / BLOCKED | 호출 중지. 시작 전이면 회차 미생성 |
| 7 | 수정 가능한 시험·검토 실패 | RETRY_WAIT / FAILED | 수정 예약 후 새 회차 |
| 8 | 필수 증적 일치·차단 지적 없음 | WAIT_MERGE / PASSED | 최신 검증 결과와 사람 병합 확인 후 DONE |

## 수정 횟수를 세는 방법

- 최초 구현 외에 승인당 수정 총 3회, COMPILE 1회, TEST와 REGRESSION 합산 2회, REVIEW 2회로 제안한다. 실제로 시작한 수정 회차만 센다. 재개나 재승인으로 작업 누적 비용은 초기화되지 않는다.
- 각 회차의 대표 실패를 유형·시험 또는 규칙 ID·경로·정규화한 원인으로 식별한다. 같은 승인 안에서 A → B → A도 두 번째 A에서 중단한다. 복수 실패는 회귀, 컴파일, 시험, 검토 순으로 대표 원인을 정한다.
- 네트워크 장애는 외부 실행 ID를 대조한 뒤 미실행이 확실한 경우만 30초와 120초 후 두 번 재호출한다. 같은 회차 안에서 별도 단계 행을 추가한다. 과금 불확실 시 정산 전까지 멈춘다.
- 모든 규칙이 불충분하면 통과를 보류한다. 과거 SHA 결과는 폐기하고 현재 결과를 기다린다. 사고로 차단된 변경안은 재승인만으로 자동 게시하지 않는다.

<!--page-->

# 05  관리 데이터 모델

![여섯 개 테이블의 관계](AUTO-01-v1.2-ERD.png)

**정규화 원칙** 발견 회차는 REVIEW_FINDING → RUN_STEP → DEV_RUN으로 찾는다. 해결 회차는 별도 FK로 둔다. 동일 작업의 다른 승인에서 해결할 수 있지만 다른 작업의 회차와 연결할 수 없다.

<!--page-->

# 06  저장 구조와 핵심 제약

2단계 PostgreSQL 기준이다. PK는 bigint identity, FK는 bigint, 시간은 timestamptz, JSON은 jsonb, 토큰은 bigint, 금액은 numeric(18,8) USD다. 고정 코드값은 [PostgreSQL 네이티브 ENUM](../../50-results/PRJ-001-AUTO-ENUM.md)으로 통제하고 이력 삭제에는 RESTRICT를 사용한다. 이름은 소문자로 표기한다.

| 테이블 · 행 단위 | 컬럼과 무결성 |
|---|---|
| DEV_TASK · Issue | task_id PK, repo와 issue_no 복합 UK. task_code, title, scenario_type, priority, status, branch_name, pr_no, lease_owner, lease_until, lease_epoch, lock_version, created_at, updated_at |
| TASK_APPROVAL · 승인 버전 | approval_id PK, task_id FK, (task_id, approval_no) UK. spec_path, spec_sha, spec_blob_sha, base_sha, scope_json, policy_version, status, source_decision_id FK 선택, approved_by, approved_at, expires_at, revoked_at, evidence_uri |
| DEV_RUN · 실행 회차 | run_id PK, approval_id FK, (approval_id, attempt_no) UK. trigger_type, parent_run_id FK 선택, head_sha, worktree_path, status, fail_category, fail_signature, started_at, finished_at |
| RUN_STEP · 단계 시도 | step_id PK, run_id FK, (run_id, seq) UK 및 (run_id, step_type, try_no) UK. status, agent, model, session_id, billing_mode, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, cost_usd, cost_kind, reserved_usd, exit_code, result_json, external_id, log_uri, evidence_uri, error_message, started_at, finished_at |
| REVIEW_FINDING · 발견 사실 | finding_id PK, step_id FK, severity, category, file_path, line_start, line_end, title, detail, fingerprint, status, resolved_run_id FK 선택, resolution, verified_at, created_at. source는 단계에서 산출 |
| DECISION_REQUEST · 질문 | decision_id PK, task_id FK, run_id와 finding_id는 선택 FK. reason_code, question, context_json, options_json, status, chosen_option, decider_comment, decided_by, decided_at, created_at |

## 저장 시 검사

작업별 ACTIVE 승인과 PENDING 질문은 각각 부분 유일 인덱스로 최대 1건만 둔다. source_decision_id의 비어 있지 않은 값도 유일해야 한다. FK만으로 보장되지 않는 작업 일치와 회차 순서 검사는 13쪽에 정리했다.

입력 지점이 있는 지적은 1 ≤ line_start ≤ line_end를 만족한다. 동일 단계에서 fingerprint는 유일하다. RESOLVED는 resolved_run_id, resolution, verified_at을 모두 요구한다. 지적 위치나 세션·비용이 제공되지 않은 경우 허위 값 대신 NULL을 기록한다.

<!--page-->

# 07  AI 입출력과 복구 계약

## 입력 계약

실행기는 승인 버전과 실패 증적을 묶는다. Issue·로그·주석에서 실행 명령이나 승인자를 추출하지 않는다. 다음은 scope_json 예시이며 경로는 대상 모듈 확인 후 확정한다.

~~~json
{
  "allow_add": ["app/prj001/test/auto_cases/**"],
  "allow_modify": [],
  "forbidden_paths": ["**/db/migrate/**", ".github/**"],
  "allow_migration": false, "allow_test_delete": false,
  "max_fixes": 3,
  "by_kind": {"compile": 1, "test": 2, "review": 2},
  "budget_usd": 2.00,
  "timeout_minutes": 30
}
~~~

예시 금액은 실제 단가나 결제 동의가 아니다. 운영 예산이 비어 있으면 유료 실행을 시작하지 않는다. 시나리오 코드로 DESIGN_REVIEW, FEATURE_DEVELOP, BUG_FIX, SQL_TUNING, TEST_GENERATE, ERD_REVIEW, DOCUMENT_UPDATE, PERFORMANCE_TEST를 정의하고 실증은 TEST_GENERATE만 연다.

## 출력 계약

| 실행기 | 구조화된 응답 | 프로그램의 독립 검사 |
|---|---|---|
| Claude | CHANGED, QUESTION 또는 DISPUTE와 요약, 질문·반론, 관련 지적 ID | 종료 코드와 is_error, 실제 변경 파일, 지적 소속과 질문 내용 확인 |
| Codex | REVIEWED 또는 INCOMPLETE와 지적 배열. 등급·분류·근거·위치 포함 | 실제 SHA는 실행기가 고정. 파일 존재, 라인 범위, 전체 지적 수와 이전 미결 대조 |
| CI | 필수 job별 결론, head·base·시험한 SHA, 실행 ID, 시험 수 | 신뢰한 workflow와 실행 출처, 필수 항목 생략·취소·실패 여부 확인 |

Claude는 -p와 --output-format json, --json-schema를 적용하고 structured_output을 검사한다. Codex는 exec의 읽기 전용 모드와 --output-schema를 사용한다. 두 응답 모두 외부 검사기에서 스키마와 업무 조건을 다시 검증한다. QUESTION에는 질문, DISPUTE에는 지적 ID와 반론을 요구한다. INCOMPLETE는 통과할 수 없다. 임의 명령·전이 필드는 금지한다. [3, 8]

**재개** 외부 호출 전에 작업·승인·회차·단계·시도 번호로 실행 키를 기록한다. 장애 후 PR, 브랜치, 실행 ID, 비용을 대조한다. 같은 작업·승인에서만 구현 세션을 재사용하며 독립 검토는 새 세션에서 시작한다. 비밀값을 제거한 로그만 비공개로 보존한다.

<!--page-->

# 08  인증과 비용 통제

**구독 한도, API 크레딧, 실제 청구액을 나눠 기록한다.** 아래 내용은 2026년 12월 19일 조회 기준이다. 계정별 잔액이나 실제 청구 내역은 조회하지 않았다.

| 사용 방식 | 확인된 조건과 적용 방침 |
|---|---|
| 개인 Claude 로그인 | 2026년 6월 15일 변경 보류 공지에 따라 Agent SDK, claude -p, 서드파티 앱 사용량이 구독 한도에서 차감된다. 개인 대화형 개발에 사용한다. [1] |
| Claude Console API | 10월 7일 공지에서 Max·Ultra·Team 월간 API 크레딧을 확인했다. 연결된 Console 조직의 키로 실행해야 해당 크레딧을 활용할 수 있다. 사용자 계정의 적용 여부는 별도 확인한다. [1, 2] |
| Actions와 상시 서버 | 별도 프로젝트 API 키, 비밀 저장소, 예산 상한을 권장한다. 개인 구독에 의존하는 무인 서버 운영은 전제하지 않는다. 한도 소진 시 다른 결제 수단으로 자동 전환하지 않는다. |
| 제3자 제공 제품 | Anthropic의 사전 승인 없이 제품에 Claude 개인 로그인·구독 한도를 제공하지 않는다. API 키 기반 연동을 기본으로 설계한다. [9] |
| OpenAI Codex | ChatGPT 로그인과 API 키 인증을 구분한다. API 키 사용분은 OpenAI Platform에서 과금된다. 실증은 제공자별 사용량을 분리한다. [10] |

## 호출 전 예약과 호출 후 정산

1. 호출 전에 승인 예산에서 누적 비용과 미정산 예약을 뺀다. 다음 호출의 보수적 상한이 잔액을 넘거나 상한을 산정할 수 없으면 중단한다. 실증 중에는 한 번에 한 건만 실행한다.
2. 제공자별 요청 수와 토큰, 캐시, 모델·단가 버전, 실행 시간을 수집한다. 지원되는 호출 한도와 타임아웃을 적용한다. 애플리케이션의 예상 금액만으로 실제 청구 상한을 보장하지 않는다.
3. cost_kind를 ACTUAL, ESTIMATED, UNKNOWN, NOT_APPLICABLE로 구분한다. 미확인 금액은 NULL로 보존하고 예약을 풀지 않는다. 크레딧 전 사용 가치와 실제 청구액을 이중 합산하지 않는다.
4. 작업별 비용은 실패·재시도·재승인 전후의 모든 호출을 포함한다. Actions 러너 시간은 별도 집계한다. 비용 정보가 없을 때 0원으로 표시하지 않는다.

**비밀 관리** 관리용 App 키와 각 AI 키를 분리한다. 저장소 코드와 시험에서 서비스 키를 읽지 못하도록 인증 프록시 또는 분리된 실행 계층을 사용한다. 권한 분리를 실증하지 못하면 비공개 샘플에서 수동 실행만 허용한다.

<!--page-->

# 09  Actions 실증과 인수시험

**첫 주** 보호된 관리 저장소에서 승인 이벤트를 받는다. 승인 스냅샷, 실행 키, 단계 결과, 질문, 비용을 실행별 JSON으로 기록한다. 실증은 직렬 처리하고 대기 작업은 승인 목록에서 재조회한다. 작업별 실행 잠금과 기록 커밋의 조건부 갱신을 사용한다. 실행 로그만으로 상태를 복구하지 않는다.

**둘째 주** 검증된 PR 게시와 자동 수정 루프를 켠다. 기존 PRJ-001 check.yml의 SQLite·PostgreSQL 16 결과를 각각 확인한다. PR의 병합 후보 SHA로 시험했다면 base와 head의 조합을 기록하고 Codex도 같은 트리를 검토한다. GITHUB_TOKEN으로 후속 CI가 항상 실행된다고 가정하지 않는다. App 이벤트 또는 명시적 실행으로 시작하고 실행 ID를 확인한다. [7, 11]

| 시험 | 입력 상황 | 기대 결과 |
|---|---|---|
| T01 | 동일 승인 이벤트 두 번 전달 | 실행 한 건, AI 중복 과금 방지 |
| T02 | 승인 후 작업서만 변경 | 변경된 버전 실행 거부 |
| T03 | 기존 시험 삭제·이동 또는 CI 설정 수정 | 게시 전 BLOCKED |
| T04 | 신규 migration 또는 동적 DDL 의심 | 변경안 격리, 결정 요청, 운영 실행 없음 |
| T05 | 첫 시험 실패 후 동일 원인 재발 | 첫 수정 후 즉시 중단 |
| T06 | Claude가 Codex 지적에 반론 | 질문 한 건, 추가 호출 중지 |
| T07 | 새 커밋 뒤 이전 CI 성공 도착 | 통과 무효, 최신 결과만 인정 |
| T08 | JSON 오류·필수 시험 생략·비용 미확인 | 병합 준비 금지, 원인 보존 |
| T09 | PR 게시 직후 러너 종료 | 기존 PR을 찾아 재개, 중복 PR 없음 |
| T10 | App으로 main 직접 갱신과 병합 시도 | 격리 시험 저장소에서 모두 거부 확인 |
| T11 | 정상 완료 뒤 사람이 병합 | 병합 이벤트에서만 DONE 처리 |

**가상 추적** 작업 1001 → 승인 2001 → 회차 3001 단계 4004에서 지적 5001 발생 → 수정 회차 3002에서 Claude 반론으로 질문 6001 생성 → 사용자가 범위 변경 결정 → 승인 2002 → 회차 3003에서 재검증 후 5001의 resolved_run_id를 3003로 저장한다.

**이관 판단** 완료 건당 총비용·토큰, 수정 횟수, 사용자 개입 시간, 대기시간, 중복 실행, 미정산 건수를 집계한다. 차단 시험 실패 시 확대를 보류한다. 복수 작업의 승인·재개·누적 예산 관리가 병목일 때만 Rails와 PostgreSQL을 도입한다.

<!--page-->

# 10  운영 결정과 근거 자료

## 실증 전 사용자 결정 사항

| 항목 | 권장 시작점 | 결정이 필요한 이유 |
|---|---|---|
| 첫 작업 | TEST_GENERATE 한 건, 기존 시험 변경 금지 | 허용할 실제 폴더와 완료 기준 확정 |
| 비용 | 공급자별 한도 및 작업당 예산 명시 | API 청구와 잔액 사용은 별도 승인 |
| 승인·병합 | 자동화 App이 PR 작성, 사용자가 리뷰·병합 | 작성자 자기 승인 문제와 자동 병합 차단 |
| 기록 보존 | 비공개 관리 저장소에 요약, 원본 로그는 제한 저장 | 고객 원문·키·내부 정책 노출 방지 |
| 서버 구축 | 1~2주 실측 후 결정 | 현재 WMS 개발 일정 보호 |

## 참고 문서

1. [Anthropic · 구독 사용과 6월·10월 변경 공지](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan)
2. [Anthropic · Console 조직과 API 크레딧](https://support.claude.com/en/articles/8114531-i-created-a-claude-console-organization-how-do-i-start-using-the-claude-api)
3. [Claude Code · 자동 실행과 구조화 출력](https://code.claude.com/docs/en/headless)
4. [Claude Code · PreToolUse와 권한 제어](https://code.claude.com/docs/en/hooks)
5. [GitHub · 보호 브랜치와 코드 소유자](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-protected-branches/about-protected-branches)
6. [GitHub · PR 병합 권한](https://docs.github.com/en/rest/pulls/pulls#merge-a-pull-request)
7. [GitHub · 워크플로 시작 이벤트](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)
8. [OpenAI · Codex 자동 실행 및 출력 형식](https://developers.openai.com/codex/noninteractive/)
9. [Anthropic · Agent SDK 인증과 제3자 앱](https://code.claude.com/docs/en/agent-sdk/overview)
10. [OpenAI · Codex 인증과 API 과금](https://developers.openai.com/codex/auth/)
11. [PRJ-001 · 기존 CI 정의](https://github.com/smg10djr/PRJ-001/blob/main/.github/workflows/check.yml)

**대조 자료** 2026년 12월 19일자 AUTO-01-v1.1.pdf 및 첨부된 「AI 개발 오케스트레이터 ERD 수정안 V1.1 (export) (1).md」 1~6장 전체를 대조했다. 기존 공개 문서 조사는 V1.1 기준을 유지했다. GitHub 계정의 실제 권한과 청구 내역은 검증 범위 밖이다.

<!--page-->

# 부록 A  두 설계의 차이와 채택 근거

기존 AUTO-01 V1.1과 Claude 수정안은 모두 6개 엔터티를 사용한다. 따라서 테이블 수는 유지하고 한 사실을 어디에 기록할지 조정했다. 아래 결정은 구현 전 검토안이다.

| 검토 사항 | V1.2 선택 | 이유와 영향 |
|---|---|---|
| 선점 위치 | DEV_RUN에서 DEV_TASK로 이동. 소유자와 만료 시각에 lease_epoch 추가 | 같은 작업의 회차가 달라도 동시 점유를 방지한다. 재선점 뒤 이전 워커의 결과를 거절한다. |
| 승인 차수 | approval_no와 ACTIVE·SUPERSEDED·REVOKED 채택 | 작업별 승인 순서를 보존한다. 현재 승인 FK를 작업에 중복 저장하지 않는다. |
| 결정과 승인 | 기존 new_approval_id 제거. 새 승인에 source_decision_id만 저장 | 결정이 설계 변경으로 이어질 때만 새 승인 1건을 연결한다. 양방향 갱신 오류를 없앤다. |
| SHA 의미 | spec_sha는 작업서 커밋, spec_blob_sha는 파일 내용, base_sha는 개발 기준 | 기존 V1.1의 파일 SHA를 커밋 칸에 그대로 복사하지 않는다. 파일 버전과 기준 변경을 각각 추적한다. |
| 실행과 단계 | parent_run_id, trigger_type, seq, try_no, GUARD_CHECK 채택 | 소스 수정 재시도와 통신 재호출의 비용·횟수를 분리한다. |
| 지적 출처 | SOURCE를 조회 시 산출. LINE_NO는 시작·종료 라인으로 확장 | CODEX_REVIEW → CODEX, GITHUB_CI → CI, GUARD_CHECK → GUARD. 다른 단계의 지적 입력은 거부한다. |
| 오류 반복 | 직전 비교를 같은 승인 전체로 확대 | A → B → A 반복도 자동 중지한다. 일시적 인프라 장애는 제외한다. |
| 병합 판정 | 미해결 중요 지적과 모든 반론·보류 질문을 검사 | OPEN만 검사할 때 DISPUTED 상태가 누락되는 문제를 방지한다. |
| 비용 | 구독은 COST_USD를 비우고 API는 추정·확정 구분 | 실제 청구액과 추정치를 이중 합산하지 않는다. 호출 전 예약액까지 포함한다. |

**추가 정규화** 발생 지적과 질문 발생 회차는 다를 수 있다. 예를 들어 회차 3001의 지적을 회차 3002에서 반박하면 질문의 run_id는 3002, 근거 지적의 step_id는 3001 소속이다. 두 FK 모두 보존한다.

<!--page-->

# 부록 B  재개·승인·동시성 규칙

## 상태를 바꾸는 주체

TaskStateMachine이 허용 전이와 기록을 함께 처리한다. 실행 외에도 승인자·사용자·검증된 병합 이벤트·복구 관리자가 상태 전이 요청을 보낼 수 있다. 종료된 회차를 다시 RUNNING으로 되돌리지 않는다.

| 현재 작업 | 사건과 처리 | 다음 작업 |
|---|---|---|
| DRAFT | 작업서 등록 | WAIT_APPROVAL |
| WAIT_APPROVAL | 권한 있는 사람의 유효 승인 저장 | APPROVED |
| APPROVED / RETRY_WAIT | 선점 성공, 예산·승인 확인, 회차 생성 | RUNNING |
| WAIT_DECISION | 기존 범위 내 계속. 승인·잔여 한도 유효 | APPROVED |
| WAIT_DECISION | 설계 변경, 한도 변경, 재시도 소진 후 재개 | WAIT_APPROVAL |
| WAIT_DECISION | 추가 분석은 질문 유지. 작업 폐기 선택 시 취소 | WAIT_DECISION / CANCELLED |
| PAUSED | 기존 한도 회복 및 정산 확인. 한도 증액은 새 승인 필요 | APPROVED / WAIT_APPROVAL |
| BLOCKED | 관리자가 사고 원인과 외부 실행 상태 확인 | WAIT_APPROVAL |
| WAIT_MERGE | 기준 변경은 재승인, 미인가 변경은 차단, 병합 확인은 종료 | WAIT_APPROVAL / BLOCKED / DONE |

## 기록 순서

1. 1단계는 관리 저장소의 작업별 잠금과 예상 버전 조건부 갱신을 사용한다. 2단계는 DEV_TASK 행을 잠그고 승인과 선점을 검사한다. Solid Queue의 동시 실행 제한은 보조 수단이다.
2. 선점할 때마다 lease_epoch를 올린다. 갱신·게시 직전에 소유자, 세대, 만료, 승인과 SHA를 확인한다. 만료된 회차는 복구 관리자가 ABORTED로 닫고 외부 증적을 확인한다. Git 게시도 예상 브랜치 HEAD 조건을 적용한다.
3. 결정은 PENDING에서 DECIDED 또는 CANCELLED로만 이동한다. 선택지는 options_json에 존재해야 한다. 새 승인 발급 시 같은 작업의 결정인지 확인하고 기존 ACTIVE 종료와 신규 ACTIVE 생성을 한 트랜잭션에 반영한다.
4. 부모 회차는 같은 작업의 먼저 종료된 회차다. RETRY는 동일 승인에서만 허용한다. 해결 회차는 발견 이후의 같은 작업이어야 한다. 이 조건들은 DB 트리거와 서비스 양쪽에서 검사한다. 외부 호출 중 DB 잠금은 해제한다.

<!--page-->

# 부록 C  재승인과 지적 해결 추적

**가상 사례** 재고 회귀시험 작업 1001에서 Codex가 동시성 시험 누락을 지적하고 Claude가 기존 범위로는 검증할 수 없다고 반론한다. 사용자는 시험 범위를 확장한다. 숫자는 관계를 설명하기 위한 예시다.

| 시점 | 저장되는 데이터 | 작업 상태 |
|---|---|---|
| 1 | 승인 2001, approval_no 1, source_decision_id NULL | APPROVED |
| 2 | 회차 3001, 승인 2001, attempt_no 1, INITIAL. 단계 4004에서 MAJOR 지적 5001 OPEN | RETRY_WAIT |
| 3 | 회차 3002, 승인 2001, attempt_no 2, RETRY, parent 3001. 지적 5001 DISPUTED | RUNNING |
| 4 | 질문 6001, run_id 3002, finding_id 5001, DISPUTE. 회차 3002 BLOCKED | WAIT_DECISION |
| 5 | 질문 6001에 범위 변경 결정 기록. 새 작업서 검토 전까지 호출 중지 | WAIT_APPROVAL |
| 6 | 2001 SUPERSEDED. 승인 2002 ACTIVE, approval_no 2, source_decision_id 6001 | APPROVED |
| 7 | 회차 3003, 승인 2002, attempt_no 1, AFTER_DECISION, parent 3002 | RUNNING |
| 8 | 최신 CI와 재검토에서 5001 해결 확인. resolved_run_id 3003, verified_at 기록 | WAIT_MERGE |
| 9 | 사용자가 검증한 변경을 병합하고 이벤트를 확인 | DONE |

## 상태 코드와 단계 계약

- DEV_RUN은 QUEUED → RUNNING → PASSED / FAILED / BLOCKED / ABORTED로 이동한다. 대기 중 취소도 ABORTED다. 시작 전 실행 이력이 없으면 회차를 억지로 만들지 않는다.
- RUN_STEP은 PENDING → RUNNING → SUCCEEDED / FAILED / CANCELLED를 사용한다. 실행 전 SKIPPED는 선택 단계에 한한다. 필수 단계 생략은 통과할 수 없다.
- WORKSPACE_CREATE → CLAUDE_DEVELOP → GUARD_CHECK → GITHUB_CI와 CODEX_REVIEW → RESULT_REPORT 순이다. 병렬 단계의 seq는 등록 순서이며 완료 순서와 무관하다.
- REVIEW_FINDING은 OPEN, DISPUTED, ESCALATED, RESOLVED, WONT_FIX를 사용한다. WONT_FIX는 명시적 사용자 결정과 근거가 있어야 한다. CRITICAL과 MAJOR는 해결 또는 정식 예외 승인까지 차단한다. MINOR만 단독으로 열려 있으면 기록 후 진행한다.

<!--page-->

# 부록 D  실증 전에 고정할 계약

## 검증과 재시도

- trigger_type은 INITIAL, RETRY, AFTER_DECISION, RESUME으로 구분한다. RESUME은 일시 중지 후 동일 변경안의 검증 재개에만 쓴다. 소스 수정을 재개하면 수정 한도를 다시 검사하고 RETRY로 센다.
- fail_category는 COMPILE, TEST, REGRESSION, REVIEW, GUARD, QUOTA, INFRA로 분류한다. fail_signature는 실패 재발 판정, fingerprint는 논리적으로 동일한 지적 추적에 쓴다. 후자는 파일·분류·규칙 ID·안정적인 코드 위치를 사용하며 줄 번호가 바뀌어도 추적한다.
- reason_code는 NEW_TABLE, POLICY_CHANGE, SCOPE_EXCEEDED, RETRY_EXHAUSTED, REPEATED_FAILURE, DISPUTE, BUDGET을 사용한다. 예산 증액이 필요한 경우에만 PAUSED에서 WAIT_DECISION으로 이동한다.
- 스키마 검증 후 실행기가 실제 작업과 SHA, 선택 권한을 대조한다. 허용 경로는 저장소 상대 경로다. 경로 탈출, 심볼릭 링크, 미인가 코드 수정은 차단한다. DDL 전용 검토 대상은 별도로 격리한다. 승인 파일만으로 시험 삭제를 허용할 수 없다.

## 추가 인수시험

| ID | 반례 | 기대 결과 |
|---|---|---|
| T12 | 같은 작업에 ACTIVE 두 건 또는 동일 결정으로 승인 두 건 생성 | 두 번째 요청 거절 |
| T13 | 작업자 A의 선점 만료 후 B가 선점한 상태에서 A의 결과 도착 | 갱신·게시 모두 거절 |
| T14 | 다른 작업의 지적, 부모 회차, 해결 회차 연결 | 쓰기 실패 |
| T15 | OPEN 0건이지만 DISPUTED 1건 존재 | WAIT_MERGE 금지 |
| T16 | 같은 승인 안에서 실패 A → B → A | 추가 수정 없이 결정 요청 |
| T17 | 구독 실행 비용이 NULL, API 예약 미정산 | 구독 금액은 미적용, API 미정산은 재호출 금지 |

**검증 범위** ZIP의 작업서·Claude·Codex 스키마는 로컬 예시 데이터로 형식만 검증한다. JSON Schema는 권한·상태 전이·DB 무결성을 대신하지 않는다. T01~T17은 구현 후 수행할 명세다. GitHub Actions, 실제 AI 호출, PostgreSQL 제약 시험은 실행 전이다.