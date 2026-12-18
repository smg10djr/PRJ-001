---
status: study
updated: 2026-12-18
---
# REF-002 · ERPNext v15 재고 논리 ERD

[완료 보고서](../../50-results/PRJ-001-REF-002-Summary.md) · [위키 비교](../../wiki/아키텍처/ERPNext비교.md) · [72개 정의와 원본](catalog.md) · [필드 1,880개](fields.csv) · [관계 669개](relations.csv) · [검증과 재현](../../50-results/PRJ-001-REF-002-result.md)

**현재고에서 원장을 찾을 때 Bin의 ID로 조인할 수 없다.** Bin과 Stock Ledger Entry는 각각 상품과 창고를 참조한다. 특정 로트의 흐름은 원장의 묶음과 상세를 따라가야 한다. PRJ-001에서는 [재고구획과 원장](../PRJ-001-Physical-ERD-21021bd.md)을 구획 식별자로 연결한다.

## 1. 어떤 정의를 세었나

ERPNext v15의 표준 DocType 502개 중 Stock 모듈의 72개를 추출했다. 일반 문서 37개, 자식 30개, 단일 설정 등 Single 5개다. 나머지 모듈에서도 Stock을 직접 참조하는 DocType 82개를 찾았다. 숫자는 테이블 수나 독립 업무 수와 다르다.

| relations.csv의 scope | 건수 | 읽는 방법 |
|---|---:|---|
| internal | 191 | Stock 안의 정적 참조 |
| outgoing | 251 | Stock에서 외부로 나가는 정적 참조. Frappe 공통 문서 포함 |
| dynamic | 9 | target_or_selector는 대상 종류를 정하는 **필드명** |
| incoming | 218 | 다른 ERPNext 모듈에서 Stock으로 들어오는 정적 참조 |

Stock에서 시작하는 451건은 Link 406개, Table 36개, Dynamic Link 9개다. 같은 두 문서라도 필드마다 한 건으로 센다. 아래 그림은 주요 업무 경로만 표시한다. 전체 관계는 CSV에서 source와 target_or_selector 양쪽을 검색한다. fields.csv의 reqd는 JSON의 필수 입력 선언이다. 조건부 검증과 DB NOT NULL은 별도로 확인한다.

## 2. 현재고·원장·예약

점선은 논리 참조다. 양 끝의 수량 기호는 정적 필드 하나의 reqd를 기준으로 표시한다. 예를 들어 Bin 한 행은 Item 하나를 요구하고, Item 하나에 Bin이 0개 이상 존재할 수 있다. 원장의 선택 표시는 실제 전기 시 상품 생략이 가능하다는 뜻으로 해석하지 않는다.

```mermaid
erDiagram
    ITEM ||..o{ BIN : item_code
    WAREHOUSE ||..o{ BIN : warehouse
    ITEM |o..o{ STOCK_LEDGER_ENTRY : item_code
    WAREHOUSE |o..o{ STOCK_LEDGER_ENTRY : warehouse
    ITEM |o..o{ STOCK_RESERVATION_ENTRY : item_code
    WAREHOUSE |o..o{ STOCK_RESERVATION_ENTRY : warehouse
    BIN {
        string name PK
        string item_code
        string warehouse
        float actual_qty
    }
    STOCK_LEDGER_ENTRY {
        string name PK
        string voucher_type
        string voucher_no
        string voucher_detail_no
        float actual_qty
        float qty_after_transaction
    }
    STOCK_RESERVATION_ENTRY {
        string name PK
        float reserved_qty
        float delivered_qty
    }
```

- **PK와 업무키** · [Frappe MariaDB 스키마 생성 코드](https://github.com/frappe/frappe/blob/60bcacf2d515f87b31365c9c236740c1d9d938bb/frappe/database/mariadb/schema.py)는 일반 테이블에 name PK를 둔다. [Bin](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/bin/bin.py#L212)은 item_code와 warehouse를 묶어 유일성을 추가한다. Item.item_code와 Batch.batch_id 등 JSON 단일 unique 선언은 13개다.
- **원장 추적** · [Stock Ledger Entry](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_ledger_entry/stock_ledger_entry.json)의 voucher_type은 Link, voucher_no는 Dynamic Link, voucher_detail_no는 Data다. 상세 키만으로 모든 전표를 한 테이블에 조인하지 않는다. 문서 종류와 번호를 확인하고 해당 상세가 그 문서에 속하는지 검증한다.
- **예약 근거** · [Stock Reservation Entry](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reservation_entry/stock_reservation_entry.json)의 voucher_type 선택지는 Sales Order이며 from_voucher_type에는 Pick List와 Purchase Receipt가 있다. 주문과 예약을 유발한 문서를 따로 추적한다. 이 필드만으로 PRJ-001의 미할당·할당 전환을 동일하게 재현할 수 있는지는 미검증이다.

## 3. 로트와 일련번호

```mermaid
flowchart TD
  L["Stock Ledger Entry"] -->|serial_and_batch_bundle| B["Serial and Batch Bundle"]
  B -->|entries · Table| E["Serial and Batch Entry"]
  R["Stock Reservation Entry"] -->|sb_entries · Table| E
  E -->|batch_no| T["Batch"]
  E -->|serial_no| N["Serial No"]
  T -->|item| I["Item"]
  N -->|item_code| I
```

두 부모가 같은 자식 **정의**를 사용한다. 같은 상세 행을 공유한다는 의미는 없다. [Frappe 자식 필드](https://github.com/frappe/frappe/blob/60bcacf2d515f87b31365c9c236740c1d9d938bb/frappe/model/__init__.py)의 parenttype, parentfield, parent로 소속을 구분한다. 예를 들어 예약 하위 행을 조회할 때는 Stock Reservation Entry와 sb_entries 및 해당 예약 번호를 함께 확인한다. 묶음 기준 수불과 예약 상세를 로트 번호만으로 조인하면 다대다 중복이 생길 수 있다.

## 4. 입고·이동·출하·실사

화살표는 필드를 가진 문서에서 참조 대상으로 향한다. Table은 자식 목록이고 나머지는 Link다. 처리 시간 순서는 [EX-007](../../50-results/PRJ-001-EX-007-Row-Trace.md)을 따른다.

```mermaid
flowchart TD
  P["Purchase Receipt"] -->|items · Table| PI["Purchase Receipt Item"]
  PI -->|quality_inspection| Q["Quality Inspection"]
  PI -->|warehouse| W["Warehouse"]
  PI -->|rejected_warehouse| W
  M["Stock Entry"] -->|items · Table| MI["Stock Entry Detail"]
  MI -->|s_warehouse| W
  MI -->|t_warehouse| W
  C["Stock Reconciliation"] -->|items · Table| CI["Stock Reconciliation Item"]
  CI -->|warehouse| W
```

```mermaid
flowchart TD
  D["Delivery Note"] -->|items · Table| DI["Delivery Note Item"]
  DI -->|against_pick_list| P["Pick List"]
  P -->|locations · Table| PI["Pick List Item"]
  DI -->|item_code| I["Item"]
  PI -->|item_code| I
  DI -->|quality_inspection| Q["Quality Inspection"]
```

EX-007의 불량 10개는 인수 전 반송이다. rejected_warehouse가 있다는 사실만으로 같은 처리라고 볼 수 없다. 입고 전표 확정 시 불량 10개에 대한 원장이 생성되는지 확인한다. 출하 50개는 이전 검수 잔량 20개와 신규 30개를 사용한다. against_pick_list는 피킹 문서까지 연결하므로 검수별 소비량의 증거는 추가로 찾아야 한다.

## 5. PRJ-001에 적용할 판단 기준

| 쟁점 | 현재 판단 | 검증할 질문 |
|---|---|---|
| Bin과 STOCK_SLICE | 집계 수준을 맞춘 뒤 대조 | 화주 A와 B의 재고가 섞여도 출고 권한을 분리할 수 있는가? |
| Batch와 LOT | Batch.item은 Item 참조, batch_id는 단일 unique | 다른 상품에 동일 제조 로트 번호가 들어오면 업무번호와 내부 키를 어떻게 분리하는가? |
| 위치 이동 | 출발·도착 창고 참조를 별도로 보존 | 같은 창고 내 두 위치를 이동할 때 창고 합계와 위치별 원장이 일치하는가? |
| 원장·예약 | 실물 수불과 예약 상세를 별개로 추적 | 예약 80을 할당할 때 가용 10이 유지되는가? |

설치 DB의 FK·인덱스와 동적 사용자 정의 필드, 런타임 검증은 이번 정적 모델 범위 밖이다. PRJ-001의 테이블 통합·분리 결정은 유지한다.
