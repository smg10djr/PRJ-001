---
status: study
version: "1.0"
---
# SHIPMENT_LINE · 반출확정상세

ERD V1.1 · 5, 6쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`SHIPMENT_LINE_ID`|확정상세ID|
|FK|`SHIPMENT_ID`|반출확정ID|
|—|`LINE_NO`|상세순번|
|FK|`CHECK_ID`|검수ID|
|—|`SHIPPED_QTY`|반출수량|
|FK·UK|`EVENT_ID`|반출이벤트ID|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[WORK_EVENT]] · [[OUTBOUND_CHECK]] · [[SHIPMENT]]

[[00-Start|홈]]
