---
status: study
version: "1.0"
---
# RESERVATION · 재고예약

ERD V1.1 · 5쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`RESERVATION_ID`|예약ID|
|FK·UK|`OUTBOUND_LINE_ID`|지시상세ID|
|FK|`WAREHOUSE_ID`|센터ID|
|FK|`OWNER_ID`|소유자ID|
|FK|`PRODUCT_ID`|상품ID|
|—|`RESERVED_QTY`|예약잔량|
|—|`ALLOCATED_QTY`|할당잔량|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[PRODUCT]] · [[WAREHOUSE]] · [[OUTBOUND_LINE]]

초기 v0.1의 같은 이름 — 재고예약 / FK `request_line_id` → `DOC_LINE`

[[00-Start|홈]]
