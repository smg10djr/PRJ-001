---
status: study
version: "1.0"
---
# LOT · 제조 로트

ERD V1.1 · 1쪽 · [[INT-007]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`LOT_ID`|로트ID|
|FK|`PRODUCT_ID`|상품ID|
|FK|`MFR_PARTY_ID`|제조사ID|
|—|`LOT_NO`|제조로트번호|
|—|`EXPIRY_DATE`|유통기한|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[PRODUCT]]

초기 v0.1의 같은 이름 — 제조 LOT / FK `product_id` → `PRODUCT`; `manufacturer_id` → `PARTY`

[[00-Start|홈]]
