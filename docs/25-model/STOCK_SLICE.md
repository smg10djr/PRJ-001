---
status: study
version: "1.0"
---
# STOCK_SLICE · 재고구획

ERD V1.1 · 1, 6쪽 · [[INT-007]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`SLICE_ID`|구획ID|
|FK|`OWNER_ID`|소유자ID|
|FK|`WAREHOUSE_ID`|센터ID|
|FK|`LOCATION_ID`|위치ID|
|FK|`PRODUCT_ID`|상품ID|
|FK|`LOT_ID`|로트ID(선택)|
|—|`STOCK_STATUS`|재고상태|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[PRODUCT]] · [[LOT]] · [[LOCATION]] · [[WAREHOUSE]]

초기 v0.1의 같은 이름 — 재고 세부 관리대상 / FK `position_id` → `STOCK_POSITION`; `identity_id` → `STOCK_IDENTITY`; `layer_id` → `RECEIPT_LAYER` (선택); `set_id` → `RESTRICTION_SET`; `pool_id` → `STOCK_POOL` (선택)

[[00-Start|홈]]
