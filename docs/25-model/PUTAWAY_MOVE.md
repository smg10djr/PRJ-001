---
status: study
version: "1.0"
---
# PUTAWAY_MOVE · 적치실적

> [!info] [[INBOUND-ERD-v1.2|반입 업무 V1.2]] · [[ADR-002|승인 기록]]
> [[RECEIPT_LINE]] 반영 이후의 보유재고 이동이다. 인수 전 실물 이동은 [[CUSTODY_MOVEMENT]]에 기록한다.

ERD V1.1 · 4, 6쪽 · [[INT-002]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`PUTAWAY_ID`|적치ID|
|FK|`RECEIPT_LINE_ID`|확정상세ID|
|FK|`TO_SLICE_ID`|보관구획ID|
|—|`MOVED_QTY`|적치수량|
|—|`MOVED_AT`|적치시각|
|FK·UK|`EVENT_ID`|이동이벤트ID|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[WORK_EVENT]] · [[RECEIPT_LINE]]

[[00-Start|홈]]
