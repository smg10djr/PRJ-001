---
project: PRJ-001
status: record
date: 2026-12-19
---
# ADR-DEV-022 SV-04 변경분 대사 설계 초안 지시 기록

[ADR-DEV-022](../30-decisions/ADR-DEV-022-Delta-Reconciliation-Design.md) · [SV 작업서](PRJ-001-SQL-Verification-Plan.md) · [SV-03 결과](../50-results/PRJ-001-SV-03-result.md) 13절 · [지시문 모음](PRJ-001-Prompt-Index.md)

클라우드 스레드가 받은 지시의 요약이다(로컬 Claude Code 지시문이 아니다). 2026-12-19 02:39 KST 사용자가 SV-03 결과서 13절 질문 7건에 "추천대로"라고 답했다.

- 범위: 문서만. ADR-DEV-022(draft)와 SV 작업서 SV-04 절 보강. DDL 초안은 ADR 부록 A에만 두고 `app/prj001/db`, `db_pg`, 엔진, `app/wms`, CI, `harness.yml`, 기존 시험은 바꾸지 않는다.
- 결정 내용(추천 요약 7줄): 엔진 트랜잭션 안 등록(A)·xmin 보조 검토·B 기각·`:command` 규칙·진단 ①② SV-05 측정 / 새 표 4개·불일치 OPEN 행 / 번호순 100키·5분 만료·5회 STUCK / 마감된 날 기준 기준점 / 15분·30분(시작값, 한도 확정 대기) / 할당량·통제키를 덮기 전 기존 검산 유지·복귀 조건 3종 / 자동 기록, 차단은 SV-05 뒤, 해제는 재고관리자 승인.
- 별도 승인 대상(사용자의 "추천대로"는 방향 승인이며 구현 승인이 아님): 영구 표 4개·인덱스, 엔진 등록 코드, 기존 검산 대체, 차단 연결.
- 병합하지 않고 PR만 올린다. PR 전에 origin/main을 병합해 둔다.
