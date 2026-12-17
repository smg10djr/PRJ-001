# PRJ-001-P05-C · 반출검수 불합격 격리

2026-12-17 · [구현 커밋](https://github.com/smg10djr/PRJ-001/commit/2bd2febac6b5a86f09f4e4668b20f3e15e587028) · [검증 환경과 전체 결과](../40-tasks/PRJ-001-P05-A-E.md) · [ADR-DEV-007](../30-decisions/ADR-DEV-007-Outbound-Exceptions.md)

## EX8-04B 기대 동작

불합격 잔량은 출고대기에서 논리적으로 격리한다. CHECK_DISPOSE로 승인된 수량만 합격 전환, 불량 전환, 원위치 복귀 또는 실사 확정 부족으로 처리한다.

## 최종 통합본 실행 결과

45 출하 후 남은 불합격 5의 직접 출하를 차단하고 재검수 후 5만 추가 출하했다. 전량 불합격 50을 파손 20, 오피킹 20, 실사 부족 10으로 처리해 장부 총량 80, 불량 20, 가용 30을 확인했다. 원장 장애 시 처분과 부족 이력을 원복했다.

별도 물리 격리장 이동은 없다. 오피킹은 원래 구획 한 곳을 특정할 수 있고 같은 상품·LOT일 때만 복귀한다. 재피킹 지시는 별도다.

실행 위치는 `app/prj001`이다. `ruby test/outbound_policy_test.rb`에서 30건, 462개 검증을 통과했다. 이 수치는 A~E가 공유하며 단계별로 합산하지 않는다. SQLite 예약 경합은 별도 실행했고 신규 명령의 PostgreSQL 경합은 미검증이다.

## 변경 파일

- [app/prj001/config/approved.json](../../app/prj001/config/approved.json)
- [app/prj001/config/scenarios/check_dispose.yml](../../app/prj001/config/scenarios/check_dispose.yml)
- [app/prj001/db/10_shipping.sql](../../app/prj001/db/10_shipping.sql)
- [app/prj001/lib/business_engine.rb](../../app/prj001/lib/business_engine.rb)
- [app/prj001/lib/outbound_changes.rb](../../app/prj001/lib/outbound_changes.rb)
- [app/prj001/lib/plan.rb](../../app/prj001/lib/plan.rb)
- [app/prj001/lib/shipping.rb](../../app/prj001/lib/shipping.rb)
- [app/prj001/test/outbound_policy_test.rb](../../app/prj001/test/outbound_policy_test.rb)
