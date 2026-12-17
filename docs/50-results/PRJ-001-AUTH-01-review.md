# AUTH-01 및 P06-B-02 정책 반영 검토

2026-12-17 · main bea9028 · A7 V2.6 · [결정](../30-decisions/ADR-DEV-011-Count-Required.md)

## 정적 검토

- restrictions.rb의 resolve_count는 승인자만으로 통과하는 분기가 있다. verify_count_evidence는 persistent 조건에서만 소비한다. outbound_changes.rb의 감모에도 비영속 경로가 있다. 호출자가 임의 콜백을 넣을 때의 위험이며 외부 HTTP에서 재현했다고 판단하지 않는다.
- p06_test.rb test_02의 19번과 outbound_policy_test.rb count_stock 도우미를 확인했다. [SC 작업서](../40-tasks/PRJ-001-P06-B-02-SC.md)에 변경 방법과 거절·정상·롤백 기준을 기록했다.
- [AUTH-01](../30-decisions/ADR-DEV-012-AUTH-01.md)의 실제 사용자 매핑과 승인·실행 분리, 역할 목록, 감사 보존기간 및 발급자 선정은 미결이다.

## 검증 기록

GitHub 파일 읽기와 JavaScript 정적 비교를 사용했다. 엔터티 사전의 이름 집합을 비교해 V2.3 28개에서 COUNT_EVIDENCE만 추가한 29개를 확인했다. 15_count_evidence.sql의 26개 열과 FK 8개를 대조했다. SC 8개와 AUTH 7개의 세부 시험 ID 중복이 없다. 이번 변경의 예상 및 실제 업무 DML은 0건이다.

ruby bin/p06.rb 및 ruby bin/check.rb는 구현 변경이 없어 실행하지 않았다. SC와 AUTH 신규 동작, PostgreSQL 동시성, 성능 모두 미검증이다. 이전 CI의 230건을 이번 실행 실적으로 합산하지 않는다. 다음은 Claude Code의 SC 구현과 전후 시험이다.

## 변경 문서

- docs/25-model/PRJ-001-Integrated-ERD-v2.4.md
- docs/30-decisions/ADR-DEV-011-Count-Required.md
- docs/30-decisions/ADR-DEV-012-AUTH-01.md
- docs/40-tasks/PRJ-001-P06-B-02-SC.md
- docs/40-tasks/PRJ-001-Next-Plan.md
- docs/40-tasks/PRJ-001-Prototype-Progress.md
- docs/50-results/PRJ-001-Work-Log.md
- docs/50-results/PRJ-001-AUTH-01-review.md
- docs/40-tasks/PRJ-001-P06-B-02.md
- docs/00-Start.md
