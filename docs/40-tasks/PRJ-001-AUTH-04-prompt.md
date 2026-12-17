---
project: PRJ-001
id: AUTH-04-PROMPT
status: ready
date: 2026-12-17
---
# AUTH-04 · Claude Code 전달 문구

로컬 Claude Code(Windows, 저장소 루트)에 아래 블록을 그대로 붙여 넣는다. 단계별로 끊어 진행하려면 마지막 줄의 "단계 A만"처럼 범위를 바꿔 보낸다.

```text
PRJ-001 AUTH-04를 구현해 주세요. 최신 main을 받은 뒤 브랜치 auth-04에서 작업합니다.

먼저 직접 읽을 문서:
- docs/00-Development-Guide.md, docs/00-Start.md, docs/40-tasks/PRJ-001-Prototype-Progress.md
- docs/30-decisions/ADR-DEV-014-AUTH-04.md (D6~D15 승인, 이번 작업의 근거)
- docs/40-tasks/PRJ-001-AUTH-04.md (작업서: 파일·메서드·DDL·시험·완료 기준)
- docs/20-spec/PRJ-001-AUTH-03.md, docs/40-tasks/PRJ-001-AUTH-03-tests.md, docs/25-model/PRJ-001-AUTH-02.md
- app/labs/auth04/16_auth.draft.sql, app/labs/auth04/check.py

진행 방식:
1. 작업서 1절의 단계 A→B→C→D→E 순서로 진행하고, 단계마다 `ruby bin/check.rb`(app/prj001)를 통과시킨 뒤 커밋합니다. 여러 파일을 한 번에 고칠 때는 PRJ001_HOOK_TESTS=0으로 훅 시험을 끄고 단계 끝에 전체 검사를 돌립니다.
2. app/prj001/db/15_count_evidence.sql 수정과 16_auth.sql 추가는 ADR-DEV-014 D6~D8로 승인된 영구 스키마 변경입니다. 훅이 확인을 물으면 이 근거를 보여 주고 진행 여부를 저에게 물어 주세요.
3. 시작 전에 `python3 -I app/labs/auth04/check.py`가 23건 통과하는지 확인하고, 단계 A 완료 후 EX-007 28표·78행과 트리거 0개를 확인합니다.
4. 기존 시험의 기대값·허용 오차를 바꾸지 마세요. 허용되는 변경은 DDL 적재 목록 추가와 새 인자 전달뿐입니다. 기존 시험이 깨지면 고치기 전에 원인과 영향부터 보고해 주세요.
5. 작업서 0절의 제외 범위(트리거, Rails migration, 실제 인증기관, 증빙·관리 HTTP 경로, PostgreSQL, P09-02)는 건드리지 않습니다. 작업서와 ADR에 없는 정책이 필요하면 구현하지 말고 질문으로 남겨 주세요.
6. 시험은 작업서 3.4절(EB01~EB09)과 6.2절(AT01~AT21 대응)을 모두 작성하고, harness.yml에 auth 묶음을 등록합니다. 엔진 호출 시험은 use_transactional_tests = false입니다.
7. 마지막으로 critical-reviewer 서브에이전트로 전체 diff를 독립 검토하고, 지적 사항을 반영하거나 반영하지 않은 이유를 남깁니다.
8. docs/50-results/PRJ-001-AUTH-04-result.md에 변경 파일, 실행 명령, 시험 ID별 기대값·실제값, 실행 환경(Ruby·SQLite 버전은 실행 출력 그대로), 미실행 항목(AT16 AI, AT18 PostgreSQL)과 이유를 적고, SQLite ERD 생성본·진행 현황·작업 일지·CLAUDE.md E6 규칙을 갱신합니다.
9. 브랜치를 푸시하고 PR을 만든 뒤 링크와 결과 요약을 한국어로 보고해 주세요. main 병합은 제가 확인한 뒤에 합니다.

이번 요청 범위: 단계 A~E 전체
```

## 보낸 뒤 확인할 것

- 단계별 커밋마다 `bin/check.rb` 통과 출력이 있는지
- 결과서에 "SQLite 통과는 PostgreSQL 잠금·동시성 통과가 아니다"가 적혔는지
- PR의 diff에 `CREATE TRIGGER`, `db/migrate`, `INSERT OR REPLACE`가 없는지
- 독립 검증(작업 순서 6단계)은 PR 링크를 ChatGPT 또는 Claude 검토 스레드로 넘긴다.
