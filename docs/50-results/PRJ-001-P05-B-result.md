# PRJ-001-P05-B · 실사 승인과 감모

2026-12-17 · [구현 커밋](https://github.com/smg10djr/PRJ-001/commit/fc309ff6db316f6ab5693dc57932b7c1a4087e74) · [검증 환경과 전체 결과](../40-tasks/PRJ-001-P05-A-E.md) · [ADR-DEV-007](../30-decisions/ADR-DEV-007-Outbound-Exceptions.md)

## EX8-03B 기대 동작

SHORTAGE_COUNT가 실사 증빙과 책임자 확인을 요구한다. 보류 전량 해제와 필요한 감모를 동일 트랜잭션에서 기록한다.

## 최종 통합본 실행 결과

장부 20에 실사 20이면 감모 0, 실사 10이면 ADJUST_OUT 한 번과 잔고 10을 확인했다. 증빙 승인 누락과 실사 9를 거절했다. 원장 삽입 오류 시 해제와 잔고를 모두 원복했고 재전송은 같은 결과를 반환했다.

감모가 의심량보다 크거나 실물이 더 많으면 별도 조사한다. 책임자·증빙 시스템은 시험용 콜백으로 대체했다.

실행 위치는 `app/prj001`이다. `ruby test/outbound_policy_test.rb`에서 30건, 462개 검증을 통과했다. 이 수치는 A~E가 공유하며 단계별로 합산하지 않는다. SQLite 예약 경합은 별도 실행했고 신규 명령의 PostgreSQL 경합은 미검증이다.

## 변경 파일

- [app/prj001/config/approved.json](../../app/prj001/config/approved.json)
- [app/prj001/config/scenarios/shortage_count.yml](../../app/prj001/config/scenarios/shortage_count.yml)
- [app/prj001/lib/business_engine.rb](../../app/prj001/lib/business_engine.rb)
- [app/prj001/lib/plan.rb](../../app/prj001/lib/plan.rb)
- [app/prj001/lib/restrictions.rb](../../app/prj001/lib/restrictions.rb)
- [app/prj001/test/outbound_policy_test.rb](../../app/prj001/test/outbound_policy_test.rb)
