# 반입 업무 논리 ERD V1.2

ADR-002 · REQ-002 | 반입 8종 · 참조 2종 · 관계 11건

왼쪽의 attr은 논리 속성 표시이며 물리 자료형은 미정이다. 따옴표 안에는 설계 카드의 역할을 표시했다. STOCK_SLICE와 WORK_EVENT는 외부 참조다.

```mermaid
erDiagram
    INBOUND_ORDER {
        attr INBOUND_ID PK "PK"
        attr OWNER_ID FK "FK"
        attr WAREHOUSE_ID FK "FK"
        attr DOC_NO "업무키"
        attr INBOUND_TYPE "구분"
        attr SOURCE_PARTY_ID FK "역할별FK"
        attr EXPECTED_DATE "일자"
        attr STATUS "상태"
    }
    INBOUND_LINE {
        attr INBOUND_LINE_ID PK "PK"
        attr INBOUND_ID FK "FK"
        attr LINE_NO "UK구성"
        attr PRODUCT_ID FK "FK"
        attr PLAN_QTY "수량"
        attr UOM_CODE "단위"
        attr PLAN_BASE_QTY "수량"
        attr SOURCE_SYSTEM "선택"
        attr SOURCE_DOC_TYPE "선택"
        attr SOURCE_DOC_NO "선택"
        attr SOURCE_LINE_NO "선택"
    }
    ARRIVAL {
        attr ARRIVAL_ID PK "PK"
        attr WAREHOUSE_ID FK "FK"
        attr ARRIVED_AT "시각"
        attr DOCK_LOCATION_ID FK "FK"
        attr STATUS "상태"
    }
    ARRIVAL_LINE {
        attr ARRIVAL_LINE_ID PK "PK"
        attr ARRIVAL_ID FK "FK"
        attr LINE_NO "UK구성"
        attr INBOUND_LINE_ID FK "선택FK"
        attr OWNER_ID FK "FK"
        attr ACTUAL_PRODUCT_ID FK "FK"
        attr LOT_ID FK "조건FK"
        attr ARRIVED_QTY "수량"
        attr UOM_CODE "단위"
        attr ARRIVED_BASE_QTY "수량"
        attr MATCH_STATUS "대조"
        attr INSPECTION_MODE "구분"
        attr STATUS "상태"
    }
    INSPECTION {
        attr INSPECTION_ID PK "PK"
        attr ARRIVAL_LINE_ID FK "FK"
        attr PORTION_NO "UK구성"
        attr REVISION_NO "UK구성"
        attr PASS_QTY "수량"
        attr FAIL_QTY "수량"
        attr STATUS "상태"
        attr INSPECTOR_ID "담당"
        attr INSPECTED_AT "시각"
    }
    RECEIPT {
        attr RECEIPT_ID PK "PK"
        attr OWNER_ID FK "FK"
        attr WAREHOUSE_ID FK "FK"
        attr APPROVER_ID "담당"
        attr CONFIRMED_AT "시각"
        attr STATUS "상태"
    }
    RECEIPT_LINE {
        attr RECEIPT_LINE_ID PK "PK"
        attr RECEIPT_ID FK "FK"
        attr LINE_NO "UK구성"
        attr ARRIVAL_LINE_ID FK "필수FK"
        attr INSPECTION_ID FK "선택FK"
        attr SLICE_ID FK "FK"
        attr CONFIRMED_QTY "수량"
        attr EVENT_ID FK, UK "FK·UK"
    }
    CUSTODY_MOVEMENT {
        attr CUSTODY_MOVE_ID PK "PK"
        attr ARRIVAL_LINE_ID FK "필수FK"
        attr FROM_LOCATION_ID FK "조건FK"
        attr TO_LOCATION_ID FK "조건FK"
        attr QTY "수량"
        attr MOVE_TYPE "구분"
        attr OCCURRED_AT "시각"
        attr RECEIPT_LINE_ID FK "선택FK"
    }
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
