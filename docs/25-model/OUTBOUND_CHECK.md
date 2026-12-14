---
status: study
version: "1.0"
---
# OUTBOUND_CHECK · 반출검수

ERD V1.1 · 5쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`CHECK_ID`|검수ID|
|FK|`PICK_ID`|피킹ID|
|—|`PASS_QTY`|합격수량|
|—|`FAIL_QTY`|불합격수량|
|—|`CHECKED_AT`|검수시각|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[PICK_MOVE]]

[[00-Start|홈]]
