---
name: write-adr
description: PRJ-001에서 사용자 결정(정책, 물리 스키마, 인덱스, DB, 검증 방식)을 ADR로 기록하거나 결정이 필요한 변경안을 ADR 초안으로 정리할 때 사용한다.
---
# ADR 작성 (docs/30-decisions)

## 상태 규칙

- 사용자가 결정 카드나 메시지로 직접 고른 경우에만 `status: approved`. 그 외에는 `status: draft`로 쓰고 결정 요청을 따로 한다.
- 다른 ADR이나 문서의 승인 상태를 임의로 바꾸지 않는다. 대체하는 경우 새 ADR에 "대체 대상"을 적고, 기존 문서의 상태 변경은 사용자 확인 후에 한다.
- ADR은 결정 기록이다. ADR을 썼다고 DDL 적용이나 구현 권한이 생기지 않는다. 적용 범위는 ADR 본문에 적힌 만큼이다.

## 번호와 파일명

```sh
ls docs/30-decisions/ | grep ADR-DEV-   # 가장 큰 번호 + 1
```

파일명: `ADR-DEV-<nnn>-<Short-English-Title>.md`. Obsidian은 파일명으로 연결하므로 기존 이름과 겹치지 않게 하고, 만든 뒤에는 이름을 바꾸지 않는다.

## 형식 (ADR-DEV-005·008과 같은 구조)

```markdown
---
id: ADR-DEV-<nnn>
project: PRJ-001
status: approved | draft
date: YYYY-MM-DD
---
# <결정을 한 문장으로>

<누가 언제 무엇을 골랐는지. 검토한 대안과 채택하지 않은 대안. 근거 문서 링크(실험 결과, 검토서 지적 번호).>

## 결정

1. <바뀌는 것, 수치와 경계 포함>
2. <바뀌지 않는 것: 엔진 소스, DDL, 기존 ADR 등>

## 경계 / 알려진 결과

- <적용 범위 밖, 남는 위험, 다시 검토할 조건>
- <SQLite와 PostgreSQL에서 달라질 수 있는 점>
```

## 함께 고칠 곳

- `docs/30-decisions/Decision.md` 결정 표에 한 줄: `|날짜|[[ADR-DEV-nnn-...]]|한 줄 요약|`
- 규칙이 바뀌면 `CLAUDE.md`(예: 승인 정책 목록, P09 규칙)와 관련 작업서(`docs/40-tasks/`)
- `docs/50-results/PRJ-001-Work-Log.md`에 사용자 승인과 제안을 구분해 요약
- 물리 모델 변경이면 ERD·DDL·EX-007 영향 표를 본문에 넣는다 (개발 가이드 9장).
