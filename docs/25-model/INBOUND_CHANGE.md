---
status: study
version: "1.0"
---
# INBOUND_CHANGE · 예정량 변경이력

> [!info] [[INBOUND-ERD-v1.2|반입 업무 V1.2]] · [[ADR-002|승인 기록]]
> 승인된 예정 변동은 [[INBOUND_LINE]]의 최초 수량과 구분한다. 동일 초과분의 중복 승인을 막는다.

ERD V1.1 · 4쪽 · [[INT-002]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`CHANGE_ID`|변경ID|
|FK|`INBOUND_LINE_ID`|예정상세ID|
|—|`CHANGE_TYPE`|초과승인·잔량취소|
|—|`CHANGE_QTY`|변경량|
|—|`REASON_CODE`|사유코드|
|—|`APPROVER_ID`|승인자ID|
|—|`APPROVED_AT`|승인시각|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[INBOUND_LINE]]

[[00-Start|홈]]
