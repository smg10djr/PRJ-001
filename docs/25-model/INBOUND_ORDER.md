---
status: approved
version: "1.2"
project: PRJ-001
date: 2026-12-14
---
# INBOUND_ORDER · 반입예정

[[00-Start|홈]] · [[INBOUND-ERD-v1.2|반입 ERD]] · [[ADR-002|승인 기록]] · [[REQ-002|업무 규칙]] · [[INV-001|수량 검산]]

**한 행의 의미**  한 화주와 한 센터에 대해 접수한 예정 전표 한 장이다.

|속성|역할|업무 의미|
|---|---|---|
|`INBOUND_ID`|PK|예정 전표 식별자|
|`OWNER_ID`|FK|[[PARTY]]의 화주|
|`WAREHOUSE_ID`|FK|[[WAREHOUSE]]의 입고 센터|
|`DOC_NO`|업무키|예정 문서번호|
|`INBOUND_TYPE`|구분|구매·반품·센터이동 등 유입 유형|
|`SOURCE_PARTY_ID`|역할별FK|상품을 보내는 주체. 유형별 필수 여부는 정책으로 지정|
|`EXPECTED_DATE`|일자|예정일|
|`STATUS`|상태|등록·마감·취소 등 명시적 처리 상태|

## 관계와 검증

- [[INBOUND_LINE]]을 작성 중에는 0건, 제출 시에는 1건 이상 둔다. 구매발주가 없는 예정도 등록할 수 있다.
- 번호를 화주·센터별로 발번할 경우 (OWNER_ID, WAREHOUSE_ID, DOC_NO)를 유일하게 관리한다. 최종 발번 범위는 [[Decision]]에서 결정한다.
- 부분도착·부분확정은 유효 상세 수량에서 계산한다. 잔량 종결은 승인자와 사유를 남긴다.

## 숫자로 확인하기

I1에 A 100개를 등록해도 보유 증가량은 0개다. A 90개가 정상 도착하면 예정 잔량은 10개다.

[[Model|전체 모델]] · [[PRJ-001-Inbound-Review-v1.2|설계 근거]]
