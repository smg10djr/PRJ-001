---
project: PRJ-001
id: P07-D-prompt
status: record
date: 2026-12-18
---
# P07-D 지시 기록 (클라우드 스레드, 로컬 지시문 아님)

[지시문 모음](PRJ-001-Prompt-Index.md) · [작업서 P07](PRJ-001-P07.md) · [시험 계획](PRJ-001-P07-tests.md) · [P07-C 결과](../50-results/PRJ-001-P07-C-result.md) · [P07-D 결과](../50-results/PRJ-001-P07-D-result.md)

2026-12-18 14:39 KST. PR 32(P07-C) 독립 검토(병합 가능, Critical·High·Medium 없음, Low 2건, 마감 기아 대안 제안)에 사용자가 "추천대로"라고 답했다. 코디네이터가 스레드 "Implement P07-A PostgreSQL port"에 전달한 지시 요지:

1. PR 32를 CI 두 작업 통과 확인 뒤 main에 병합한다.
2. 마감 기아 대안(마감이 먼저 `LOCK TABLE be_period IN EXCLUSIVE MODE`)을 P08 측정 항목으로 Wiki 로드맵·미결사항에 기록한다.
3. 시험 계획의 PG-09 (b) 문장을 P09-03 계약에 맞게 정정한다.
4. P07-D(PG-13 연결 끊김 복구 + PG-01 재실행)를 시작하고, 검토 Low를 함께 처리한다.
   - L-1 SQLite 쪽 `USER_EXISTS` 시험(같은 issuer+subject, 번호 충돌 재시도).
   - L-2 `disable!`와 증빙 소비의 경합 시험.
5. 지시 기록을 docs/40-tasks/에 저장하고 Prompt-Index를 갱신한다. P07-D PR은 병합하지 않고 올려서 알린다.

유지 조건(P07-A~C와 같음): `app/prj001/db/*.sql`·`db_pg/*.sql`·기존 시험 기대값·실시간 검산 불변, 트리거·마이그레이션 없음, 영구 스키마 변경 없음, SQLite와 PostgreSQL 결과를 따로 보고, sleep으로 판정하는 시험 없음.

연결 끊김 재시도 코드(`app/wms/lib/wms/busy.rb`)는 작업서 P07-D 허용 파일 목록에 없다. 승인된 ADR-DEV-018 Q8("재시도 SQLSTATE 55P03·40P01·40001과 연결 끊김")과 시험 계획 PG-13 (a) 기대값("재시도 소진 전에는 내부 재시도, 소진 시 503")을 따라 넣었고, 결과서 6절과 PR 설명에 적었다.
