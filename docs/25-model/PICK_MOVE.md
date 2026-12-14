---
status: study
version: "1.0"
---
# PICK_MOVE · 피킹실적

ERD V1.1 · 5, 6쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`PICK_ID`|피킹ID|
|FK|`ALLOCATION_ID`|할당ID|
|FK|`TO_SLICE_ID`|출고대기구획ID|
|—|`PICKED_QTY`|피킹수량|
|—|`PICKED_AT`|피킹시각|
|FK·UK|`EVENT_ID`|이동이벤트ID|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[WORK_EVENT]] · [[ALLOCATION]]

[[00-Start|홈]]
