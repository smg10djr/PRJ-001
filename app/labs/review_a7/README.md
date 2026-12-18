# A7 V2.6 설계 검토 실험 스크립트 (Claude, 1차·2차)

[1차 검토서](../../../docs/70-review/claude/PRJ-001-Design-Review-A7-v2.6.md)와 [2차 검토서](../../../docs/70-review/claude/PRJ-001-Design-Review-A7-v2.6-002.md)의 실행 근거다. 검토 당시에는 프로젝트 공유 폴더 `reviews/`에만 있었고, 2026-12-18 사용자 요청("모든 작업을 git에 남겨 주세요")으로 원문 그대로 옮겼다. 검토서 본문은 고치지 않았으므로 1차 검토서의 "저장소에 넣지 않았다"는 문장은 당시 상태를 뜻한다.

|파일|검토|내용|
|---|---|---|
|ddl_counter.py|1차|`db003/A7-v2.6/01_schema.sql`을 SQLite 메모리 DB에 적재해 DDL 반례를 실행한다(SQLite 의미만)|
|a7_on_engine.rb|1차|당시 엔진(A8 BE-001) 시험을 A7 V2.6 스키마 위에서 돌려 보는 minitest|
|perf.rb|1차|당시 엔진의 명령당 SQL 수·시간 측정(SQLite 메모리 DB)|
|002/cost.rb|2차|EX-007 단계별 엔진 SQL 수·시간 측정|
|002/oracle_lock.rb|2차|Rails `lock` 구문이 SQLite에서 빠지는 것과 Oracle12 Arel이 만드는 잠금 SQL을 비교|

## 주의

- **과거 자료다.** 스크립트는 검토 시점의 `BusinessEngine/be`(A8)와 임시 경로(`/tmp/review/...`, `/tmp/r2/...`)를 `require`한다. 지금 저장소에서 그대로 실행되지 않으며, `bin/check.rb`와 CI에 등록하지 않는다. CLAUDE.md 하네스 규칙에 따라 새 구현의 입력으로 쓰지 않는다.
- 모두 SQLite 메모리 DB만 쓴다. PostgreSQL 잠금·성능 판단 근거가 아니다(ADR-DEV-002).
