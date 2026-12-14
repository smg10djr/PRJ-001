---
project: PRJ-001
status: generated
source_decision: ADR-002
source_version: "1.2"
scope: inbound-logical-model
---

# 반입 논리 ERD V1.2 검토본

[[ADR-002]] · [[REQ-002]] · [[INBOUND-ERD-v1.2]]

구현 승인 제외. 수정은 원본에서 진행한다.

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

## 업무 규칙

|규칙|검증해야 할 조건|대상|
|---|---|---|
|IN-01 계획|구매 모듈 없이 상품·수량·단위를 기록한다. 원천 식별값과 최초 예정량을 보존한다. 승인된 변경을 중복 계산하지 않는다.|[[INBOUND_ORDER]] · [[INBOUND_LINE]]|
|IN-02 실물|실제 상품과 단위는 별도로 남긴다. 무예정 도착은 기록하되 확인 전 확정은 보류한다. 오배송은 해당 예정량을 자동 소진하지 않는다.|[[ARRIVAL]] · [[ARRIVAL_LINE]]|
|IN-03 단위|입력량·단위·기준수량과 거래 당시 환산비 또는 버전을 보존한다. 판정과 확정은 상품별 기준단위로 검증한다.|[[INBOUND_LINE]] · [[ARRIVAL_LINE]]|
|IN-04 검수|동일 물량의 유효 판정은 최대 하나다. 도착별 유효 합격과 불합격의 합은 실도착량 이하다. 재검 전 확정 이력을 차감한다.|[[INSPECTION]]|
|IN-05 출처|확정상세에는 도착상세가 필수다. 검수 필수 시 같은 도착의 유효 검수, 면제 시 면제 근거를 확인한다. 화주·센터·상품·해당 LOT를 대조한다.|[[RECEIPT]] · [[RECEIPT_LINE]]|
|IN-06 상한|필수 검수는 물량별 순확정이 유효 합격 이하여야 한다. 면제는 도착별 인수 가능량을 한도로 한다. 회수·격리 수량을 제외하고 공통 예정 한도도 지킨다.|[[INSPECTION]] · [[INBOUND_CHANGE]]|
|IN-07 실사|미인수 실물은 이동 이력을 남기고 확정 물량과 중복 산입하지 않는다. 인수 전환 합계와 반영된 확정량을 대조한다.|[[CUSTODY_MOVEMENT]]|
|IN-08 취소|반영 전 취소는 보유량을 바꾸지 않는다. 반영 후 오류는 후속 이동·출고를 점검하고 원이벤트 참조 역수불로 남긴다. 실제 반송은 별도로 기록한다.|[[WORK_EVENT]] · [[STOCK_LEDGER]]|

## 속성 사전

### [[INBOUND_ORDER]] · 반입예정

한 화주와 한 센터에 대해 접수한 예정 전표 한 장이다.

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

### [[INBOUND_LINE]] · 반입예정상세

한 예정 전표에서 상품과 예정 수량을 약속한 한 줄이다.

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

### [[ARRIVAL]] · 상품도착

한 센터에 실물이 한 번 도착한 사건이다.

|속성|역할|업무 의미|
|---|---|---|
|`ARRIVAL_ID`|PK|도착 식별자|
|`WAREHOUSE_ID`|FK|[[WAREHOUSE]]의 실도착 센터|
|`ARRIVED_AT`|시각|실제 도착 일시|
|`DOCK_LOCATION_ID`|FK|[[LOCATION]]의 하역장|
|`STATUS`|상태|도착 전표 처리 상태|

### [[ARRIVAL_LINE]] · 상품도착상세

한 도착에서 같은 실상품·화주·LOT·단위·처리 조건을 가진 실물 한 묶음이다.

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

### [[INSPECTION]] · 반입검수

한 도착상세의 특정 물량을 한 차수에 판정한 기록이다.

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

### [[RECEIPT]] · 반입확정

동일 화주와 센터의 확정상세를 한 번에 승인하는 전표 한 장이다.

|속성|역할|업무 의미|
|---|---|---|
|`RECEIPT_ID`|PK|승인 묶음 식별자|
|`OWNER_ID`|FK|[[PARTY]]의 화주|
|`WAREHOUSE_ID`|FK|[[WAREHOUSE]]의 센터|
|`APPROVER_ID`|담당|승인자|
|`CONFIRMED_AT`|시각|승인 완료 일시|
|`STATUS`|상태|작성·승인·취소 등 처리 상태|

### [[RECEIPT_LINE]] · 반입확정상세

한 도착상세에서 한 구획으로 인수한 한 번의 확정분이다.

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

### [[CUSTODY_MOVEMENT]] · 인수 전 실물 이동

한 도착상세에서 발생한 도착·이동·인수 전환·공급처 회수 중 한 사건이다.

|속성|역할|업무 의미|
|---|---|---|
|`CUSTODY_MOVE_ID`|PK|실물 이동 식별자|
|`ARRIVAL_LINE_ID`|필수FK|[[ARRIVAL_LINE]] 실물 출처|
|`FROM_LOCATION_ID`|조건FK|출발 [[LOCATION]]|
|`TO_LOCATION_ID`|조건FK|도착 [[LOCATION]]|
|`QTY`|수량|기준단위 이동량|
|`MOVE_TYPE`|구분|도착·내부이동·인수전환·회수|
|`OCCURRED_AT`|시각|실물 이동 일시|
|`RECEIPT_LINE_ID`|선택FK|인수 전환의 근거 [[RECEIPT_LINE]]|

## 승인 경계

이 결정은 V1.1의 구매 반입 전제와 반입 관련 관계만 대체한다. 기존 7쪽 ERD는 당시 모델의 근거로 보존한다. 기존 수량 엔진과 반출 모델은 유지한다. [[ADR-001]]의 기술 선택, 구현 승인, 데이터 이전과 운영 배포는 이 결정에 포함되지 않는다.

## 정책으로 남긴 질문

- 오배송·무예정·대체 인수의 승인권자와 증빙, 초과 허용률, 자동 부분 확정 여부
- 소유권 이전 시점, 격리 실물 실사 책임과 업체별 발번 범위
- 여러 예정 전표를 한 승인에 묶는 조건, 면제 대상과 재검 물량의 현장 식별 방법

위 질문은 [[Decision]]에서 별도로 추적한다. 실무 정책을 정할 때까지 예제 수량을 공통 운영값으로 사용하지 않는다.

## 입력 파일과 SHA-256

- docs/30-decisions/ADR-002.md `3d70551d668bfc6f2d09f57029ddaebf83cd0cf8d2647e7d9884026b66b4e0e8`
- docs/20-spec/REQ-002.md `f2d2505fe9079b2a69a52669aa28452d46b7922174a25690e64e8e944b14f2e0`
- docs/25-model/INBOUND-ERD-v1.2.md `19cceaccf1059254250550c5b39bd44bce5d7f3b781e791588c1e5bfee4dd92f`
- docs/25-model/INBOUND_ORDER.md `70011d8a687a13b3d5349ac5fb40d60a9a2eb0be7cef6e14fe9481d9efcb1929`
- docs/25-model/INBOUND_LINE.md `680ef4cd992949608db0daee8e9da0e136123fe01892121b34a83f73ebb1babf`
- docs/25-model/ARRIVAL.md `9c79a1e1ff48bb97b6694041240f4134e7c8f4813687fb38e1a43455c6b481d0`
- docs/25-model/ARRIVAL_LINE.md `3ae755efdbbda9ec6f885ea7b561943c6a7084638790938ef54e25a052faacb6`
- docs/25-model/INSPECTION.md `5e73cadd42224d0a049fff5a9ec9b1d946bfe3a42a149fd84837c5401f18d613`
- docs/25-model/RECEIPT.md `7fc16ae02885d85c367a89066508b13fb5a4ebb6d2de4c4766aff77d5c064b27`
- docs/25-model/RECEIPT_LINE.md `6bd4ef7d2ab48c273cc84ccdb4a822938c9c70996c8e3371dcb4b355248cf963`
- docs/25-model/CUSTODY_MOVEMENT.md `10400df31044f38c1d2b2b8e9c2d6396661836c5ae38b5540870d221cf8edeea`
