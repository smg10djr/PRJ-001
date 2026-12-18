---
status: study
updated: 2026-12-18
---
# REF-002 — ERPNext 재고관리 ERD 역설계 완료 보고서

[위키 비교](../wiki/아키텍처/ERPNext비교.md) · [ERPNext 상세 ERD 4종](../25-model/REF-002/PRJ-001-REF-002-ERD.md) · [PRJ-001 물리 ERD](../25-model/PRJ-001-Physical-ERD-21021bd.md)

ERPNext v15의 표준 재고 모델을 소스에서 추출해 PRJ-001 A7 V2.6과 비교했다. **가장 큰 차이는 현재고와 원장을 연결하는 방법이다.** ERPNext는 상품과 창고를 기준으로 집계하고, PRJ-001은 화주·위치·LOT·상태까지 구분한 재고구획으로 수불을 추적한다. 다화주 물류센터의 출고 근거를 보존하기 위해 현재 구획 식별자를 유지할 것을 권고한다.

## 1. 분석 범위와 결과

| 항목 | 결과 |
|---|---:|
| ERPNext 전체 표준 DocType | 502개 |
| Stock 모듈 DocType | 72개 |
| 일반 문서 / 자식 / Single | 37 / 30 / 5개 |
| 필드 정의(화면 배치 요소 포함) | 1,880개 |
| Stock 내부 정적 참조 | 191건 |
| Stock에서 외부로 나가는 정적 참조 | 251건 |
| Stock의 동적 참조 | 9건 |
| 다른 모듈에서 Stock을 참조하는 필드 | 218건 |
| **관계 필드 합계** | **669건** |

DocType은 Frappe의 문서 정의 단위다. Single 설정과 자식 정의가 포함되므로 72개를 물리 테이블 수로 해석하지 않는다. 관계는 참조 필드별로 세며 같은 두 문서 사이에도 출발·도착 창고처럼 여러 관계가 있을 수 있다.

## 2. 현재고와 수불원장

화살표는 각 필드가 가리키는 대상 또는 자식 목록을 나타낸다.

### ERPNext

```mermaid
flowchart TD
  B["Bin · 현재고"] -->|item_code| I["Item"]
  B -->|warehouse| W["Warehouse"]
  L["Stock Ledger Entry · 수불원장"] -->|item_code| I
  L -->|warehouse| W
  L -->|serial_and_batch_bundle| G["Serial and Batch Bundle"]
  G -->|entries| E["Serial and Batch Entry"]
  E -->|batch_no| T["Batch"]
```

Bin의 actual_qty는 현재 보유량이고 Stock Ledger Entry의 actual_qty는 해당 수불의 증감량이다. 원장에서 Bin ID를 직접 찾는 대신 같은 상품과 창고를 기준으로 수량을 대조한다. 로트별 수량은 묶음의 상세까지 확인한다.

### PRJ-001

```mermaid
flowchart TD
  L["STOCK_LEDGER · 수불원장"] -->|event_id| E["WORK_EVENT · 업무사건"]
  L -->|slice_id| S["STOCK_SLICE · 재고구획"]
  S --> A["창고 · 보관위치"]
  S --> B["화주 · 상품"]
  S --> C["LOT · 재고상태"]
```

구획 아래 세 상자는 식별 속성을 묶어 표시했다. 예를 들어 같은 창고의 동일 상품 100개 중 화주 A가 60개, B가 40개를 보유한다면 창고 합계는 100개다. A의 출고 후보는 최대 60개이며 예약·할당·보류에 따라 실제 가용량은 더 줄어든다. 이 때문에 집계 수량과 출고 가능 수량을 따로 검증해야 한다.

## 3. 예약과 로트 상세의 재사용

```mermaid
flowchart TD
  R["Stock Reservation Entry"] -->|sb_entries| E["Serial and Batch Entry"]
  B["Serial and Batch Bundle"] -->|entries| E
  E -->|batch_no| T["Batch"]
  E -->|serial_no| N["Serial No"]
```

예약과 로트 묶음은 같은 자식 정의를 사용한다. 개별 행의 소속은 parenttype, parentfield, parent로 구분한다. 같은 LOT 번호만으로 예약과 수불 상세를 조인하면 수량을 중복 집계할 수 있다. PRJ-001에서 공통화를 검토할 때도 원문서와 각 상세의 소속을 복원할 수 있어야 한다.

## 4. 식별자와 참조 방식

| 관점 | ERPNext v15 | PRJ-001 A7 V2.6 |
|---|---|---|
| 식별자 | 일반 테이블의 name PK | 엔터티별 ID |
| 현재고 유일성 | Bin의 상품 + 창고 복합 유일성 선언 | 창고·화주·상품·위치·LOT·상태 |
| 관계 | Link, Dynamic Link, Table | 명시적 FK 중심 |
| 원문서 추적 | voucher_type, voucher_no, voucher_detail_no | 명령·업무사건·원장과 관련 문서 키 |
| 상세 재사용 | 부모 종류·필드·번호로 구분 | 업무별 관계와 구획 ID 중심 |

Stock Ledger Entry의 voucher_no는 대상 문서 종류에 따라 달라지는 Dynamic Link다. voucher_detail_no는 일반 Data 필드이므로 고정 FK로 간주할 수 없다.

## 5. 산출물과 검증 범위

- [상세 ERD 4종](../25-model/REF-002/PRJ-001-REF-002-ERD.md)에서 현재고·예약, LOT, 입고·이동·실사, 출하·피킹 경로를 확인한다.
- [DocType 색인](../25-model/REF-002/catalog.md)에서 72개 정의의 원본 소스로 이동할 수 있다.
- [필드 명세](../25-model/REF-002/fields.csv)와 [관계 명세](../25-model/REF-002/relations.csv)는 문서명과 필드명으로 대조한다.
- [검증 결과 및 추출 코드](PRJ-001-REF-002-result.md)에 ERPNext와 Frappe의 고정 커밋, 재현 명령과 검증 결과를 기록했다.

[역설계 커밋 77f0a7e](https://github.com/smg10djr/PRJ-001/commit/77f0a7e8ed72a925f4b5146db7db01cfa058abd2)에서 관계 669건을 원본 JSON과 대조하고 반복 생성한 색인과 CSV의 바이트 일치를 확인했다. 이번 완료 범위는 정적 역설계다. 설치 DB 제약, 사용자 정의 필드, EX-007 실행, 동시성 및 성능은 미검증이다.

## 6. 다음 과제 REF-003

상품·창고·화주·위치·LOT를 같은 데이터로 매핑한다. 화주별 출고 분리, 창고 내 위치 이동, 상품 간 제조 LOT 번호 중복, 불량품의 인수 전후 처리, ERP 연계 시 구획 키의 유지 가능성을 검증한다. 기존 A7 설계 변경은 별도 검토 사항이다.
