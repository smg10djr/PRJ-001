# PRJ-001-P05-D · 부분 복귀와 취소

2026-12-17 · [구현 커밋](https://github.com/smg10djr/PRJ-001/commit/d3547f489911c9ac9f9d3f06d0ecda5d2114aa3e) · [검증 환경과 전체 결과](../40-tasks/PRJ-001-P05-A-E.md) · [ADR-DEV-007](../30-decisions/ADR-DEV-007-Outbound-Exceptions.md)

## EX8-04A·04C 기대 동작

PICK_RETURN은 미사용 합격부터 검수 순서대로 취소한다. PICK_TASK_CANCEL은 미피킹 작업만 줄인다. OUTBOUND_CANCEL은 미확보 잔량, 미할당 예약, 보관 할당 순으로 감량하고 출하분은 유지한다.

## 최종 통합본 실행 결과

검수 50 한 건과 30·20 두 건 모두 30 출하 후 5 복귀 시 사용 가능 15, 보관 45, 출고대기 15를 확인했다. 잔량 30 중 10 작업 취소 후 지시 감량 때 이미 해제한 확보를 다시 차감하지 않았다. 복귀 초과 및 불합격분 직접 복귀를 거부했다.

취소한 검수 원량과 출하 사용량은 그대로 남는다. 출하 확정 후 반품·역분개는 별도 업무다.

실행 위치는 `app/prj001`이다. `ruby test/outbound_policy_test.rb`에서 30건, 462개 검증을 통과했다. 이 수치는 A~E가 공유하며 단계별로 합산하지 않는다. SQLite 예약 경합은 별도 실행했고 신규 명령의 PostgreSQL 경합은 미검증이다.

## 변경 파일

- [app/prj001/config/approved.json](../../app/prj001/config/approved.json)
- [app/prj001/config/scenarios/pick_task_cancel.yml](../../app/prj001/config/scenarios/pick_task_cancel.yml)
- [app/prj001/lib/outbound_changes.rb](../../app/prj001/lib/outbound_changes.rb)
- [app/prj001/lib/plan.rb](../../app/prj001/lib/plan.rb)
- [app/prj001/test/outbound_policy_test.rb](../../app/prj001/test/outbound_policy_test.rb)
