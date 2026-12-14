---
status: study
project: PRJ-001
date: 2026-12-14
tags: [PRJ-001, 데이터모델링, 반입]
---

# V1.1 구매 입고 사례 · 반입 엔터티 9개와 테이블 설계

> [!info] [[INBOUND-ERD-v1.2|반입 업무 V1.2]] · [[ADR-002|승인 기록]]
> 아래 9개는 V1.1 구매 입고 학습 사례다. 현재 WMS 반입은 구매 2개를 ERP 연동으로 분리하고 미인수 실물 이동 1개를 추가해 8개다. 물리 테이블 분할은 구현 단계에서 정한다.

[[복습 02 분할 반입]] · [[INT-002]] · [[INV-001]] · [[PRJ-001-Inventory-ERD.pdf#page=4|반입 ERD 4쪽]]

> [!summary] V1.1 사례의 전제
> V1.1의 일반 구매 반입에서는 질문에 나온 9개를 각각 테이블로 두는 안이 적합하다. 반입예정은 계획 한 장, 상품도착은 실제 도착 한 번, 반입확정은 승인 한 번이다. 이 셋은 서로 횟수가 다를 수 있다. 핵심 수량 엔진 9개와는 별도 범위다.

## 1. 한 번의 승인으로 두 검수분을 처리하는 예

기초 0, 예정 100, 동일 상품·LOT·입고대기 구획이다. 오늘의 추가 확정 20개와 30개를 한 승인으로 묶어 본다.

|예정상세|도착상세|검수|합격|불합격|어제 승인 R1|오늘 승인 R2|합격 후 미확정|
|---|---|---|---:|---:|---:|---:|---:|
|I1-1|D1-1 60개|Q1|55|5|30|20|5|
|I1-1|D2-1 40개|Q2|40|0|0|30|10|
|합계|||95|5|30|50|15|

**반입확정 헤더**는 승인 시각과 승인자를 한 번 기록한다.

|RECEIPT_ID|INBOUND_ID|CONFIRMED_AT|APPROVER_ID|
|---|---|---|---|
|R1|I1|어제 15시|U01|
|R2|I1|오늘 16시|U02|

**반입확정상세**는 어떤 검수분을 얼마만큼 어느 구획에 반영했는지를 남긴다.

|RECEIPT_LINE_ID|RECEIPT_ID|LINE_NO|INSPECTION_ID|SLICE_ID|CONFIRMED_QTY|EVENT_ID|
|---|---|---:|---|---|---:|---|
|C1|R1|1|Q1|S1|30|E1|
|C2|R2|1|Q1|S1|20|E2|
|C3|R2|2|Q2|S1|30|E3|

R2를 보면 한 승인으로 여러 검수분을 처리했다. Q1을 보면 한 검수분을 두 번에 나누어 승인했다. 합계 80개를 산출할 때는 확정상세 세 행만 더한다. 오늘 두 건을 각각 별도로 승인했다면 헤더는 총 3건이고 상세는 여전히 3건이다.

## 2. 속성과 관계

설계도에 있는 키와 속성을 옮겼다. 관계선은 한쪽 행이 반대편 몇 행에 연결되는지 나타낸다. 아래 도표는 반입 업무 내부의 FK 관계만 그렸다. 소유자·상품·센터·재고구획·이벤트 등 외부 참조는 속성 목록에 표시한다.

```mermaid
erDiagram
    PURCHASE_ORDER ||--|{ PURCHASE_LINE : "발주 품목"
    PURCHASE_LINE ||--o{ INBOUND_LINE : "분할 예정"
    INBOUND_ORDER ||--|{ INBOUND_LINE : "예정 품목"
    INBOUND_LINE ||--o{ ARRIVAL_LINE : "분할 도착"
    ARRIVAL ||--|{ ARRIVAL_LINE : "도착 품목"
    ARRIVAL_LINE ||--o{ INSPECTION : "부분 검수"
    INBOUND_ORDER ||--o{ RECEIPT : "예정별 승인"
    RECEIPT ||--|{ RECEIPT_LINE : "확정 품목"
    INSPECTION ||--o{ RECEIPT_LINE : "분할 확정"
    PURCHASE_ORDER["구매발주"] {
        id PO_ID PK "발주ID"
        text PO_NO UK "발주번호"
        id SUPPLIER_ID FK "공급업체ID"
        time ORDERED_AT "발주시각"
    }
    PURCHASE_LINE["발주상세"] {
        id PO_LINE_ID PK "발주상세ID"
        id PO_ID FK "발주ID"
        number LINE_NO "상세순번"
        id PRODUCT_ID FK "상품ID"
        qty ORDER_QTY "발주수량"
    }
    INBOUND_ORDER["반입예정"] {
        id INBOUND_ID PK "예정ID"
        text DOC_NO "예정번호"
        id OWNER_ID FK "소유자ID"
        id WAREHOUSE_ID FK "센터ID"
        time EXPECTED_DATE "예정일"
    }
    INBOUND_LINE["반입예정상세"] {
        id INBOUND_LINE_ID PK "예정상세ID"
        id INBOUND_ID FK "예정ID"
        id PO_LINE_ID FK "발주상세ID"
        number LINE_NO "상세순번"
        qty PLAN_QTY "최초예정량"
    }
    ARRIVAL["상품도착"] {
        id ARRIVAL_ID PK "도착ID"
        id WAREHOUSE_ID FK "센터ID"
        time ARRIVED_AT "도착시각"
    }
    ARRIVAL_LINE["도착상세"] {
        id ARRIVAL_LINE_ID PK "도착상세ID"
        id ARRIVAL_ID FK "도착ID"
        id INBOUND_LINE_ID FK "예정상세ID"
        number LINE_NO "상세순번"
        id LOT_ID FK "로트ID(선택)"
        qty ARRIVED_QTY "도착수량"
    }
    INSPECTION["반입검수"] {
        id INSPECTION_ID PK "검수ID"
        id ARRIVAL_LINE_ID FK "도착상세ID"
        qty PASS_QTY "합격량"
        qty FAIL_QTY "불합격량"
        id INSPECTOR_ID "검수자ID"
        time INSPECTED_AT "검수시각"
    }
    RECEIPT["반입확정"] {
        id RECEIPT_ID PK "반입확정ID"
        id INBOUND_ID FK "예정ID"
        time CONFIRMED_AT "확정시각"
        id APPROVER_ID "승인자ID"
    }
    RECEIPT_LINE["반입확정상세"] {
        id RECEIPT_LINE_ID PK "확정상세ID"
        id RECEIPT_ID FK "반입확정ID"
        number LINE_NO "상세순번"
        id INSPECTION_ID FK "검수ID"
        id SLICE_ID FK "입고대기구획ID"
        qty CONFIRMED_QTY "확정수량"
        id EVENT_ID FK, UK "반입이벤트ID"
    }
```

도표 내 id, qty, time은 학습용 분류다. Oracle 자료형과 길이는 물리 설계 때 결정한다. PK는 한 행을 식별하는 기본키, FK는 다른 행을 참조하는 외래키, UK는 중복 금지 키다. 전표 상세에는 (헤더 ID, LINE_NO) 조합도 유일하게 관리한다.

### 1. 구매발주 · [[PURCHASE_ORDER]]

한 행은 공급업체에 발주한 문서 한 장이다.

|키|컬럼|의미|
|---|---|---|
|PK|`PO_ID`|발주ID|
|UK|`PO_NO`|발주번호|
|FK|`SUPPLIER_ID`|공급업체ID|
|—|`ORDERED_AT`|발주시각|

### 2. 발주상세 · [[PURCHASE_LINE]]

한 행은 발주서 내 한 상품의 발주 한 줄이다.

|키|컬럼|의미|
|---|---|---|
|PK|`PO_LINE_ID`|발주상세ID|
|FK|`PO_ID`|발주ID|
|—|`LINE_NO`|상세순번|
|FK|`PRODUCT_ID`|상품ID|
|—|`ORDER_QTY`|발주수량|

### 3. 반입예정 · [[INBOUND_ORDER]]

한 행은 특정 소유자와 센터에 대한 예정 전표 한 장이다.

|키|컬럼|의미|
|---|---|---|
|PK|`INBOUND_ID`|예정ID|
|—|`DOC_NO`|예정번호|
|FK|`OWNER_ID`|소유자ID|
|FK|`WAREHOUSE_ID`|센터ID|
|—|`EXPECTED_DATE`|예정일|

### 4. 반입예정상세 · [[INBOUND_LINE]]

한 행은 발주상세에 배정한 예정수량 한 줄이다.

|키|컬럼|의미|
|---|---|---|
|PK|`INBOUND_LINE_ID`|예정상세ID|
|FK|`INBOUND_ID`|예정ID|
|FK|`PO_LINE_ID`|발주상세ID|
|—|`LINE_NO`|상세순번|
|—|`PLAN_QTY`|최초예정량|

### 5. 상품도착 · [[ARRIVAL]]

한 행은 센터에서 기록한 실제 도착 한 번이다.

|키|컬럼|의미|
|---|---|---|
|PK|`ARRIVAL_ID`|도착ID|
|FK|`WAREHOUSE_ID`|센터ID|
|—|`ARRIVED_AT`|도착시각|

### 6. 도착상세 · [[ARRIVAL_LINE]]

한 행은 그 도착에서 특정 예정상세와 LOT에 해당하는 수량 한 줄이다.

|키|컬럼|의미|
|---|---|---|
|PK|`ARRIVAL_LINE_ID`|도착상세ID|
|FK|`ARRIVAL_ID`|도착ID|
|FK|`INBOUND_LINE_ID`|예정상세ID|
|—|`LINE_NO`|상세순번|
|FK|`LOT_ID`|로트ID(선택)|
|—|`ARRIVED_QTY`|도착수량|

### 7. 반입검수 · [[INSPECTION]]

한 행은 한 도착상세의 일부 또는 전부를 검사한 결과 한 건이다.

|키|컬럼|의미|
|---|---|---|
|PK|`INSPECTION_ID`|검수ID|
|FK|`ARRIVAL_LINE_ID`|도착상세ID|
|—|`PASS_QTY`|합격량|
|—|`FAIL_QTY`|불합격량|
|—|`INSPECTOR_ID`|검수자ID|
|—|`INSPECTED_AT`|검수시각|

### 8. 반입확정 · [[RECEIPT]]

한 행은 한 예정 전표에 대해 한 번에 승인한 묶음이다.

|키|컬럼|의미|
|---|---|---|
|PK|`RECEIPT_ID`|반입확정ID|
|FK|`INBOUND_ID`|예정ID|
|—|`CONFIRMED_AT`|확정시각|
|—|`APPROVER_ID`|승인자ID|

### 9. 반입확정상세 · [[RECEIPT_LINE]]

한 행은 한 검수의 합격분 중 한 재고구획에 실제로 반영한 수량 한 줄이다.

|키|컬럼|의미|
|---|---|---|
|PK|`RECEIPT_LINE_ID`|확정상세ID|
|FK|`RECEIPT_ID`|반입확정ID|
|—|`LINE_NO`|상세순번|
|FK|`INSPECTION_ID`|검수ID|
|FK|`SLICE_ID`|입고대기구획ID|
|—|`CONFIRMED_QTY`|확정수량|
|FK·UK|`EVENT_ID`|반입이벤트ID|

## 3. 합칠 수 있는지 판단하는 질문

- 한 예정에 실제 도착이 두 번 일어나는가? 그렇다면 단일 도착일 컬럼으로 두 번의 사실을 기록할 수 없다.
- 한 번의 승인으로 여러 상세가 처리되는가? 그렇다면 승인자와 승인시각을 헤더에 한 번 저장하고 각 상세에서 참조한다.
- 하나의 도착이 반드시 한 상품 한 LOT로 끝나고 앞으로도 도착 단위의 독립 정보가 필요 없는가? 그렇다면 도착 헤더와 상세를 합친 한 테이블도 후보가 된다.
- 반입검수는 왜 상세가 없을까? 이 설계에서는 검수 한 건이 특정 도착상세에 대한 한 번의 판정이다. 한 검사성적서로 여러 도착상세를 묶어 관리한다면 검수 헤더와 상세로 분리할 근거가 생긴다.

## 4. 구현 시 확인할 두 가지

1. RECEIPT가 가리키는 예정 전표와 검수 → 도착상세 → 예정상세를 역추적한 전표가 같아야 한다. 개별 FK만 두면 서로 다른 전표를 잘못 연결할 수 있다.
2. 같은 검수 Q1에 C1과 C2가 있으므로 단순 조인하면 합격량 55가 두 번 나타난다. 확정량을 검수ID별로 먼저 집계한 뒤 검수와 연결한다. 아래는 역분개가 없는 예제다.

```sql
WITH confirmed AS (
    SELECT inspection_id, SUM(confirmed_qty) AS qty
      FROM receipt_line
     GROUP BY inspection_id
)
SELECT i.inspection_id, i.pass_qty,
       NVL(c.qty, 0) AS confirmed_qty,
       i.pass_qty - NVL(c.qty, 0) AS remaining_qty
  FROM inspection i
  LEFT JOIN confirmed c ON c.inspection_id = i.inspection_id
 WHERE i.inspection_id IN (:q1, :q2)
 ORDER BY i.inspection_id;
```

기대값은 Q1 55 − 50 = 5개, Q2 40 − 30 = 10개다. SQL은 설명용이며 DB에서 실행하지 않았다.
