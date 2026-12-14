---
status: study
version: "1.0"
---
# SHIPMENT · 반출확정

ERD V1.1 · 5쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`SHIPMENT_ID`|반출확정ID|
|FK|`OUTBOUND_ID`|지시ID|
|—|`CONFIRMED_AT`|확정시각|
|—|`APPROVER_ID`|승인자ID|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[OUTBOUND_ORDER]]

[[00-Start|홈]]
