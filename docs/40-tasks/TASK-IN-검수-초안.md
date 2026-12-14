---
project: PRJ-001
task_id: TASK-IN-검수
status: draft
source_version: "1.2"
---
# TASK-IN-검수 · 검수와 확정상세의 실물 출처 대조

[[ADR-002]] · [[REQ-002]] IN-05 · [[INBOUND-ERD-v1.2]] · [[RECEIPT_LINE]] · [[INSPECTION]]

검수 필수이고 검수 결과가 전달된 경우 두 기록의 ARRIVAL_LINE_ID가 모두 존재하며 일치하는지 확인하는 함수와 단위 테스트를 제안한다. 구현은 미승인이다.

|테스트 ID|확정상세 출처|검수 출처|기대값|
|---|---|---|---|
|TASK-IN-검수-T01|A1|A1|출처 검사 통과|
|TASK-IN-검수-T02|A1|A2|거부|
|TASK-IN-검수-T03|없음|A1|거부|
|TASK-IN-검수-T04|A1|없음|거부|

출처 검사만으로 인수를 승인할 수 없다. 유효 판정, 면제, 잔량, DB, 재고 반영과 API는 제외한다. 언어, ID 타입, 반환 규약, 허용 소스·테스트 경로, 실행 명령, 구현 결정 문서와 버전, 승인자와 일자는 미정이다.
