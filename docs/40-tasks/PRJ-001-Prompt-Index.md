---
project: PRJ-001
id: PROMPT-INDEX
status: ready
date: 2026-12-18
---
# 지시문 모음 · Claude Code·ChatGPT 전달 문구

프로젝트 채팅에서 사용자가 로컬 Claude Code(또는 ChatGPT)에 붙여 넣도록 제공한 지시문의 목록이다. 2026-12-18 사용자 요청("지시문도 전부 저장소에 남겨주세요")으로 정리했다. 지시문 원문은 고치지 않고 각 파일의 코드 블록에 그대로 보존한다. 각 파일 머리에 제공 시각(KST), 근거 문서, 결과를 적었다.

지시문은 작업 지시의 기록이지 승인 근거가 아니다. 승인 범위는 각 ADR과 작업서를 따른다.

## Claude Code 지시문 (제공 순)

|제공(KST)|작업|파일|결과|
|---|---|---|---|
|12-17 14:11|P09 시작(Rails 8 골격·반입확정 API)|[P09-01-prompt](PRJ-001-P09-01-prompt.md)|PR 11, main a1becee|
|12-17 19:43|AUTH-04 구현(단계 A~E)|[AUTH-04-prompt](PRJ-001-AUTH-04-prompt.md), 채팅 축약본은 아래 부록|PR 14|
|(스레드 제공)|AUTH-04 F 후속 구현(D16~D21)|[AUTH-04-F-prompt](PRJ-001-AUTH-04-F-prompt.md)|PR 14, main b4b0925|
|12-17 23:31|AUTH-04 후속 L1~L3 수정|[AUTH-04-fix-prompt](PRJ-001-AUTH-04-fix-prompt.md)|이미 PR 16으로 병합돼 추가 작업 없음|
|12-17 23:49|P09-02 반입 업무 API|[P09-02-prompt](PRJ-001-P09-02-prompt.md)|PR 17|
|12-18 00:24|P09-02 PR 17 후속 수정(M1·L4·L5)|[P09-02-fix-prompt](PRJ-001-P09-02-fix-prompt.md)|ce8f470, main 827c033|
|12-18 00:40|P09-03 설계 초안(+L6~L8, Wiki 정정)|[P09-03-design-prompt](PRJ-001-P09-03-design-prompt.md)|PR 18·19, main ce9bf42|
|12-18 08:35|전역 관리자 복구 절차 설계 초안|[Admin-Recovery-prompt](PRJ-001-Admin-Recovery-prompt.md)|초안 결과 없음. 2026-12-24 [ADM-01](../50-results/PRJ-001-ADM-01-result.md)에서 결정·구현|
|12-18 08:43|P09-03 구현|[P09-03-prompt](PRJ-001-P09-03-prompt.md)|PR 22, main e459b36|
|12-18 09:19|P09-03 PR 22 충돌 해결(+IN03-17·기간 해석 정정)|[P09-03-merge-prompt](PRJ-001-P09-03-merge-prompt.md)|PR 22 병합됨(9f1140d, main e459b36)|
|12-18|P07 PostgreSQL 전환·동시성 시험 설계 초안|[P07-design-prompt](PRJ-001-P07-design-prompt.md)|브랜치 p07-design(e4dac4b): 설계 3문서 draft, Q1~Q22 승인(ADR-DEV-018), 독립 설계 검토 통과(M1은 P07-A에서 반영). PR 25 병합(main 4911453)|
|12-18 10:03|P07-A PostgreSQL 이식 구현(클라우드 스레드, 사용자 "추천대로" 승인: PR 24 병합 → p07-design 병합 → p07-a 구현, M1 포함)|채팅 지시(로컬 지시문 아님, 별도 파일 없음)|브랜치 p07-a(코드 eb7af04), [P07-A 결과](../50-results/PRJ-001-P07-A-result.md), PR 26 독립 검토 병합 가능(Low 4건) → 사용자 "추천대로"로 병합(main e539e04)|
|12-18 13:20|P07-B EX-007 PostgreSQL 대조 + 검토 Low 4건 + PostgreSQL CI 앞당김(클라우드 스레드, 사용자 "추천대로")|[P07-B-prompt](PRJ-001-P07-B-prompt.md)(지시 기록)|브랜치 p07-b(코드 2ae164e), [P07-B 결과](../50-results/PRJ-001-P07-B-result.md), PR 28 독립 검토 병합 가능(Low 2건) → 사용자 "추천대로"로 병합(main 6955cdc)|
|12-18 13:50|P07-C 두 세션 경합 + 검토 L-1·L-2 + L3 종결(클라우드 스레드, 사용자 "추천대로", 14:06 Q6·Q18·Q19 파일 목록 "세 곳 모두 진행")|[P07-C-prompt](PRJ-001-P07-C-prompt.md)(지시 기록)|브랜치 p07-c(시험 c4b69c6, 코드 344ab7d), [P07-C 결과](../50-results/PRJ-001-P07-C-result.md), PR 32 독립 검토 병합 가능(Low 2건) → 사용자 "추천대로"로 병합(main 816bffd)|
|12-18 14:39|P07-D PG-13 연결 끊김 복구 + PG-01 재실행 + 검토 L-1·L-2 + 마감 기아 대안 P08 기록 + PG-09 (b) 계획 정정(클라우드 스레드, 사용자 "추천대로")|[P07-D-prompt](PRJ-001-P07-D-prompt.md)(지시 기록)|브랜치 p07-d, [P07-D 결과](../50-results/PRJ-001-P07-D-result.md), PR 37 독립 검토 병합 가능(Low 1건) → 사용자 "추천대로"로 병합(main 7688be9)|
|12-18 15:30|P08 대용량·처리량 측정 설계 초안(업무일 잠금 세 방식, C-3, 쌍별 감사 인덱스, 연결 끊김 재시도 low, 질문 목록)|[P08-design-prompt](PRJ-001-P08-design-prompt.md)|브랜치 p08-design에서 로컬 Claude Code가 작성 예정|
|12-18 19:31|ADR-DEV-021 STALE_SCOPE 재확인 명문화 초안(PR 42 SV-02 병합 뒤, 클라우드 스레드, 사용자 "추천대로")|[ADR-DEV-021-prompt](PRJ-001-ADR-DEV-021-prompt.md)(지시 기록)|브랜치 stale-scope-adr, [ADR-DEV-021](../30-decisions/ADR-DEV-021-Stale-Scope-Recheck.md), Q1~Q3 "추천대로", 독립 검토(사실 기재 2곳 정정) 뒤 "추천대로"로 승인·PR 43 병합|
|12-18 21:30|SV-03 변경분 대사와 전수 검증 실험(app/labs/sql_verification, lab_ 객체, SV-T04~T06, 변경 포착 후보 비교, SV-04 질문; 클라우드 스레드가 작성)|[SV-03-prompt](PRJ-001-SV-03-prompt.md)|브랜치 sv-03에서 실험 완료, 독립 검토 대기. [결과](../50-results/PRJ-001-SV-03-result.md)|
|12-18 22:40|SV-03 독립 검토 반영(PR 45: main merge 충돌 해소, 할당량·통제키 변조 사례와 시험, SV-04 질문 1·6 보강, 펜싱 변이 선택, CI sv03_pg Low; 클라우드 스레드가 작성, 사용자 "추천대로")|[SV-03-fix-prompt](PRJ-001-SV-03-fix-prompt.md)|같은 브랜치 sv-03에 반영 완료(재검토 대기). [결과 16절](../50-results/PRJ-001-SV-03-result.md)|
|12-19 02:39|SV-04 변경분 대사 설계 ADR 초안(질문 7건 "추천대로", 문서만, 클라우드 스레드)|[ADR-DEV-022-prompt](PRJ-001-ADR-DEV-022-prompt.md)(지시 기록)|브랜치 claude/project-thread-o57iyh, [ADR-DEV-022](../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md) draft. PR 병합 대기|
|12-19 02:52|SV-05 PostgreSQL 검증 구조 측정과 감축 판단 자료(SV-T08·T09, ADR-DEV-021 후속 3항, SV-03 미해결; 구현·전환은 질문으로만; 클라우드 스레드가 작성, 사용자 요청)|[SV-05-prompt](PRJ-001-SV-05-prompt.md)|수행함(브랜치 sv-05, [결과](../50-results/PRJ-001-SV-05-result.md), 독립 검토 대기)|
|12-19 KST|SV-06 이력 직접 대사·공통 마감의 PostgreSQL 검증(SV-T13·T14, 합계 검산 대체 설계 초안은 문서만, 구현·전환은 질문으로만; 클라우드 스레드가 작성, 사용자 "1")|[SV-06-prompt](PRJ-001-SV-06-prompt.md)|결과 작성(브랜치 sv-06, [결과서](../50-results/PRJ-001-SV-06-result.md), 독립 검토 대기)|
|12-19 10:05|SV-06 독립 검토 반영(PR 51: main merge 충돌 해소, 결과서 5절·13절 문장 정리, 문서만; 클라우드 스레드가 작성, 사용자 "추천대로")|[SV-06-fix-prompt](PRJ-001-SV-06-fix-prompt.md)|제공됨(같은 브랜치 sv-06에서 반영 예정)|
|12-19 12:40|합계 검산 후속 설계(SV-05 Q9 기준점+변화량, 문서만, 질문 정리; 클라우드 스레드가 작성, 사용자 "1")|[SV-Balance-Design-prompt](PRJ-001-SV-Balance-Design-prompt.md)|제공됨(브랜치 sv-balance-design 예정, 결과 대기)|
|12-19 13:55|합계 검산 후속 설계 독립 검토 반영(PR 55: 안 C 충돌 명시, I3 측정/추론 구분, PQ8 정합, 질문 (a)~(h) 추천 확정, 문서만; 클라우드 스레드가 작성, 사용자 "추천대로")|[SV-Balance-Design-fix-prompt](PRJ-001-SV-Balance-Design-fix-prompt.md)|제공됨(같은 브랜치 sv-balance-design에서 반영 예정)|
|12-19 14:35|P08 설계 초안(PR 40) 충돌 7건 해소와 ChatGPT 검토 H1~H3·M1~M4 반영, PQ8·PF-07(현행만 재기) 연결, 문서만; 클라우드 스레드가 작성, 사용자 "추천대로")|[P08-fix-prompt](PRJ-001-P08-fix-prompt.md)|제공됨(같은 브랜치 p08-design에서 반영 예정, 이후 독립 검토)|
|12-21 02:40|P08 측정 설계(PR 40 병합본) 독립 검토 반영(필수 3건: C-4 재정의, PF-04 ③ 제외와 PQ13 재확인 표시, PF-03 계측 용어; 나머지 H1~H3·M1~M4, PF-07 현행만 재기 연결, 문서만; 클라우드 스레드가 작성, 사용자 "추천대로")|[P08-fix2-prompt](PRJ-001-P08-fix2-prompt.md)|제공됨(새 브랜치 p08-review-fix 예정, PR 58 지시문을 대체)|
|12-22|LLM-00 착수 검토·ADR-DEV-025 초안(승인 지점에서 멈춤) → LLM-01 도착 등록 제안 서버; 사용자 Q12 변경 "S2 전 재개, LLM-01까지"|[LLM-01-prompt](PRJ-001-LLM-01-prompt.md)|제공됨(다른 세션, 브랜치 llm-01 예정)|

## 부록 A. AUTH-04 채팅 제공본 (2026-12-17 19:43 KST)

[AUTH-04-prompt](PRJ-001-AUTH-04-prompt.md)와 같은 지시를 PR 13 보고 메시지에 한 블록으로 줄여 제공한 원문이다. PR 13을 먼저 병합해야 Claude Code가 문서를 읽을 수 있다고 함께 안내했다.

```text
PRJ-001 AUTH-04를 구현해 주세요. 최신 main을 받은 뒤 브랜치 auth-04에서 작업합니다.
먼저 직접 읽을 문서: docs/00-Development-Guide.md, docs/00-Start.md, docs/40-tasks/PRJ-001-Prototype-Progress.md, docs/30-decisions/ADR-DEV-014-AUTH-04.md, docs/40-tasks/PRJ-001-AUTH-04.md, docs/20-spec/PRJ-001-AUTH-03.md, docs/40-tasks/PRJ-001-AUTH-03-tests.md, docs/25-model/PRJ-001-AUTH-02.md, app/labs/auth04/
1. 작업서의 단계 A→E 순서로 진행하고, 단계마다 app/prj001에서 ruby bin/check.rb를 통과시킨 뒤 커밋합니다. 여러 파일을 고칠 때는 PRJ001_HOOK_TESTS=0으로 훅 시험을 끄고 단계 끝에 전체 검사를 돌립니다.
2. 15_count_evidence.sql 수정과 16_auth.sql 추가는 ADR-DEV-014 D6~D8로 승인된 변경입니다. 훅이 확인을 물으면 근거를 보여 주고 저에게 물어 주세요.
3. 시작 전에 python3 -I app/labs/auth04/check.py 23건 통과를 확인하고, 단계 A 뒤에 EX-007 28표·78행과 트리거 0개를 확인합니다.
4. 기존 시험의 기대값과 허용 오차는 바꾸지 마세요. 적재 목록 추가와 새 인자 전달만 허용합니다. 기존 시험이 깨지면 고치기 전에 원인부터 보고해 주세요.
5. 작업서 0절의 제외 범위(트리거, Rails migration, 실제 인증기관, 증빙·관리 HTTP 경로, PostgreSQL, P09-02)는 건드리지 않습니다. 작업서와 ADR에 없는 정책은 질문으로 남겨 주세요.
6. 작업서 3.4절(EB01~09)과 6.2절(AT01~21) 시험을 모두 작성하고 harness.yml에 auth 묶음을 등록합니다. 엔진 호출 시험은 use_transactional_tests = false로 둡니다.
7. critical-reviewer로 전체 diff를 독립 검토하고 반영 여부를 남깁니다.
8. docs/50-results/PRJ-001-AUTH-04-result.md에 변경 파일, 실행 명령, 시험별 기대값·실제값, 실행 환경, 미실행 항목(AT16 AI, AT18 PostgreSQL)과 그 이유를 적습니다. ERD 생성본, 진행 현황, 작업 일지, CLAUDE.md E6 규칙도 갱신합니다.
9. 브랜치를 푸시하고 PR 링크와 결과 요약을 한국어로 보고해 주세요. main 병합은 제가 확인한 뒤에 합니다.
이번 요청 범위: 단계 A~E 전체
```

## 부록 B. ChatGPT 교차 검토 요청 (2026-12-17 10:31 KST)

P03-04 일별 대사 재검토를 ChatGPT에 요청하도록 제공한 원문이다. PR 5는 병합하지 않고 닫혔고, main의 P03-04-A(6e8ddef)가 대신 남았다. 교차 검토 결과는 `docs/70-review/chatgpt/`에 있다.

```
PRJ-001 P03-04 일별 대사에 대한 재검토를 요청합니다.

GitHub: https://github.com/smg10djr/PRJ-001
브랜치: claude/project-thread-3jhuh9 (PR 5)

[배경]
귀하의 1차 검토서(docs/70-review/chatgpt/PRJ-001-P03-04-Review-001.md)의
반례 R1~R6을 Claude가 독립적으로 재현했고, 6건 모두 재현되었습니다.
실습 대사(app/labs/p03_04)를 수정하여 R1~R4, R6은 일별 대사에서 탐지하고,
R5는 별도 주기 재검증에서 탐지하도록 했습니다.

[필수 검토 대상]
- docs/50-results/PRJ-001-P03-04-review-response.md
- app/labs/p03_04/ 전체
- PR 5 변경 내역

[제약 조건]
- 기존 실시간 검산은 유지합니다.
- 트리거는 추가하지 않습니다.
- 영구 테이블, 인덱스, DDL 변경은 별도 승인 사항입니다.

[중점 검토 요청]
1. R1~R6 대응이 반례를 실제로 막는지, 우회 가능한 경로가 남아 있는지
2. R5를 일별 대사가 아닌 주기 재검증으로 처리한 판단이 타당한지
3. 행 단위 지문 방식의 비용(최대 시험 12.6ms → 313ms)이 수용 가능한지, 더 나은 대안이 있는지
4. 승인 대기 항목의 우선순위와 타당성
   - 운영 스키마에 마감 기준점·대사 기록 테이블 도입
   - 업무일 마감과 기준점 생성 연결
   - 원장 수정·삭제 권한 제한
5. 새로 발견한 반례가 있다면 재현 절차와 함께 R7부터 번호를 붙여 제시

[결과물]
docs/70-review/chatgpt/PRJ-001-P03-04-Review-002.md 형식으로,
각 항목을 동의 / 부분 동의 / 반대 / 신규 발견으로 분류해 주세요.
```

## 부록 C. 함께 안내한 git 명령

Claude Code 두 개를 병렬로 돌릴 때(2026-12-18 00:11 KST):

```text
git fetch origin
git worktree add ../PRJ-001-b -b 새브랜치이름 origin/main
```

PR 19 병합 뒤 p09-03-design을 최신으로 받을 때(2026-12-18 08:36 KST):

```text
git checkout p09-03-design
git pull
```
