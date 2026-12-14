---
status: study
version: "1.0"
---
# SALES_LINE · 주문상세

ERD V1.1 · 5쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`SO_LINE_ID`|주문상세ID|
|FK|`SO_ID`|주문ID|
|—|`LINE_NO`|상세순번|
|FK|`PRODUCT_ID`|상품ID|
|—|`ORDER_QTY`|주문수량|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[PRODUCT]] · [[SALES_ORDER]]

[[00-Start|홈]]
