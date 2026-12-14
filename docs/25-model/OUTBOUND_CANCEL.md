---
status: study
version: "1.0"
---
# OUTBOUND_CANCEL · 반출 잔량 취소

ERD V1.1 · 5, 6쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`CANCEL_ID`|취소ID|
|FK|`OUTBOUND_LINE_ID`|지시상세ID|
|—|`CANCEL_QTY`|취소수량|
|—|`REASON_CODE`|취소사유|
|—|`CANCELLED_AT`|취소시각|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[OUTBOUND_LINE]]

[[00-Start|홈]]
