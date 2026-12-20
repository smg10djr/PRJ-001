# AUTO-03A · PostgreSQL 작업 선점 검증

2026-12-19 · 기준 main 6d142102d4644219bcbf99904c4df2568c977870 · [통합안](../20-spec/automation/AUTO-01-v1.2.md) · [실행안](../20-spec/automation/AUTO-02-v1.0.md) · [위키](../wiki/아키텍처/AI개발오케스트레이터.md)

사용자가 승인한 짧은 행 잠금과 커밋 이후 Lease를 [독립 모듈](../../labs/auto03a_lease/lease.py)로 구현했다. [최소 시험 구조](../../labs/auto03a_lease/fixture.sql)는 관리 테이블 세 개의 일부만 사용한다. WMS 마이그레이션이나 운영 CI에는 연결하지 않았다.

## 실행 계약

1. Leases(connect)는 매번 새 psycopg 3 연결을 받는다. claim(owner)은 유효한 승인과 APPROVED 작업을 우선순위 내림차순, 작업 ID 오름차순으로 조회한다. FOR UPDATE OF t SKIP LOCKED로 잠긴 행을 건너뛴다. 승인 행을 다시 잠가 검사하고 RUNNING 전환·세대 증가·회차 생성을 한 번에 커밋한다. 배정이 불가능하면 None을 반환한다.
2. run_verified(token, work)는 별도 연결로 권한을 갱신한다. 기본 만료 300초와 갱신 간격 60초는 조정할 수 있다. 외부 작업 중 DB 락을 유지하지 않는다. 갱신 실패 시 작업 함수가 중지 신호를 확인해 멈춰야 한다. 외부 호출 취소를 보장하지 않는다.
3. 신뢰된 호출자가 SHA·승인 범위·CI·검토 결과를 확인했을 때만 True를 반환한다. 작업 → 승인 → 회차 순으로 잠근 뒤 clock_timestamp()로 만료를 검사한다. 정상 완료는 PASSED와 WAIT_MERGE를 함께 저장하며 병합하지 않는다.
4. 별도 복구 관리자가 quarantine_one()을 호출해 만료 작업을 한 건씩 BLOCKED로 격리하고 회차를 ABORTED로 닫는다. 중단 직후에는 만료 및 회수 전까지 RUNNING이 남는다. 외부 결과와 과금 확인 없이 재호출하지 않는다.

## 재현 및 결과

Python 3.12.16, psycopg 3.3.10, PostgreSQL 16.2 격리 환경에서 실행했다. AUTO_TEST_DSN에 스키마 생성 권한이 있는 전용 시험 DB 연결을 지정한다. [시험](../../labs/auto03a_lease/test_lease.py)은 사례마다 임의 이름의 전용 스키마를 만들고 종료 시 제거한다. 운영 DB에서 실행하지 않는다.

~~~sh
python -m pip install "psycopg[binary]==3.3.10"
python labs/auto03a_lease/test_lease.py
~~~

| 시험 ID (test_ 생략) | 기대 | 실제 |
|---|---|---|
| skip_locked_priority | 잠긴 우선 작업을 건너뛰고 다음 작업 처리 | 통과 |
| eight_workers | 8개 동시 요청에서 선점과 회차 각 1건 | 통과 |
| rollback | 회차 등록 실패 시 상태와 세대 원복 | 통과 |
| fence | 소유자·세대·승인·회차 불일치와 중복 완료 거부 | 통과 |
| revoke | 승인 철회 후 연장·완료 거부 | 통과 |
| invalid_approval | 만료 승인 제외 | 통과 |
| expire_and_reclaim | 만료 격리, 재개 모사 후 동일 소유자의 이전 결과 거부 | 통과 |
| background_renewal | 업무 중 NOWAIT 가능, 만료 기간 이상 갱신 | 통과 |
| loss_signals_stop | 권한 상실 시 중지 신호 및 완료 차단 | 통과 |
| wait_past_expiry | 락 대기 중 만료되면 완료 거부 | 통과 |
| unverified | 검증 미확인 시 완료 거부 | 통과 |

**한계** RETRY_WAIT 예약, 작업서 SHA 대조, Git 게시 전 HEAD 대조, AI 실호출, 복구 스케줄러는 미연동이다. T13의 DB 부분만 검증했다. 독립 검토 전이다. [운영지침](../wiki/운영지침.md)과 [PM-03](../40-tasks/PRJ-001-PM-03.md)에 따라 지도·개발현황·일지를 갱신했다.
