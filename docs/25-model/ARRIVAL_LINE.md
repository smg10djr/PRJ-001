---
status: approved
version: "1.2"
project: PRJ-001
date: 2026-12-14
---
# ARRIVAL_LINE · 상품도착상세

[[00-Start|홈]] · [[INBOUND-ERD-v1.2|반입 ERD]] · [[ADR-002|승인 기록]] · [[REQ-002|업무 규칙]] · [[INV-001|수량 검산]]

**한 행의 의미**  한 도착에서 같은 실상품·화주·LOT·단위·처리 조건을 가진 실물 한 묶음이다.

|속성|역할|업무 의미|
|---|---|---|
|`ARRIVAL_LINE_ID`|PK|도착상세 식별자|
|`ARRIVAL_ID`|FK|[[ARRIVAL]] 전표|
|`LINE_NO`|UK구성|전표 안의 순번|
|`INBOUND_LINE_ID`|선택FK|[[INBOUND_LINE]] 0~1건|
|`OWNER_ID`|FK|인수 대상 화주 [[PARTY]]|
|`ACTUAL_PRODUCT_ID`|FK|실제 확인한 [[PRODUCT]]. 미식별 도착 허용 시 확정 전까지 보완|
|`LOT_ID`|조건FK|LOT 관리 상품은 [[LOT]]를 확인|
|`ARRIVED_QTY`|수량|실도착 입력량|
|`UOM_CODE`|단위|실제 입력 단위|
|`ARRIVED_BASE_QTY`|수량|거래 시점 기준단위 실도착량|
|`MATCH_STATUS`|대조|일치·오배송·미연결 등|
|`INSPECTION_MODE`|구분|필수 또는 면제|
|`STATUS`|상태|처리 상태|

## 관계와 검증

- UK (ARRIVAL_ID, LINE_NO). 상품·LOT·단위·검수 방식이 다르면 분리한다. 한 줄에는 최대 한 예정만 연결한다. 다중 배분 관계는 확장 검토 대상이다.
- 무예정도 기록한다. 출처 미상 또는 미식별 시 원문·스캔 정보를 보존하고 확인 전 확정을 막는다. 원천 참조, 환산 근거, 예외 승인 증빙의 저장 방식은 물리 설계에서 정한다.
- [[INSPECTION]]과 [[CUSTODY_MOVEMENT]]의 공통 출처다. [[RECEIPT_LINE]]은 이 행을 반드시 참조한다. 검수 면제와 필수 물량을 한 줄에 섞지 않는다.

## 숫자로 확인하기

A 예정에 도착한 B 1 BOX는 B 12 EA로 기록하고 보류한다. 무예정 C 3 EA는 별도 행에 예정상세 ID 없이 등록한다.

[[Model|전체 모델]] · [[PRJ-001-Inbound-Review-v1.2|설계 근거]]
