---
project: PRJ-001
id: P07-B-prompt
status: record
date: 2026-12-18
---
# P07-B 지시 기록 (클라우드 스레드, 로컬 지시문 아님)

[지시문 모음](PRJ-001-Prompt-Index.md) · [작업서 P07](PRJ-001-P07.md) · [P07-A 결과](../50-results/PRJ-001-P07-A-result.md)

2026-12-18 13:20 KST. 독립 검토(PR 26 병합 가능, Low 4건, Critical·High·Medium 없음)에 사용자가 "추천대로"라고 답했다. 코디네이터가 스레드 "Implement P07-A PostgreSQL port"에 전달한 지시 요지:

1. PR 26(P07-A)을 main에 병합한다.
2. PostgreSQL CI를 P07-D보다 앞당겨 켠다(검토 L2).
3. P07-B(EX-007 28표 78행 PostgreSQL 대조)를 시작하고 Low 4건을 함께 처리한다.
   - L1 `--only pg_engine,pg_rails`만 돌려도 "SQLite steps ... passed"로 나오는 완료 문구
   - L2 CI에 PostgreSQL이 없어 PR의 초록 체크가 PostgreSQL 검증이 아님
   - L3 PostgreSQL `date` 형이 시각을 조용히 잘라 받음(SQLite는 CHECK로 거절)
   - L4 `IS NOT DISTINCT FROM`이 요구하는 SQLite 3.39 이상 확인 코드 없음
4. 지시 기록을 docs/40-tasks/에 저장하고 Prompt-Index를 갱신한다. 완료되면 PR로 올리고 알린다. 병합은 PR 26만 하고 P07-B PR은 병합하지 않는다.

유지 조건(P07-A와 같음): `app/prj001/db/*.sql`·기존 시험 기대값·실시간 검산 불변, 트리거·마이그레이션 없음, 영구 스키마 변경은 ADR-DEV-018 승인분만, SQLite와 PostgreSQL 결과를 따로 보고.
