---
status: study
version: "1.0"
---
# STOCK_BALANCE · 현재고

ERD V1.1 · 1, 6쪽 · [[INT-007]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK·FK|`SLICE_ID`|구획ID|
|—|`ON_HAND_QTY`|보유수량|
|—|`ALLOCATED_QTY`|할당수량|
|—|`REVISION_NO`|변경차수|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[STOCK_SLICE]]

초기 v0.1의 같은 이름 — 현재 보유재고 / FK `slice_id` → `STOCK_SLICE`

[[00-Start|홈]]
