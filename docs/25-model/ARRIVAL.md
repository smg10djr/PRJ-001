---
status: approved
version: "1.2"
project: PRJ-001
date: 2026-12-14
---
# ARRIVAL · 상품도착

[[00-Start|홈]] · [[INBOUND-ERD-v1.2|반입 ERD]] · [[ADR-002|승인 기록]] · [[REQ-002|업무 규칙]] · [[INV-001|수량 검산]]

**한 행의 의미**  한 센터에 실물이 한 번 도착한 사건이다.

|속성|역할|업무 의미|
|---|---|---|
|`ARRIVAL_ID`|PK|도착 식별자|
|`WAREHOUSE_ID`|FK|[[WAREHOUSE]]의 실도착 센터|
|`ARRIVED_AT`|시각|실제 도착 일시|
|`DOCK_LOCATION_ID`|FK|[[LOCATION]]의 하역장|
|`STATUS`|상태|도착 전표 처리 상태|

## 관계와 검증

- [[ARRIVAL_LINE]]에 상품·화주·예정 연결을 기록한다. 제출 시 적어도 한 줄이 필요하다.
- 하역장은 도착 센터에 속해야 한다. 계획과 실제 시각을 나누고, 도착만으로 보유재고를 늘리지 않는다.

## 숫자로 확인하기

같은 예정의 60개와 40개가 서로 다른 날 도착하면 두 도착 전표가 생긴다. 한 번에 두 LOT가 오면 같은 전표 안에서 두 줄로 나눈다.

[[Model|전체 모델]] · [[PRJ-001-Inbound-Review-v1.2|설계 근거]]
