---
status: study
version: "1.0"
---
# PUTBACK_MOVE · 재적치실적

ERD V1.1 · 6쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`PUTBACK_ID`|재적치ID|
|FK|`PICK_ID`|피킹ID|
|FK|`CANCEL_ID`|취소ID|
|FK|`TO_SLICE_ID`|복귀구획ID|
|—|`RETURNED_QTY`|복귀수량|
|FK·UK|`EVENT_ID`|이동이벤트ID|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[WORK_EVENT]] · [[PICK_MOVE]] · [[OUTBOUND_CANCEL]]

[[00-Start|홈]]
