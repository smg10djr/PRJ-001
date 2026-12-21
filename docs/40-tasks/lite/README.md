# 경량 자동 개발 (MD 작업서)

[위키](../../wiki/index.md) · [작업서 양식](TEMPLATE.md)

DB와 데몬 없이 작업서 MD 한 파일로 개발한다. 상태는 작업서의 `status`(`DRAFT` → `APPROVED` → `DONE`/`FAILED`/`DECISION`)가 전부다.

## 사용법
1. `claude --agent orchestrator`로 실행한다.
2. 요청한다. 예: "입고 예정과 실제 수량 차이를 조회하는 기능을 개발해 줘."
3. 작업서를 읽고 **"승인"**이라고 답한다.
4. orchestrator가 개발 → 시험 → Codex 검토 → PR 생성까지 진행하고 결과를 보고한다.
5. 병합 여부를 사용자가 정한다.

## 역할
| 이름 | 종류 | 일 |
|---|---|---|
| orchestrator | 메인 에이전트 | 접수, 분배, 시험 직접 실행·판정, 통보 |
| planner | 서브에이전트 | 작업서 작성 |
| developer | 서브에이전트 | `target`·`test` 파일 작성·수정 |
| Codex | `codex exec` 읽기 전용 | 변경 diff 검토 |

통과 조건: 시험 항목 전부 `[x]` + 시험 통과 + Codex BLOCKER 0건. 정의는 [orchestrator](../../../.claude/agents/orchestrator.md)를 따른다.
