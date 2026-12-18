---
project: PRJ-001
id: ADR-DEV-021-prompt
status: record
date: 2026-12-18
---
# ADR-DEV-021 STALE_SCOPE 초안 지시 기록 (클라우드 스레드, 로컬 지시문 아님)

[지시문 모음](PRJ-001-Prompt-Index.md) · [ADR-DEV-021 초안](../30-decisions/ADR-DEV-021-Stale-Scope-Recheck.md) · [SV-02 결과](../50-results/PRJ-001-SV-02-result.md)

2026-12-18 19:31 KST. PR 42(SV-02) 독립 검토(병합 가능, 결함 없음)에 사용자가 "추천대로"라고 답했다. 코디네이터가 스레드 "Implement P07-A PostgreSQL port"에 전달한 지시 요지:

1. CI 두 작업 통과를 확인하고 PR 42를 main에 병합한다.
2. STALE_SCOPE ADR 초안을 쓴다. 방향은 "잠금 전 읽기와 잠금 뒤 재확인 유지를 의도된 설계로 명문화, 감축은 SV-05 측정 뒤 재판단"이다.
3. 반복 조회 17건을 성격별로 나눈다(STALE_SCOPE 재조회, 보류·해제 `restrictions.rb`, `shipping.rb` 약정 조회, 반입확정 조회). 원천 행을 먼저 `FOR UPDATE`로 잡는 안은 교착 위험을 기각 사유로 적는다.
4. 문서만 바꾸고 엔진·DDL은 건드리지 않는다. ADR은 PR로 올리되 병합하지 않는다. 사용자 로컬의 SV-03 작업과 파일이 겹치지 않게 한다.

SV-03과 겹치지 않도록 `app/labs/sql_verification/`, SV 작업서, `PRJ-001-SV-03-result.md`, 개발현황·Prototype-Progress·시나리오엔진은 건드리지 않았다. 작업 일지와 Wiki log는 끝에 덧붙이기만 했다.
