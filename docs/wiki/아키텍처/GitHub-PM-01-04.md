# GitHub 입문과 PRJ-001 프로젝트 관리 아키텍처

[종합 현황판](../index.md) · [개발현황](../프로젝트관리/개발현황.md) · [AI 개발 오케스트레이터 설계](AI개발오케스트레이터.md)

> 2026-12-19 대화 기록. 공개용으로 실명과 고객 기관명을 일반화했다. CI #144와 PR 상태는 설명 당시 기준이다. PM-05~10은 제안이다.

**질문**

어떻게 개발했는지?? 아키텍처는 어떻게 구성 한건지?? 알려주세요 GitHub 쪽은 잘 모릅니다

---

**답변**

이번에 개발한 **PRJ-001 프로젝트 관리 시스템(PM-01~04)**을 처음부터 설명드리겠습니다.

기존에 사용하셨던 Java, Spring Batch, Oracle 환경과 비교해서 설명하면 이해하기 쉬울 것 같습니다.

이번 시스템의 특징은 **별도의 웹서버나 프로젝트 관리용 DB를 구축하지 않고 GitHub가 제공하는 기능과 Python, ChatGPT를 조합해서 개발했다는 것**입니다.

# 1. 전체 시스템 아키텍처

```mermaid
flowchart TD
    A[PL] --> B[ChatGPT]
    A --> C[Claude Code]

    B --> D[설계 및 독립 검토]
    C --> E[소스 개발 및 테스트]

    D --> F[GitHub 저장소]
    E --> F

    F --> G[GitHub Actions]
    G --> H[SQLite 테스트]
    G --> I[PostgreSQL 테스트]

    H --> J[Python 자동 집계 프로그램]
    I --> J

    K[30분 주기 스케줄러] --> J

    J --> L[위키 종합 현황판]

    F --> M[ChatGPT 일일 보고]
    L --> M

    M --> N[매일 오전 8시 PL 보고]

    style F fill:#26364a,color:#fff
    style J fill:#2563eb,color:#fff
    style L fill:#16803c,color:#fff
    style N fill:#d97706,color:#fff
```

크게 다섯 가지 구성요소로 이루어져 있습니다.

| 구성요소 | 역할 | 사용 기술 |
|---|---|---|
| GitHub Repository | 소스 및 문서 저장 | Git |
| GitHub Actions | 자동 실행 환경 | YAML, Linux |
| 테스트 시스템 | 개발 결과 자동 검증 | Ruby, Rails, SQLite, PostgreSQL |
| 프로젝트 현황판 | 개발상태 집계 및 표시 | Python, Markdown |
| 일일 보고 시스템 | 개발 결과 분석 및 보고 | ChatGPT 예약 작업 |

# 2. GitHub란 무엇인가?

기존 SI 프로젝트에서는 일반적으로 다음과 같은 시스템을 사용하셨을 것입니다.

| 기존 SI 개발 환경 | 현재 PRJ-001 환경 |
|---|---|
| SVN | Git |
| SVN 서버 | GitHub Repository |
| 개발 브랜치 | Git Branch |
| 소스 형상관리 | GitHub Commit |
| 소스 검토 요청 | Pull Request |
| Jenkins | GitHub Actions |
| Spring Batch | Python 집계 프로그램 |
| Cron / Quartz | GitHub Actions Schedule |
| JUnit | Ruby Minitest |
| Confluence | Markdown 위키 |
| Redmine / Jira | GitHub Issues 및 프로젝트 위키 |
| 일일 업무보고 | ChatGPT 자동 보고 |

GitHub는 소스 형상관리부터 자동 테스트, 업무 관리, 문서 관리까지 연결할 수 있는 개발 플랫폼입니다.

## GitHub에서 반드시 알아야 하는 용어

| 용어 | 의미 |
|---|---|
| Repository | 프로젝트 전체 저장소 |
| Main | 기준이 되는 주 브랜치 |
| Branch | 독립적으로 작업하는 개발 공간 |
| Commit | 변경 내용을 하나의 버전으로 저장 |
| Push | 로컬 커밋을 원격 저장소에 전송 |
| Pull | 원격 변경사항을 가져와 로컬에 통합 |
| PR | 개발한 내용을 기준 브랜치에 반영해 달라는 요청 |
| Merge | 브랜치의 변경사항을 통합 |
| Actions | 프로그램을 자동으로 실행하는 기능 |
| Workflow | 자동 실행 작업의 정의 |
| Runner | 프로그램을 실제로 실행하는 컴퓨터 |
| CI | 소스 변경 시 자동으로 빌드하고 검증하는 과정 |

---

# 3. Claude Code가 개발하면 어떤 일이 발생하는가?

예를 들어 Claude Code가 SV-05 업무를 개발한다고 가정하겠습니다.

```mermaid
flowchart TD
    A[main 기준 소스] --> B[SV-05 개발 브랜치 생성]
    B --> C[Claude Code 개발]
    C --> D[Commit]
    D --> E[Push]
    E --> F[Pull Request 생성]
    F --> G[자동 테스트]
    G --> H{테스트 통과}
    H -->|실패| C
    H -->|성공| I[독립 검토]
    I --> J{검토 결과}
    J -->|수정 필요| C
    J -->|승인| K[main 병합]
    K --> L[main 자동 테스트]
    L --> M[위키 자동 갱신]
```

위 그림은 권장 개발 절차입니다. 현재 독립 검토와 사용자 승인은 작업 규칙으로 관리하며 GitHub에서 모든 병합을 강제로 차단하도록 설정한 상태는 아닙니다.

### 실제 사례

현재 P08 대용량 성능 설계가 이와 비슷한 상태입니다.

| 항목 | 내용 |
|---|---|
| Repository | PRJ-001 |
| 기준 브랜치 | main |
| 작업 브랜치 | p08-design |
| PR 번호 | #40 |
| 개발 내용 | 대용량 성능 측정 설계 |
| 독립 검토 | 수정 후 재검토 권고 |
| 병합 | 미완료 |

[실제 PR #40 열어보기](https://github.com/smg10djr/PRJ-001/pull/40)

---

# 4. 실제 개발한 소스는 어디에 있는가?

[PRJ-001 GitHub 저장소 열기](https://github.com/smg10djr/PRJ-001)

이번 프로젝트 관리 시스템과 관련된 주요 파일입니다.

| 파일 | 역할 |
|---|---|
| [check.yml](https://github.com/smg10djr/PRJ-001/blob/main/.github/workflows/check.yml) | WMS 자동 테스트 실행 |
| [pm02.yml](https://github.com/smg10djr/PRJ-001/blob/main/.github/workflows/pm02.yml) | 현황판 자동 실행 및 스케줄 관리 |
| [dashboard.py](https://github.com/smg10djr/PRJ-001/blob/main/app/pm02/dashboard.py) | 개발현황 집계 프로그램 |
| [test_dashboard.py](https://github.com/smg10djr/PRJ-001/blob/main/app/pm02/test_dashboard.py) | 집계 프로그램 단위 테스트 |
| [check.rb](https://github.com/smg10djr/PRJ-001/blob/main/app/prj001/bin/check.rb) | WMS 통합 테스트 실행기 |
| [harness.yml](https://github.com/smg10djr/PRJ-001/blob/main/harness.yml) | 테스트 대상 등록 및 관리 |
| [index.md](https://github.com/smg10djr/PRJ-001/blob/main/docs/wiki/index.md) | 종합 현황판 화면 |
| [AGENTS.md](https://github.com/smg10djr/PRJ-001/blob/main/AGENTS.md) | ChatGPT·Codex 작업 지침 |
| [CLAUDE.md](https://github.com/smg10djr/PRJ-001/blob/main/CLAUDE.md) | Claude Code 작업 지침 |

이 중에서 핵심은 **check.yml, pm02.yml, dashboard.py** 세 개입니다.

# 5. GitHub Actions — 자동 실행 시스템

가장 먼저 이해해야 하는 기능입니다.

기존 SI 프로젝트에서 Spring Batch를 사용하실 때 다음과 같은 구조를 사용하셨을 것입니다.

```mermaid
flowchart LR
    A[스케줄러] --> B[job.xml]
    B --> C[Tasklet]
    C --> D[Service]
    D --> E[MyBatis SQL]
```

이번 GitHub에서는 다음과 같이 구성했습니다.

```mermaid
flowchart LR
    A[GitHub Schedule] --> B[pm02.yml]
    B --> C[Linux Runner]
    C --> D[dashboard.py]
    D --> E[GitHub API]
```

개념적으로 상당히 유사합니다.

| Spring Batch | GitHub Actions |
|---|---|
| job.xml | pm02.yml |
| Job | Workflow |
| Step | Job / Step |
| Tasklet | Python 실행 프로그램 |
| Scheduler | schedule |
| 실행 서버 | Runner |
| 배치 실행 이력 | Actions 실행 이력 |
| 업무 로그 | Job Logs |

## 5.1 실제 스케줄 설정

[pm02.yml 실제 소스](https://github.com/smg10djr/PRJ-001/blob/main/.github/workflows/pm02.yml)

```yaml
name: PM-02 dashboard

on:
  workflow_run:
    workflows: [check]
    types: [completed]

  schedule:
    - cron: '23,53 * * * *'

  workflow_dispatch:
```

여기에 세 가지 실행 조건을 등록했습니다.

### ① 업무 테스트 종료 시 실행

```yaml
workflow_run:
  workflows: [check]
  types: [completed]
```

`check`라는 자동 테스트가 종료되면 실행됩니다. 추가 조건으로 main 브랜치에 Push된 실행만 집계하도록 제한했습니다.

### ② 30분마다 실행

```yaml
schedule:
  - cron: '23,53 * * * *'
```

| 시간 | 실행 |
|---|---|
| 08:23 | 실행 |
| 08:53 | 실행 |
| 09:23 | 실행 |
| 09:53 | 실행 |
| 10:23 | 실행 |

하루 48회 정기 실행되도록 설정했습니다. 실제 시작 시간은 GitHub 실행 대기 상황에 따라 달라질 수 있습니다.

### ③ 수동 실행

```yaml
workflow_dispatch:
```

필요할 때 사용자가 직접 프로그램을 실행할 수도 있습니다.

[PM-02 수동 실행 및 실행 이력](https://github.com/smg10djr/PRJ-001/actions/workflows/pm02.yml)

해당 화면에서 `Run workflow` 버튼을 이용하면 됩니다.

---

# 6. 프로그램은 어느 서버에서 실행되는가?

이 부분이 기존 SI 개발 방식과 상당히 다른 부분입니다.

현재 별도로 구축한 Linux 운영 서버가 없어도 됩니다.

실제 설정에 다음과 같이 작성되어 있습니다.

```yaml
runs-on: ubuntu-latest
```

GitHub가 실행 환경을 제공합니다.

```mermaid
flowchart TD
    A[스케줄 또는 소스 변경] --> B[GitHub Actions]
    B --> C[Ubuntu 실행 환경 할당]
    C --> D[GitHub 소스 다운로드]
    D --> E[Python 또는 Ruby 실행]
    E --> F[실행 결과 저장]
    F --> G[로그 보관]
    G --> H[실행 환경 종료]
```

따라서 다음과 같은 상황에서도 실행됩니다.

- 사용자님 PC가 꺼져 있어도 실행
- Claude Code가 종료되어 있어도 실행
- ChatGPT를 사용하지 않고 있어도 실행
- 새벽이나 주말에도 실행

GitHub Actions의 사용량 한도와 저장소 설정에는 영향을 받습니다.

---

# 7. PM-02 Python 집계 프로그램은 어떻게 개발했는가?

[dashboard.py 실제 소스 열기](https://github.com/smg10djr/PRJ-001/blob/main/app/pm02/dashboard.py)

이 프로그램은 기존에 개발하셨던 **재고대사 배치 프로그램과 유사한 처리 구조**를 가지고 있습니다.

## 7.1 전체 처리 흐름

```mermaid
flowchart TD
    A[dashboard.py 실행] --> B[GitHub API 호출]
    B --> C[최근 CI 조회]
    B --> D[PR 목록 조회]
    B --> E[커밋 이력 조회]

    C --> F[테스트 로그 분석]
    F --> G[테스트 건수 집계]

    D --> H[진행 및 병합 상태 집계]
    E --> I[최근 변경사항 추출]

    G --> J[Markdown 현황판 생성]
    H --> J
    I --> J

    J --> K[기존 index.md 읽기]
    K --> L{변경사항 존재}
    L -->|있음| M[파일 수정 및 Git 커밋]
    L -->|없음| N[종료]
```

## 7.2 Python 프로그램의 함수 구조

| 함수 | 역할 | Java 개발 관점 |
|---|---|---|
| `api()` | GitHub 데이터 조회 | 외부 API 호출 Service |
| `counts()` | 테스트 로그 분석 | 문자열 파싱 및 집계 |
| `summary()` | 테스트 결과 요약 | 집계 Service |
| `title()` | 제목 정제 | 공통 문자열 처리 |
| `block()` | Markdown 현황판 생성 | 화면 데이터 생성 |
| `replace()` | 기존 현황판 일부 교체 | UPDATE 처리 |
| `collect()` | 전체 처리 제어 | Tasklet 또는 Service |

실제 프로그램은 다음과 같은 형태로 시작합니다.

```python
if __name__ == "__main__":

    old = INDEX.read_text(encoding="utf-8")

    new = replace(old, collect())

    if new != old:
        INDEX.write_text(new, encoding="utf-8")
```

Java로 개념을 표현하면 다음과 같습니다.

```java
public void execute() {

    String oldContent = readWiki();

    String dashboard = collect();

    String newContent =
        replace(oldContent, dashboard);

    if (!oldContent.equals(newContent)) {
        writeWiki(newContent);
    }
}
```

기존 내용과 새로운 내용을 비교해 변경된 경우에만 파일을 수정합니다.

재고대사에서 전체 데이터를 매번 UPDATE하지 않고 변경된 데이터만 UPDATE하는 것과 유사합니다.

---

# 8. GitHub 데이터를 어떻게 조회하는가?

현재 현황판 집계용 데이터베이스를 별도로 만들지 않았습니다.

GitHub가 관리하는 데이터를 GitHub API를 통해 조회합니다.

| 조회 대상 | 실제 사용 API 경로 |
|---|---|
| 최신 테스트 실행 | `actions/workflows/check.yml/runs` |
| 테스트 작업 목록 | `actions/runs/{id}/jobs` |
| 테스트 로그 | `actions/jobs/{id}/logs` |
| 진행 중인 PR | `pulls?state=open` |
| 종료된 PR | `pulls?state=closed` |
| 최근 커밋 | `commits?sha=main` |

기존 Oracle 업무로 비유하면 다음과 같습니다.

| 가상의 업무 테이블 | 실제 GitHub 데이터 |
|---|---|
| TB_PROJECT | Repository |
| TB_SOURCE_HISTORY | Commits |
| TB_CHANGE_REQUEST | Pull Requests |
| TB_BATCH_EXECUTION | Workflow Runs |
| TB_BATCH_STEP | Jobs |
| TB_BATCH_LOG | Job Logs |

위 테이블명은 이해를 돕기 위한 예시입니다.

실제 Python에서는 GitHub CLI인 `gh`를 호출합니다.

```python
cmd = [
    "gh",
    "api",
    "repos/" +
    os.environ["GITHUB_REPOSITORY"] +
    "/" + path
]

data = subprocess.check_output(cmd)
```

쉽게 표현하면 Java에서 `RestClient`나 `WebClient`를 이용하여 외부 시스템의 REST API를 호출하는 방식입니다.

# 9. 테스트 563건은 어떻게 집계하는가?

현재 GitHub 테스트 로그에는 다음과 같은 결과가 기록됩니다.

실제 실행 로그 예시입니다.

```text
PASS a7
154 runs, 2159 assertions, 0 failures, 0 errors, 0 skips

PASS rails
225 runs, 6208 assertions, 0 failures, 0 errors, 0 skips

PASS pg_engine
46 runs, 675 assertions, 0 failures, 0 errors, 0 skips
```

Python이 이 로그를 정규표현식으로 분석합니다.

```python
COUNT = re.compile(
    r"(\d+) runs, "
    r"(\d+) assertions, "
    r"(\d+) failures, "
    r"(\d+) errors, "
    r"(\d+) skips"
)
```

분석 결과를 합산하면 다음과 같습니다.

| 시험 영역 | 실행 건수 |
|---|---:|
| A7 재고 엔진 | 154 |
| 수량 정밀도 | 5 |
| 재고예약 | 7 |
| 일재고 | 9 |
| 재검산 | 7 |
| 재고실사 | 16 |
| Rails | 225 |
| 권한관리 | 13 |
| SV-01 | 18 |
| SV-02 | 7 |
| SV-03 | 36 |
| PostgreSQL 엔진 | 46 |
| PostgreSQL Rails | 20 |
| **합계** | **563** |

로그가 누락되거나 형식이 변경되면 잘못된 합계를 표시하지 않도록 `전체 건수 미확인`으로 처리합니다.

현재 위키에 표시된 [CI #144 실행 결과](https://github.com/smg10djr/PRJ-001/actions/runs/50364525954)를 직접 확인하실 수 있습니다.

참고로 563건은 테스트 실행 건수이며, 고유한 업무 시나리오 563개를 의미하지는 않습니다.

---

# 10. 위키 화면은 어떻게 개발했는가?

현재 위키는 별도 HTML 화면이나 Rails 화면으로 개발하지 않았습니다.

**Markdown 파일을 GitHub가 화면으로 변환해서 보여주는 구조**입니다.

[실제 위키 파일 index.md](https://github.com/smg10djr/PRJ-001/blob/main/docs/wiki/index.md)

이 파일 내부에는 다음과 같은 구조가 있습니다.

```markdown
# PRJ-001 지식 지도

## 프로젝트 종합 현황판

<!-- PM-02 START -->

자동 집계 프로그램이 작성하는 영역

<!-- PM-02 END -->

### 업무별 판단과 다음 작업

ChatGPT와 Claude Code가 작성하는 영역
```

이렇게 영역을 구분한 이유가 중요합니다.

| 영역 | 관리 담당 |
|---|---|
| 테스트 건수 | Python 자동 집계 |
| 성공 및 실패 | Python 자동 집계 |
| 최근 커밋 | Python 자동 집계 |
| PR 현황 | Python 자동 집계 |
| 설계 판단 | ChatGPT |
| 개발 진행상태 | Claude Code·ChatGPT |
| 업무 승인 | 사용자님 |

Python 프로그램이 실행되더라도 `PM-02 START`와 `PM-02 END` 사이만 변경합니다.

기존에 작성한 업무 분석과 설계 판단은 그대로 보존됩니다.

또한 Markdown을 사용하기 때문에 동일한 문서를 Obsidian에서도 활용할 수 있습니다.

# 11. PM-03은 어떻게 구현했는가?

PM-03은 AI 에이전트의 작업 규칙을 표준화한 것입니다.

```mermaid
flowchart TD
    A[사용자 업무 지시] --> B[ChatGPT]
    A --> C[Claude Code]

    B --> D[AGENTS.md]
    C --> E[CLAUDE.md]

    D --> F[PM-03 공통 작업 종료 절차]
    E --> F

    F --> G[작업 결과서]
    F --> H[위키 개발현황]
    F --> I[전체 진행표]
    F --> J[작업 일지]

    G --> K[GitHub 반영]
    H --> K
    I --> K
    J --> K
```

### 실제 적용 파일

- [AGENTS.md](https://github.com/smg10djr/PRJ-001/blob/main/AGENTS.md)
- [CLAUDE.md](https://github.com/smg10djr/PRJ-001/blob/main/CLAUDE.md)
- [PM-03 공통 종료 절차](https://github.com/smg10djr/PRJ-001/blob/main/docs/40-tasks/PRJ-001-PM-03.md)

예를 들어 Claude Code가 SV-05 개발을 마치면 다음 내용을 기록하도록 했습니다.

| 항목 | 기록 예시 |
|---|---|
| 과제 | SV-05 |
| 산출물 | PostgreSQL 성능 측정 프로그램 |
| 시험 | 실행 환경 및 실제 측정 결과 |
| 독립 검토 | ChatGPT 검토 대기 |
| 승인 | 성능 측정 범위 승인 |
| Git | 작업 브랜치 및 PR |
| 다음 담당 | ChatGPT 독립 검토 |

현재는 AI가 준수해야 하는 개발 규칙입니다. 규칙을 지키지 않았을 때 자동으로 병합을 차단하는 검증 프로그램은 아직 없습니다.

이 부분이 이전에 말씀하셨던 **AI 개발 하네스(Harness)**의 구성요소 중 하나입니다.

---

# 12. PM-04 매일 오전 8시 보고는 어떻게 구현했는가?

PM-04는 GitHub Actions와 별도로 ChatGPT 예약 작업을 사용했습니다.

```mermaid
flowchart TD
    A[매일 오전 8시] --> B[ChatGPT 예약 작업 실행]
    B --> C[GitHub 저장소 조회]

    C --> D[커밋·PR 분석]
    C --> E[자동 테스트 분석]
    C --> F[설계서·검토서 분석]
    C --> G[위키·미결사항 분석]

    D --> H[개발 진행상태 종합 판단]
    E --> H
    F --> H
    G --> H

    H --> I[PL 일일 개발 보고]
```

PM-02와 PM-04의 역할을 분리했습니다.

| 구분 | PM-02 | PM-04 |
|---|---|---|
| 실행 환경 | GitHub Actions | ChatGPT |
| 실행 주기 | 30분 및 CI 종료 후 | 매일 오전 8시 |
| 구현 기술 | Python | AI 에이전트 |
| 주요 업무 | 정형 데이터 집계 | 개발 상태 종합 분석 |
| 테스트 건수 집계 | 가능 | 확인 |
| 설계 문제 판단 | 미지원 | 가능 |
| 우선순위 추천 | 미지원 | 가능 |
| 사용자 승인사항 도출 | 미지원 | 가능 |
| 결과 저장 | GitHub 위키 | ChatGPT 보고 |

현재 예약이 활성화되어 있는 것도 다시 확인했습니다.

---

# 13. 사용자님이 GitHub에서 알아야 하는 화면 5개

처음부터 GitHub의 모든 기능을 공부하실 필요는 없습니다.

우선 다음 다섯 개 화면만 익히시면 됩니다.

| 순서 | 화면 | 확인 목적 |
|---|---|---|
| 1 | [종합 현황판](https://github.com/smg10djr/PRJ-001/blob/main/docs/wiki/index.md) | 전체 개발 진행상황 |
| 2 | [Code](https://github.com/smg10djr/PRJ-001) | 실제 소스와 설계 문서 |
| 3 | [Commits](https://github.com/smg10djr/PRJ-001/commits/main/) | 무엇이 변경되었는지 |
| 4 | [Pull Requests](https://github.com/smg10djr/PRJ-001/pulls) | 개발 완료 및 검토 대기 업무 |
| 5 | [Actions](https://github.com/smg10djr/PRJ-001/actions) | 프로그램 실행 및 테스트 결과 |

특히 **Pull Requests와 Actions**를 이해하시면 개발자에게 소스를 전달받아 직접 확인하던 기존 방식에서 AI 개발 작업을 관리하는 방식으로 전환하기가 훨씬 수월해집니다.

# 14. 앞으로 발전시킬 수 있는 아키텍처

현재 구축한 것은 WMS 개발을 관리하기 위한 초기 개발 하네스입니다.

향후 다음과 같이 발전시킬 수 있습니다.

| 단계 | 기능 | 상태 |
|---|---|---|
| PM-01 | 프로젝트 종합 현황판 | ✅ 구축 |
| PM-02 | 개발 결과 자동 집계 | ✅ 구축 |
| PM-03 | AI 개발 작업 표준화 | ✅ 구축 |
| PM-04 | 일일 개발 보고 | ✅ 예약 설정 |
| PM-05 | 설계서와 실제 소스 일치 여부 검증 | 제안 |
| PM-06 | 필수 산출물 누락 시 병합 차단 | 제안 |
| PM-07 | AI 독립 소스 리뷰 자동 실행 | 제안 |
| PM-08 | 요구사항별 개발 진척률 자동 계산 | 제안 |
| PM-09 | 요구사항·ERD·소스·테스트 추적관리 | 제안 |
| PM-10 | 프로젝트 품질 및 위험 관리 | 제안 |

제가 생각하는 장기적인 방향은 **WMS를 개발하면서 다른 SI 프로젝트에도 재사용할 수 있는 AI 개발 관리 체계를 함께 확보하는 것**입니다.

사용자님의 23년 개발 경험과 PL 경험을 바탕으로 업무 분석, 데이터 모델링, 아키텍처 결정, 품질 검증에 집중하고 반복적인 구현과 테스트, 산출물 관리 업무를 자동화하는 구조입니다.

다만 지금은 PM-01~04까지 구축했으므로 나머지 관리 기능은 필요할 때 추가하고, WMS 핵심 개발을 우선하는 것이 좋겠습니다.
