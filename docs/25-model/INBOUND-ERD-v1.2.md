---
status: approved
version: "1.2"
project: PRJ-001
date: 2026-12-14
---
# 반입 업무 ERD V1.2 · 승인본

[[00-Start|홈]] · [[ADR-002|승인 결정]] · [[REQ-002|업무 규칙]] · [[INV-001|수량 검산]] · [[Model|전체 모델]]

**2026-12-14 승인**  반입 업무에 속한 논리 엔터티는 8개다. 재고 엔진의 [[STOCK_SLICE]]와 [[WORK_EVENT]]는 기존 엔터티를 참조한다. 물리 테이블 개수와 DDL은 구현 설계에서 정한다.

![[Inbound-v1.2.svg]]

[편집용 ERD 열기](Inbound-v1.2.drawio) · [[PRJ-001-Inbound-Review-v1.2|오배송·재검 사례]] · [[PRJ-001-Inventory-ERD.pdf#page=4|과거 V1.1]]

## 관계도

```mermaid
erDiagram
    INBOUND_ORDER ||--o{ INBOUND_LINE : "예정 전표"
    INBOUND_LINE o|--o{ ARRIVAL_LINE : "선택 연결"
    ARRIVAL ||--o{ ARRIVAL_LINE : "실제 도착"
    ARRIVAL_LINE ||--o{ INSPECTION : "부분 검수 및 재검"
    ARRIVAL_LINE ||--o{ RECEIPT_LINE : "필수 출처"
    INSPECTION o|--o{ RECEIPT_LINE : "검수 필요 시"
    RECEIPT ||--o{ RECEIPT_LINE : "승인 묶음"
    STOCK_SLICE ||--o{ RECEIPT_LINE : "입고 대상"
    WORK_EVENT o|--o| RECEIPT_LINE : "반영 시 연결"
    ARRIVAL_LINE ||--o{ CUSTODY_MOVEMENT : "미인수 실물 이력"
    RECEIPT_LINE o|--o{ CUSTODY_MOVEMENT : "인수 전환 근거"
```

왼쪽의 `||`는 필수 1건, `o|`는 0~1건이다. 오른쪽의 `o{`는 0건 이상이다. 작성 중인 헤더는 상세가 없어도 되며 제출·승인 시에는 한 줄 이상이어야 한다. 인수 전환에 연결된 실물 이동은 해당 확정상세와 같은 도착상세를 가리켜야 한다.

## 한 행이 뜻하는 것

|설계 카드|업무명|기록 단위|
|---|---|---|
|[[INBOUND_ORDER]]|반입예정|한 화주와 한 센터에 대해 접수한 예정 전표 한 장이다.|
|[[INBOUND_LINE]]|반입예정상세|한 예정 전표에서 상품과 예정 수량을 약속한 한 줄이다.|
|[[ARRIVAL]]|상품도착|한 센터에 실물이 한 번 도착한 사건이다.|
|[[ARRIVAL_LINE]]|상품도착상세|한 도착에서 같은 실상품·화주·LOT·단위·처리 조건을 가진 실물 한 묶음이다.|
|[[INSPECTION]]|반입검수|한 도착상세의 특정 물량을 한 차수에 판정한 기록이다.|
|[[RECEIPT]]|반입확정|동일 화주와 센터의 확정상세를 한 번에 승인하는 전표 한 장이다.|
|[[RECEIPT_LINE]]|반입확정상세|한 도착상세에서 한 구획으로 인수한 한 번의 확정분이다.|
|[[CUSTODY_MOVEMENT]]|인수 전 실물 이동|한 도착상세에서 발생한 도착·이동·인수 전환·공급처 회수 중 한 사건이다.|

## 확정 한 줄에서 거슬러 읽기

1. [[RECEIPT_LINE]]의 ARRIVAL_LINE_ID는 반드시 있다. 실제 받은 상품과 LOT는 [[ARRIVAL_LINE]]에서 찾는다.
2. 예정이 있으면 INBOUND_LINE_ID를 따라가 예정 상품과 대조한다. 무예정은 승인 근거를 확인한다. [[RECEIPT]]에 예정 ID를 중복 저장하지 않는다.
3. 검수 필수이면 같은 도착의 유효한 판정과 잔량을 확인한다. 면제이면 면제 사유를 확인한다. 판정 ID가 비어 있는 것만으로 면제가 성립하지 않는다.
4. 구획과 실물을 대조한다. 확정 반영 시 미인수 실물에서 전환하고 보유재고에 한 번 더한다. 반영된 확정상세는 고유한 이벤트 하나에 연결한다.

## 경계와 확장

- 구매 연동은 [[PURCHASE_ORDER]]·[[PURCHASE_LINE]]을 참고한다. WMS 단독 사용 시 외부 문서 참조로 연결한다.
- 상품은 [[INBOUND_LINE]]의 PRODUCT_ID와 [[ARRIVAL_LINE]]의 ACTUAL_PRODUCT_ID를 별도로 보존한다. 두 필드는 각각 [[PRODUCT]]를 참조한다. 미식별 상품 처리 조건은 [[Decision]]을 따른다.
- 예정량 변경은 [[INBOUND_CHANGE]], 확정 후 적치는 [[PUTAWAY_MOVE]]에 남긴다. 미인수 이동과 적치를 구분한다.
- 원래의 V1.1 전표 연결도에서 반입 출처 경로는 이 문서를 우선한다. 반출·재고 엔진의 기존 관계는 유지한다.
