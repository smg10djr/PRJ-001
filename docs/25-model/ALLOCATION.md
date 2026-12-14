---
status: study
version: "1.0"
---
# ALLOCATION · 구획별 할당

ERD V1.1 · 5쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`ALLOCATION_ID`|할당ID|
|FK|`RESERVATION_ID`|예약ID|
|FK|`SLICE_ID`|피킹원구획ID|
|—|`ASSIGNED_QTY`|최초할당량|
|—|`OPEN_QTY`|미출고할당량|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[STOCK_SLICE]] · [[RESERVATION]]

초기 v0.1의 같은 이름 — 실제 보관위치 할당 / FK `coverage_id` → `RESERVE_COVERAGE`; `slice_id` → `STOCK_SLICE`

[[00-Start|홈]]
