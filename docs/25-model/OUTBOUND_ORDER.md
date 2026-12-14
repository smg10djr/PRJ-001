---
status: study
version: "1.0"
---
# OUTBOUND_ORDER · 반출지시

ERD V1.1 · 5쪽 · [[INT-003]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`OUTBOUND_ID`|지시ID|
|—|`DOC_NO`|지시번호|
|FK|`OWNER_ID`|소유자ID|
|FK|`WAREHOUSE_ID`|센터ID|
|—|`REQUESTED_DATE`|출고요청일|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[WAREHOUSE]]

[[00-Start|홈]]
