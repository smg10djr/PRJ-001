---
status: study
version: "1.0"
---
# LOCATION · 보관위치

ERD V1.1 · 1쪽 · [[INT-007]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`LOCATION_ID`|위치ID|
|FK|`WAREHOUSE_ID`|센터ID|
|—|`LOCATION_CODE`|위치코드|
|—|`LOCATION_TYPE`|위치유형|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — [[WAREHOUSE]]

[[00-Start|홈]]
