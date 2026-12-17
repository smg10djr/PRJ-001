# PRJ-001-P05-E · 부족 처리 이력

2026-12-17 · [구현 커밋](https://github.com/smg10djr/PRJ-001/commit/7efa59d8709ec62d56885f8085a41de4d4be1e3e) · [검증 환경과 전체 결과](../40-tasks/PRJ-001-P05-A-E.md) · [ADR-DEV-007](../30-decisions/ADR-DEV-007-Outbound-Exceptions.md)

## EX8-03C 기대 동작

부분 예약·피킹 부족·검수 후 재확보 필요량을 사건 단위로 기록한다. SHORTAGE_ASSIGN으로 담당자를 연결한다. 같은 지시 상세의 추가 예약과 감량은 오래된 미해결 건부터 처리한다.

## 최종 통합본 실행 결과

80 요청 중 70 확보 후 부족 10에 담당자 7을 배정했다. 추가 10 확보 후 미해결 0과 해결 사건을 조회했고 원 요청 재전송은 최초 부족 10을 유지했다. 지시 감량으로 부족이 0이어도 실사 종결 전 조사 상태는 유지했다.

예약 이전에는 위치가 없으므로 위치는 비워 둔다. 담당자 디렉터리 연결과 대량 조회 최적화는 후속이다.

실행 위치는 `app/prj001`이다. `ruby test/outbound_policy_test.rb`에서 30건, 462개 검증을 통과했다. 이 수치는 A~E가 공유하며 단계별로 합산하지 않는다. SQLite 예약 경합은 별도 실행했고 신규 명령의 PostgreSQL 경합은 미검증이다.

## 변경 파일

- [app/prj001/config/approved.json](../../app/prj001/config/approved.json)
- [app/prj001/config/scenarios/shortage_assign.yml](../../app/prj001/config/scenarios/shortage_assign.yml)
- [app/prj001/db/01_schema.sql](../../app/prj001/db/01_schema.sql)
- [app/prj001/lib/business_engine.rb](../../app/prj001/lib/business_engine.rb)
- [app/prj001/lib/outbound_changes.rb](../../app/prj001/lib/outbound_changes.rb)
- [app/prj001/lib/plan.rb](../../app/prj001/lib/plan.rb)
- [app/prj001/lib/shortage_history.rb](../../app/prj001/lib/shortage_history.rb)
- [app/prj001/test/outbound_policy_test.rb](../../app/prj001/test/outbound_policy_test.rb)
