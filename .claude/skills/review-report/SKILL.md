---
name: review-report
description: PRJ-001 설계·구현 독립 검토 결과를 docs/70-review/claude/ 보고서 형식으로 쓸 때 사용한다. 반례 실행은 counterexample-review 스킬로 먼저 한다.
---
# 검토 보고서 형식

경로: `docs/70-review/claude/PRJ-001-<대상>-Design-Review-<nnn>.md` (같은 대상의 다음 번호). 공통 체크리스트 `docs/70-review/checklist/README.md`를 따른다. ChatGPT 재검토(`docs/70-review/chatgpt/`)가 같은 지적 번호를 쓰므로 번호를 바꾸지 않는다.

## 머리말

```markdown
---
project: PRJ-001
id: <대상>-REVIEW-CLAUDE-<nnn>
status: review
date: YYYY-MM-DD
baseline: <커밋 SHA>
database: SQLite (PostgreSQL 미실행)
---
# PRJ-001 <대상> 독립 검토 (Claude)

기준 커밋 `<sha>`. 업무 소스·설계서·DDL·기존 시험은 수정하지 않았다. 반례 소스는 [app/labs/review_<대상>](...)에 있다. 이전 검토는 [...]이다.
```

## 장 구성

0. **결론**: 이전 지적의 해소 여부, 실행으로 확인한 Critical 수, 새 High/Medium 요약, 다음 단계 진행 의견. 짧은 문장, 굵은 글씨로 핵심.
1. **검증 방법**: 표 `구분 | 결과`. 기존 시험(실행, `bin/check.rb` 단계별 건수), 이전 반례(실행), 신규 반례(실행), 성능(실행, 수치), 코드 분석(미실행, "예상"으로 표시).
2. **이전 지적의 재확인**
3. **신규 반례**: 지적마다 `### CX-nn · <한 줄> → <대상>-Rnn (<등급>)` 다음에
   - 재현: 시험 이름과 실행 명령
   - 기대 / 실제 (수치)
   - 근거: `파일:줄`
   - 개선안 (여러 개면 추천 표시), 정책 결정 필요 여부
4. **검토 항목**: 불변식, 멱등성, 롤백, 동시성(SQLite 한계 명시), 소수 수량, 권한
5. **대상 작업 자체에 대한 평가**
6. **다음 단계 의견** (예: P09 API 경계)
7. **분류 요약**: 다음 단계 전에 해결 / 병행 / PostgreSQL 전환 시(P07) / 운영 전(P08~P10) / 사용자 정책 결정 필요 / 현재 설계 유지 가능

## 쓰기 규칙

- "실행"과 "예상"을 모든 주장에 구분한다. 실행하지 않고 PASS라고 쓰지 않는다.
- SQLite 결과로 PostgreSQL 잠금·성능을 판정하지 않는다.
- 고객명, 원문, 내부 정책, 접속정보를 넣지 않는다.
- 작업 일지(`docs/50-results/PRJ-001-Work-Log.md`)에 날짜·대상·결론 2~3줄을 남긴다.
