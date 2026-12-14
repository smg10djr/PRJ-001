---
status: study
version: "1.0"
---
# STOCK_LEDGER · 재고수불원장

ERD V1.1 · 1, 6쪽 · [[INT-007]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK·FK|`BUSINESS_DATE`|업무일자|
|PK·FK|`EVENT_ID`|이벤트ID|
|PK|`LEG_NO`|변동순번|
|FK|`SLICE_ID`|구획ID|
|—|`MOVEMENT_TYPE`|수불유형|
|—|`SIGNED_QTY`|증감수량|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[STOCK_SLICE]] · [[WORK_EVENT]]

초기 v0.1의 같은 이름 — 재고수불원장 / FK `event_id` → `WORK_EVENT`; `slice_id` → `STOCK_SLICE`

[[00-Start|홈]]
