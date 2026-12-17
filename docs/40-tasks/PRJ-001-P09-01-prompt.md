---
project: PRJ-001
id: P09-01-PROMPT
status: ready
date: 2026-12-17
---
# P09 시작 · Claude Code 전달 문구

프로젝트 채팅에서 로컬 Claude Code(Windows, 저장소 루트)에 붙여 넣도록 제공한 원문이다. 고치지 않고 보존한다. 목록은 [지시문 모음](PRJ-001-Prompt-Index.md)에 있다.

- 제공: 2026-12-17 14:11 KST(시작 요청 예시), 14:24 KST(하네스 보완 한 줄)
- 근거: [P09 작업 문서](PRJ-001-P09.md), CLAUDE.md 엔진 연결 규칙 E1~E5
- 결과: P09-01 반입확정 API, main a1becee(PR 11) · [P09-01 결과서](../50-results/PRJ-001-P09-01-result.md)

## 시작 요청 예시

```
docs/40-tasks/PRJ-001-P09.md와 CLAUDE.md의 엔진 연결 규칙(E1~E5)을 읽고
P09 작업 계획을 먼저 세워 줘. 코드는 계획을 내가 승인한 뒤에 작성해.
첫 단계는 Rails 8 앱 골격과 반입확정 API 1개로 한정하고,
작업은 새 브랜치에서 하고 끝나면 bin/check.rb를 통과시켜 줘.
```

## 덧붙일 한 줄 (하네스 보완)

```
Rails 앱의 시험도 bin/check.rb에 추가하고, 훅이 Rails 폴더 편집에도 동작하게 해 줘.
```
