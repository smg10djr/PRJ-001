---
status: study
version: "1.0"
---
# PRODUCT · 상품

ERD V1.1 · 1쪽 · [[INT-007]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`PRODUCT_ID`|상품ID|
|UK|`PRODUCT_CODE`|상품코드|
|—|`BASE_UOM`|기준단위|
|—|`LOT_CONTROL`|LOT관리여부|
|—|`QTY_SCALE`|수량소수자리|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — 자동 연결 없음

초기 v0.1의 같은 이름 — 상품 / FK —

[[00-Start|홈]]
