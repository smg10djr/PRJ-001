---
status: study
version: "1.0"
---
# STOCK_AVAIL_CTRL · 가용재고 제어

ERD V1.1 · 5쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK·FK|`WAREHOUSE_ID`|센터ID|
|PK·FK|`OWNER_ID`|소유자ID|
|PK·FK|`PRODUCT_ID`|상품ID|
|—|`UNALLOC_RESERVED_QTY`|미할당예약량|
|—|`REVISION_NO`|변경차수|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[PRODUCT]] · [[WAREHOUSE]]

[[00-Start|홈]]
