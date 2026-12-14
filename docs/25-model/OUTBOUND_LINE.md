---
status: study
version: "1.0"
---
# OUTBOUND_LINE · 반출지시상세

ERD V1.1 · 5쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`OUTBOUND_LINE_ID`|지시상세ID|
|FK|`OUTBOUND_ID`|지시ID|
|FK|`SO_LINE_ID`|주문상세ID|
|—|`LINE_NO`|상세순번|
|—|`REQUESTED_QTY`|요청량|
|FK|`REQUIRED_LOT_ID`|지정로트(선택)|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[SALES_LINE]] · [[OUTBOUND_ORDER]]

[[00-Start|홈]]
