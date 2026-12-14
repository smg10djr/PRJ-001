---
status: approved
version: "1.2"
project: PRJ-001
date: 2026-12-14
---
# RECEIPT_LINE · 반입확정상세

[[00-Start|홈]] · [[INBOUND-ERD-v1.2|반입 ERD]] · [[ADR-002|승인 기록]] · [[REQ-002|업무 규칙]] · [[INV-001|수량 검산]]

**한 행의 의미**  한 도착상세에서 한 구획으로 인수한 한 번의 확정분이다.

|속성|역할|업무 의미|
|---|---|---|
|`RECEIPT_LINE_ID`|PK|확정상세 식별자|
|`RECEIPT_ID`|FK|[[RECEIPT]] 승인 묶음|
|`LINE_NO`|UK구성|전표 안의 순번|
|`ARRIVAL_LINE_ID`|필수FK|[[ARRIVAL_LINE]] 실물 출처|
|`INSPECTION_ID`|선택FK|[[INSPECTION]] 판정. 증빙 있는 검수 면제 시만 생략|
|`SLICE_ID`|FK|[[STOCK_SLICE]] 인수 구획|
|`CONFIRMED_QTY`|수량|기준단위 확정량|
|`EVENT_ID`|FK·UK|[[WORK_EVENT]] 반영 완료 시 필수|

## 관계와 검증

- UK (RECEIPT_ID, LINE_NO). 독립적인 도착상세 필수 FK와 (ARRIVAL_LINE_ID, INSPECTION_ID) 복합 FK를 함께 둔다. 검수 필수 행은 같은 도착의 유효 판정이 있어야 한다. 면제 검증은 별도로 수행한다.
- 실제 상품·화주·센터·해당 LOT를 구획과 맞춘다. 같은 요청에 들어 있는 수량을 한도별로 합산하고 [[REQ-002]]의 상한을 확인한다.
- 인수 전환 시 [[CUSTODY_MOVEMENT]] 차감과 보유 증가를 연결한다. [[WORK_EVENT]]와 [[STOCK_LEDGER]] 반영 후 [[PUTAWAY_MOVE]]로 적치한다. 취소 이력은 원본과 함께 둔다.

## 숫자로 확인하기

같은 검수 합격 55개에서 C1 30개, C2 25개는 별개 상세와 이벤트다. C1을 그대로 재전송해도 합계 55개를 유지한다.

[[Model|전체 모델]] · [[PRJ-001-Inbound-Review-v1.2|설계 근거]]
