---
status: study
version: "1.0"
---
# PURCHASE_LINE · 발주상세

> [!info] [[INBOUND-ERD-v1.2|반입 업무 V1.2]] · [[ADR-002|승인 기록]]
> [[INBOUND_LINE]]에 외부 원천 문서를 기록한다. 내부 PO_LINE_ID 연결은 ERP와 통합할 때만 선택한다.

ERD V1.1 · 4쪽 · [[INT-002]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`PO_LINE_ID`|발주상세ID|
|FK|`PO_ID`|발주ID|
|—|`LINE_NO`|상세순번|
|FK|`PRODUCT_ID`|상품ID|
|—|`ORDER_QTY`|발주수량|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[PRODUCT]] · [[PURCHASE_ORDER]]

[[00-Start|홈]]
