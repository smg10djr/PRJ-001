# AI 개발 오케스트레이터

**[경량 자동 개발 · MD 작업서와 오케스트레이터](../../40-tasks/lite/README.md)** · DB 없이 작업서 한 파일, 개발 담당·Codex 검토·시험 통과 판정

[지식 지도](../index.md) · [개발현황](../프로젝트관리/개발현황.md) · [현재 GitHub 자동화](GitHub-PM-01-04.md) · [시험 결과와 재현 방법](../../50-results/PRJ-001-AUTO-01-02-result.md)

## 2026-12-20 · 프로젝트 분리와 최신 문서

**[PRJ-002 최신 위키 · 접근 권한 필요](https://github.com/smg10djr/PRJ-002/blob/main/docs/wiki/index.md)** · [PRJ-002 첫 화면](https://github.com/smg10djr/PRJ-002/blob/main/README.md) · [연결 점검 결과](../../50-results/PRJ-001-GIT-04-result.md)

오케스트레이터 후속 개발은 PRJ-002 main에서 관리한다. 접근 권한이 있는 GitHub 계정으로 로그인해야 한다. 권한이 없으면 ‘찾을 수 없음’으로 표시될 수 있다. 두 프로젝트 모두 저장소의 Code → docs → wiki → index.md를 기준으로 한다.

아래 내용은 분리 전 PRJ-001에서 진행한 설계와 검증 기록이다. PRJ-001의 업무 코드와 CI에는 이번 문서 정리로 인한 변경이 없다.

## 초기 검증 기록

**2026-12-19 · 설계·모의시험 및 PostgreSQL 선점 검증 단계.** 사용자는 설계와 정책을 결정하고, 승인된 작업의 전달·개발·시험·검토·수정은 자동으로 이어 가는 것이 목표다. 현재 PRJ-001에서 동작하는 기존 CI와 구분한다. 실제 Claude·Codex 호출과 자동 PR 발행은 아직 연결하지 않았다.

## 초기 개인 개발 기준 · AUTO-03B

**Claude Code와 Codex를 구독 로그인으로 개인 PC에서 실행한다.** API 예산은 0이며 한도 초과 또는 인증 불명 시 PAUSED로 대기한다. 기존 서버·API 예산 예시는 과거 안이다. GitHub Actions는 기존 시험을 담당한다. 추가 크레딧 차감 방지를 위해 사용자가 두 계정의 설정과 잔액을 확인하기 전에는 실행하지 않는다.

[구독 전용 설정과 계약](../../../labs/auto03b_subscription/README.md) · [12건 모의시험](../../50-results/PRJ-001-AUTO-03B-Subscription.md)

| 찾아볼 내용 | 문서 | 도형 |
|---|---|---|
| AUTO-01 통합안 V1.2 | [설계서](../../20-spec/automation/AUTO-01-v1.2.md) · [PDF](../../20-spec/automation/AUTO-01-v1.2.pdf) | [ERD](../../20-spec/automation/AUTO-01-v1.2-ERD.png) · [상태 전이](../../20-spec/automation/AUTO-01-v1.2-States.png) |
| AUTO-02 실행안 V1.0 | [상세 설계](../../20-spec/automation/AUTO-02-v1.0.md) · [PDF](../../20-spec/automation/AUTO-02-v1.0.pdf) | [재검증 흐름](../../20-spec/automation/AUTO-02-Evidence.png) |

![승인부터 검토와 병합 대기까지](../../20-spec/automation/AUTO-02-Flow.png)

## 처음 제기한 문제와 대안 검토

아래는 대화의 질문과 답변을 주제별로 재구성한 기록이다. 검토 제안과 운영 승인은 구분한다.

### 왜 자동화를 시작했는가?

ChatGPT에서 분석한 지시를 Claude Code에 복사하고, 개발 결과를 다시 가져와 검토를 요청했다. 결함이 발견될 때마다 같은 전달 과정을 반복했다. 사용자가 집중하려는 일은 업무 규칙이 맞는지, 더 효율적인 설계가 있는지 검토하고 결정하는 것이다.

### 세 가지 구성 중 왜 C안을 검토했는가?

| 방식 | 장점 | 제약과 판단 |
|---|---|---|
| A. Windows와 PowerShell | 기존 PC와 CLI로 전달 자동화가 빠르다. | PC 가동에 의존한다. 최초 추천안이었다. |
| B. GitHub 중심 클라우드 실행 | PC가 꺼져도 이벤트로 시작할 수 있다. | 승인 버전과 재처리 이력은 따로 관리해야 한다. |
| C. 전용 오케스트레이터 | 사용자의 결정과 재승인, 실패·비용 이력을 추적할 수 있다. | 개발 부담을 줄이기 위해 Actions로 먼저 실증한다. |

C안 초기 구상은 Linux 서버 한 대에 Rails 8, PostgreSQL, Solid Queue, Hotwire, daisyUI를 두고 격리된 환경에서 작업하는 방식이었다. 별도 PRJ-002도 명칭 후보였다. WMS 개발 지연을 막기 위해 1~2주 동안 한 번에 한 작업만 실증하고 운영상의 병목이 드러난 부분만 이관하자는 방향으로 바뀌었다. 당시에는 미결이었고 이후 PRJ-002로 분리했다.

### 사람이 어디에서 개입하는가?

1. ChatGPT에서 설계 대안과 작업서를 검토한다. 채팅의 승인 문장만으로 GitHub에서 실행되지는 않는다. 권한 있는 사람이 작업서 버전, 기준 커밋, 수정 경로와 예산을 확정해야 한다.
2. Claude Code는 변경안을 작성하고 프로그램은 허용 범위를 검사한다. 기존 시험을 삭제하면 게시 전에 차단한다. 신규 테이블이나 정책 변경이 필요하면 선택지와 영향을 한 질문에 담는다.
3. CI와 Codex는 같은 병합 후보를 검증한다. AI는 지적과 근거를 내고 규칙이 재시도와 중단을 결정한다. 최종 병합은 사용자가 한다.

### Claude ERD 검토로 무엇이 바뀌었는가?

V1.0에서는 다섯 테이블만 있어 사용자의 답변을 저장할 곳이 없었다. V1.1에서 결정 요청을 추가했다. Claude 수정안과 대조한 V1.2는 여섯 테이블을 유지하며 작업 선점과 승인 관계를 정리했다.

![작업·승인·회차·단계·지적·결정 요청 관계](../../20-spec/automation/AUTO-01-v1.2-ERD.png)

- DEV_TASK에 작업 단위 선점과 세대 번호를 둬 이전 워커의 결과를 거절한다. TASK_APPROVAL은 작업당 활성 승인을 하나만 허용한다.
- DEV_RUN은 구현 회차, RUN_STEP은 회차 안의 실제 호출이다. Spring Batch의 JobExecution과 StepExecution에 대응해 이해할 수 있다.
- REVIEW_FINDING은 발견한 단계와 해결된 회차를 구분한다. DECISION_REQUEST에는 질문·선택지·답변을 기록한다. 새 승인은 SOURCE_DECISION_ID로 해당 질문을 참조한다.
- 예를 들어 Codex의 중대 지적을 Claude가 반박하면 OPEN 건수가 0이어도 병합하지 않는다. 사용자가 범위 변경을 선택하면 새 승인 아래 재검증한다.

### 수정과 비용을 어떻게 제한하는가?

제안 상한은 최초 구현 외 수정 총 3회, 컴파일 1회, 시험·회귀 합산 2회, 검토 2회다. 같은 승인에서 A → B → A가 나타나면 멈춘다. 개인 구독 모드에서는 유료 API로 전환하지 않는다. 기존 설계서의 금액과 SHA는 예시다.

### AUTO-02에서 발견한 실행상의 문제는?

[시험 실행기](../../../app/prj001/bin/check.rb)는 등록된 단계와 [시험 목록](../../../harness.yml)을 사용한다. 예시 폴더에 파일을 추가해도 실행을 보장할 수 없다. 신규 시험을 직접 실행하고 실제 시험·검증 수를 확인한 뒤 [기존 CI](../../../.github/workflows/check.yml)의 SQLite와 PostgreSQL 16 결과도 대조하도록 설계했다.

## 코드값 관리 · PostgreSQL ENUM

작업과 실행 회차의 상태는 각각 dev_task_status와 dev_run_status로 구분한다. 같은 RUNNING이라도 타입이 다르다. 등록값은 ENUM이 검사하고 상태 전이·선점 정보 일치·중복 승인은 별도로 검사한다. [16종 정의와 DB 시험 결과](../../50-results/PRJ-001-AUTO-ENUM.md)

## AUTO-03A · 왜 FOR UPDATE와 Lease를 함께 쓰는가?

FOR UPDATE SKIP LOCKED로 한 건을 선점하고 DEV_RUN 생성까지 짧게 커밋한다. 이후 소유자·세대·만료 시각으로 권한을 검사하고 별도 연결에서 Heartbeat를 갱신한다. 만료된 회차는 ABORTED, 작업은 BLOCKED로 격리한다. 락으로 이미 실행된 외부 AI 요청을 되돌릴 수 없으므로 증적 확인 전에 재호출하지 않는다. [구현과 PostgreSQL 16.2 시험 11건](../../50-results/PRJ-001-AUTO-03A-Lease.md)

**당시 남은 AUTO-03A 범위** 임시 Git 저장소에서 실제 diff, worktree, 신규 시험 실행과 장애 복구를 검증한다. 실사용 저장소 권한·외부 전송 범위·과금은 별도 결정 사항이다. 이번 기록으로 실행을 승인하거나 WMS 우선순위를 변경하지 않는다.
