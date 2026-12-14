---
status: study
version: "1.0"
---
# PURCHASE_ORDER · 구매발주

> [!info] [[INBOUND-ERD-v1.2|반입 업무 V1.2]] · [[ADR-002|승인 기록]]
> ERP 구매 전표다. WMS는 발주 전표 없이도 반품과 이동 예정, 무예정 실물을 접수할 수 있다.

ERD V1.1 · 4쪽 · [[INT-002]] · [[Model]]

|키|속성|업무 의미|
|---|---|---|
|PK|`PO_ID`|발주ID|
|UK|`PO_NO`|발주번호|
|FK|`SUPPLIER_ID`|공급업체ID|
|—|`ORDERED_AT`|발주시각|

동명 FK와 PK를 가진 참조 후보 (별칭·복합키 관계는 도면에서 확인) — 자동 연결 없음

[[00-Start|홈]]
