# PRJ-001-P05-A · 부족 구획 통제

2026-12-17 · [구현 커밋](https://github.com/smg10djr/PRJ-001/commit/02c0fd082d31e1d2379aa89f808e39d96515c694) · [검증 환경과 전체 결과](../40-tasks/PRJ-001-P05-A-E.md) · [ADR-DEV-007](../30-decisions/ADR-DEV-007-Outbound-Exceptions.md)

## EX8-03A 기대 동작

일반 해제와 신규 할당·지시·추가 피킹을 차단한다. 대체 후보는 다른 보관 위치의 같은 LOT 한 구획이며 활성 보류 합계를 조인한다.

## 최종 통합본 실행 결과

보유 90에서 80 할당, 70 피킹, 부족 10 발생 시 구획 가용 0. 다른 주문의 미할당 예약 10이 있으면 순가용 −10과 예약 부족 10을 표시했다. 같은 구획의 추가 할당·기존 작업 피킹·일반 해제를 거부했다. 다른 구획 10 재할당 후 총 80 피킹을 확인했다.

기존 미피킹 할당은 v_reassignment로 조회한다. 자동 다중 구획 분할은 지원하지 않는다.

실행 위치는 `app/prj001`이다. `ruby test/outbound_policy_test.rb`에서 30건, 462개 검증을 통과했다. 이 수치는 A~E가 공유하며 단계별로 합산하지 않는다. SQLite 예약 경합은 별도 실행했고 신규 명령의 PostgreSQL 경합은 미검증이다.

## 변경 파일

- [app/prj001/db/01_schema.sql](../../app/prj001/db/01_schema.sql)
- [app/prj001/lib/business_engine.rb](../../app/prj001/lib/business_engine.rb)
- [app/prj001/lib/outbound_changes.rb](../../app/prj001/lib/outbound_changes.rb)
- [app/prj001/lib/restrictions.rb](../../app/prj001/lib/restrictions.rb)
- [app/prj001/lib/task_actions.rb](../../app/prj001/lib/task_actions.rb)
- [app/prj001/test/outbound_policy_test.rb](../../app/prj001/test/outbound_policy_test.rb)
