# PRJ-001 P05-A~E · 반출 예외 처리 구현과 검증

2026-12-17 · Git 기준 305c1fd · [정책 ADR-DEV-007](../30-decisions/ADR-DEV-007-Outbound-Exceptions.md) · [EX-008](PRJ-001-EX-008.md)

사용자가 승인한 5개 정책과 순차 개발 요청에 따라 구획 차단과 실사 종결을 별도 단계로 나눴다. 아래 순서와 저장 구조는 이번 SQLite 실습을 위해 개발자가 선택했다. 사용자 개별 승인이나 운영 물리 설계 확정으로 기록하지 않는다.

|결과|범위|인수 시험|
|---|---|---|
|[P05-A](../50-results/PRJ-001-P05-A-result.md)|부족 구획 통제|EX8-03A|
|[P05-B](../50-results/PRJ-001-P05-B-result.md)|실사 승인과 감모|EX8-03B|
|[P05-C](../50-results/PRJ-001-P05-C-result.md)|반출검수 불합격 격리|EX8-04B|
|[P05-D](../50-results/PRJ-001-P05-D-result.md)|부분 복귀와 취소|EX8-04A·04C|
|[P05-E](../50-results/PRJ-001-P05-E-result.md)|부족 처리 이력|EX8-03C|

## 명령 계약과 원자성

기존 Executor.call의 request_key, source_id, effective_date, authorize를 공통으로 쓴다. 동일 키와 정규화된 입력은 저장된 응답을 재사용한다. 같은 키의 다른 입력, 마감일 신규 명령, 권한 오류는 변경을 남기지 않는다. 명령·사건·원장·업무 이력과 응답은 한 트랜잭션이다.

|신규 시나리오|필수 업무 입력|효과|
|---|---|---|
|SHORTAGE_COUNT|hold_id, evidence_id, counted_qty|0도 허용. 장부 − 실사량이 0부터 부족 보류량 사이일 때만 해제한다. 차이가 있으면 ADJUST_OUT을 별도로 기록한다.|
|CHECK_DISPOSE|outbound_line_id, check_id, evidence_id, disposition, dispose_qty|PASS는 재검수 합격, DAMAGE는 불량으로 이동, WRONG_PICK은 원위치로 이동, MISSING은 실사로 확정된 부족만 장부·확보에서 차감한다.|
|PICK_TASK_CANCEL|outbound_line_id, task_line_id, cancel_qty|실물·확보·주문량을 그대로 두고 작업 잔량만 줄인다.|
|SHORTAGE_ASSIGN|outbound_line_id, case_id, assignee_id|미해결 또는 조사 중인 건에 담당자 변경 이력을 남긴다.|

실사와 검수 처분에는 별도 서버 인수 `approval:`이 필요하다. 서버가 명령, 창고·화주·상품, 증빙과 정규화 입력을 검사하고 승인자 양의 정수 ID를 반환해야 한다. 실사는 장부량과 구획 ID도 전달한다. 콜백 누락은 거절한다. 실사용 전 실제 역할·증빙·일회성 승인 확인을 연결한다.

## 신규 SQLite 실습 DB만 적용

- [01_schema.sql](../../app/prj001/db/01_schema.sql)과 [10_shipping.sql](../../app/prj001/db/10_shipping.sql)은 빈 실습 DB 생성용이다. 기존 데이터 이관이나 운영 DDL을 실행하지 않았다. 기존 DB에 덮어쓰지 않는다. A7 핵심 7개 테이블의 컬럼과 기존 인덱스를 유지했다. 별도 CREATE INDEX 및 트리거 추가는 없다.
- 업무 이력 2개를 추가했다. check_action의 PK는 (event_id, check_id)이며 원검수와 사건을 참조한다. shortage_entry의 PK는 (case_id, event_id)이며 최초 사건 ID를 case_id로 쓴다. 원사건, 처리 사건, 지시 상세, 보류 및 구획을 참조한다. 새 PK에 SQLite 자동 인덱스가 생긴다.
- v_count_block은 실사 중인 구획을 식별한다. v_availability는 해당 구획의 기여분을 0으로 두고 미할당 예약은 한 번만 뺀다. 음수는 기존 예약을 충당하지 못하는 수량이다. v_reassignment는 재배정이 필요한 기존 할당이다.
- v_check_remaining의 사용 가능량은 최초 합격 + 재합격 − 출하 사용 − 검수 취소다. fail_qty는 미처리 불합격량이다. 불합격은 출고대기에서 논리적으로 분리한다. 원본 outbound_check의 합격·불합격량은 보존한다.
- v_shortage_status의 unresolved_qty는 발생 − 즉시 재할당 − 추가 확보 − 감량이다. investigation_open은 실사 진행 여부다. 두 값이 모두 0이어야 해당 건이 끝난다. coverage_event_id와 count_event_id로 처리 근거를 찾아간다. 원 명령 응답은 대기열로 쓰지 않는다.
- 기존 DB를 이관하려면 과거 보류와 검수 사용량, 부족 발생·처리의 복원 가능성을 먼저 대조해야 한다. 과거 담당자나 해결 근거를 추정해서 채우지 않는다. 이관과 PostgreSQL 설계는 별도 검토 대상이다.

## 실행 결과

Ruby 3.3.14, Active Record 8.0.2, SQLite 3.50.3. app/prj001에서 실행했다. 각 시험 명령은 ruby 뒤에 아래 경로와 인자를 붙인다.

|명령|시험 수|검증 수|
|---|---:|---:|
|test/a7_test.rb --seed 1234|115|1294|
|test/precision_test.rb --seed 1234|5|184|
|../labs/be007/reservation_test.rb --seed 1234|7|62|
|../labs/p03_04/integrity_test.rb --seed 1234|9|35|
|../labs/review_p05_chatgpt/recheck.rb --seed 1234|7|83|
|합계|143|1658|

실패·오류·건너뜀 0. [반출 정책 시험](../../app/prj001/test/outbound_policy_test.rb) 30건은 A7에 포함된다. [독립 회귀 시험](../../app/labs/review_p05_chatgpt/recheck.rb)은 이전 반례의 기대값을 승인 정책에 맞췄다. 대체 후보 0개 및 12개 추가 시 보류 SUM 조회는 각각 8회였다. 이 수치는 전체 응답시간이나 운영 부하 측정값이 아니다.

bin/a7.rb, test/replay.rb, bin/crosswalk.rb, ../labs/p03_01/verify.rb도 통과했다. EX-007의 20단계, 비교 대상 28개 표 78행, 통합 원장 14행을 확인했다. 28은 기존 시뮬레이션의 비교 대상 수이며 신규 업무 이력 2개는 EX-008에서 별도로 검사했다.

다음은 P06 통합 검증이다. PostgreSQL 다중 세션·대량 성능·실운영 승인 연계·기존 DB 이관은 미검증이다. G1~G4 통과나 배포를 선언하지 않는다.
