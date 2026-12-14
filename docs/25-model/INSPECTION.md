---
status: approved
version: "1.2"
project: PRJ-001
date: 2026-12-14
---
# INSPECTION · 반입검수

[[00-Start|홈]] · [[INBOUND-ERD-v1.2|반입 ERD]] · [[ADR-002|승인 기록]] · [[REQ-002|업무 규칙]] · [[INV-001|수량 검산]]

**한 행의 의미**  한 도착상세의 특정 물량을 한 차수에 판정한 기록이다.

|속성|역할|업무 의미|
|---|---|---|
|`INSPECTION_ID`|PK|판정 식별자|
|`ARRIVAL_LINE_ID`|FK|[[ARRIVAL_LINE]] 실물 출처|
|`PORTION_NO`|UK구성|서로 겹치지 않는 물량 번호|
|`REVISION_NO`|UK구성|같은 물량의 판정 차수|
|`PASS_QTY`|수량|기준단위 합격|
|`FAIL_QTY`|수량|기준단위 불합격|
|`STATUS`|상태|유효·대체됨 등 판정 상태|
|`INSPECTOR_ID`|담당|검수자|
|`INSPECTED_AT`|시각|검수 일시|

## 관계와 검증

- UK (ARRIVAL_LINE_ID, PORTION_NO, REVISION_NO). 물량별 유효 판정은 최대 한 건이다. 유효 합격과 불합격의 합은 실도착량 이하다.
- UK (ARRIVAL_LINE_ID, INSPECTION_ID)는 [[RECEIPT_LINE]]의 복합 참조를 받는다.
- 재검 시 기존 차수는 보존한다. 이전 확정분은 같은 물량의 기사용량으로 이어받는다. 새 합격량이 이미 인수한 양보다 작으면 차이 정정 또는 별도 승인 절차를 먼저 거친다.

## 숫자로 확인하기

60개 중 40개의 35/5 판정을 38/2로 대체하고 나머지 20개가 합격했다. 유효 합격은 58개다. 첫 물량에서 이미 30개를 확정했다면 그 물량의 추가 한도는 8개다.

[[Model|전체 모델]] · [[PRJ-001-Inbound-Review-v1.2|설계 근거]]
