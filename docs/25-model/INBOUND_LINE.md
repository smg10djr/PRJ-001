---
status: approved
version: "1.2"
project: PRJ-001
date: 2026-12-14
---
# INBOUND_LINE · 반입예정상세

[[00-Start|홈]] · [[INBOUND-ERD-v1.2|반입 ERD]] · [[ADR-002|승인 기록]] · [[REQ-002|업무 규칙]] · [[INV-001|수량 검산]]

**한 행의 의미**  한 예정 전표에서 상품과 예정 수량을 약속한 한 줄이다.

|속성|역할|업무 의미|
|---|---|---|
|`INBOUND_LINE_ID`|PK|예정상세 식별자|
|`INBOUND_ID`|FK|[[INBOUND_ORDER]] 전표|
|`LINE_NO`|UK구성|전표 안의 순번|
|`PRODUCT_ID`|FK|[[PRODUCT]]의 예정 상품|
|`PLAN_QTY`|수량|입력한 예정량|
|`UOM_CODE`|단위|입력 단위|
|`PLAN_BASE_QTY`|수량|거래 시점의 기준단위 예정량|
|`SOURCE_SYSTEM`|선택|원천 시스템|
|`SOURCE_DOC_TYPE`|선택|발주·반품승인·센터이동 등|
|`SOURCE_DOC_NO`|선택|원천 문서번호|
|`SOURCE_LINE_NO`|선택|원천 상세번호|

## 관계와 검증

- UK (INBOUND_ID, LINE_NO). 내부 [[PURCHASE_LINE]]의 PO_LINE_ID는 ERP 통합 시에만 추가할 수 있다. 원천 참조가 없는 예정도 상품을 식별할 수 있다.
- [[ARRIVAL_LINE]] 여러 건이 연결된다. 일치 여부와 예정 차감 허용 여부를 구별한다. 환산비 또는 적용 버전을 보존한다.
- 최초 예정량은 보존하고 [[INBOUND_CHANGE]]의 승인된 변경과 허용 정책을 반영한다. 같은 초과량을 두 번 허용하지 않는다.

## 숫자로 확인하기

A 10 BOX × 10 EA = 100 EA. A 90 EA와 오배송 B 12 EA를 연결해도 정상 도착은 A 90 EA다.

[[Model|전체 모델]] · [[PRJ-001-Inbound-Review-v1.2|설계 근거]]
