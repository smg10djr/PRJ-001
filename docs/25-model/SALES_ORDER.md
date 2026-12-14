---
status: study
version: "1.0"
---
# SALES_ORDER · 판매주문

ERD V1.1 · 5쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`SO_ID`|주문ID|
|UK|`SO_NO`|주문번호|
|FK|`CUSTOMER_ID`|고객ID|
|—|`ORDERED_AT`|주문시각|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — 자동 연결 없음

[[00-Start|홈]]
