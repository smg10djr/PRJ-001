---
project: PRJ-001
id: REF-003
status: study
updated: 2026-12-18
---
# REF-003 · 상품·창고·화주·보관위치·LOT 데이터 모델 심층 비교

[위키 비교](../wiki/아키텍처/ERPNext비교.md) · [재고구획](../wiki/데이터모델/재고구획.md) · [REF-002 역설계](../25-model/REF-002/PRJ-001-REF-002-ERD.md) · [PRJ-001 물리 ERD](../25-model/PRJ-001-Physical-ERD-21021bd.md)

**권고는 STOCK_SLICE의 여섯 가지 구분 기준을 유지하고, ERP 연계 전에 외부 상품코드와 제조 LOT 번호의 식별 범위를 정하는 것이다.** 현재 SQLite 모델은 다른 화주의 구획을 주문에 할당하는 오류를 차단한다. 반면 서로 다른 외부 번호가 어느 내부 상품·LOT를 뜻하는지는 현재 실험용 마스터만으로 결정할 수 없다.

검토 기준은 ERPNext v15 cd8b39d와 PRJ-001 main ef8e219의 A7 V2.6이다. ERPNext는 소스를 읽었고 PRJ-001은 [01_schema.sql](https://github.com/smg10djr/PRJ-001/blob/ef8e2191fd6ef173690836a2efacef6e67e0c634/app/prj001/db/01_schema.sql)을 SQLite 메모리 DB에서 실행했다. 아래 예제는 EX-007과 별개의 다화주 시험이다.

## 1. 같은 창고에 100개가 있으면 A가 70개를 출고할 수 있는가?

W01, P001, 보관장, 정상 상태로 통일했다. 로트 L01의 상품은 같고 화주별 소유 수량은 다르다. 숫자 ID 1과 2를 각각 화주 A와 B로 표기한다.

| 구획 | 화주 | 위치 | LOT | 보유 | A의 L01 주문 후보 |
|---|---|---|---|---:|---:|
| 1 | A | S1 | L01 | 30 | 30 |
| 2 | A | S2 | L01 | 20 | 20 |
| 3 | A | S2 | L02 | 10 | 0 |
| 4 | B | S1 | L01 | 40 | 0 |
| 합계 | | | | 100 | 50 |

**A의 70개 주문은 10개 부족하다. L01만 허용하면 20개 부족하다.** 주문량 70은 설명을 위한 계산이다. 실제 제약 시험에서는 A의 10개 주문에 B의 구획 4를 연결했다. B에게 수량이 충분해도 SQLite는 해당 연결을 거절했다.

ERPNext에서 W01을 하나의 Warehouse로 두면 기본 Bin은 상품·창고 한 조합이다. S1과 S2를 각각 하위 Warehouse로 두면 위치별 합계는 70과 30이다. 두 방식 모두 S1의 70 중 A가 가진 30을 식별하려면 화주 정보가 더 필요하다.

## 2. 업무 단위별 비교

| 구분 | ERPNext v15에서 확인한 구조 | PRJ-001에서 확인한 구조 | 설계 판단 |
|---|---|---|---|
| 상품 | Item의 item_code, stock_uom, variant_of, has_batch_no | PRODUCT는 product_id만 가진 실험용 마스터 | 판매 코드, 내부 재고 단위, 단위 환산 기준을 구분한다. |
| 창고 | Warehouse의 parent_warehouse, is_group, company | WAREHOUSE가 LOCATION의 상위 범위 | 회사와 위탁 화주를 별개로 매핑한다. |
| 화주 | Inventory Dimension으로 원장에 축을 추가할 수 있음. Bin 기본 키에는 화주가 없음 | PARTY를 owner_id로 참조하고 주문·가용·구획에 전달 | 소유권, 납품처, 로그인 사용자의 접근 권한을 각각 검증한다. |
| 위치 | 하위 Warehouse 또는 추가 차원으로 모델링 검토 | LOCATION에 소속 창고와 RECEIVING·STORAGE·STAGING 유형 | 같은 물류센터 안의 이동과 창고 간 이동을 구분한다. |
| LOT | Batch 한 건은 Item 한 개를 참조. batch_id는 단독 유일 | LOT의 PK는 lot_id, 상품 일치는 복합 FK로 검증 | 내부 LOT ID와 인쇄된 제조번호의 범위를 분리한다. |
| 상태 | 입고의 rejected_warehouse, 검수 문서, Batch 속성 등 경로가 다름 | STOCK_SLICE.stock_status와 STOCK_HOLD를 분리 | 인수 여부, 품질 상태, 일시적 출고 제한을 별도로 판단한다. |

### 상품과 LOT의 관계

[Item 정의](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/item/item.json)와 [Batch 정의](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/batch/batch.json), [Batch 번호·만료일 처리](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/batch/batch.py#L125-L226), [상품 일치 검사](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/serial_and_batch_bundle/serial_and_batch_bundle.py#L1706-L1724)를 대조했다. 한 상품에 여러 Batch가 가능하다. Batch 하나가 여러 상품을 나타내지는 않는다.

PRJ-001의 LOT(lot_id PK, product_id FK)도 같은 방향이다. UNIQUE(lot_id, product_id)는 STOCK_SLICE가 두 값을 함께 참조할 수 있게 한다. **이 제약은 상품별 제조번호 중복을 검사하지 않는다.** 이 DDL에는 제조번호·제조일·유통기한 컬럼이 없다. lot_id가 NULL이면 상품과 LOT의 결합 검사가 적용되지 않는다. 로트 필수 상품을 정하려면 별도의 상품 정책과 입력 검증이 필요하다.

예를 들어 상품 P1과 P2에 제조번호 2401이 인쇄돼 있으면 내부 LOT ID를 두 개 발급하고 2401을 원문으로 보존하는 방식을 권고한다. 같은 P1에서도 제조사별 중복이 가능한지 먼저 확인한다. 화주 변경 후에도 동일한 실물 로트를 추적해야 한다면 owner_id를 제조 LOT의 유일키에 자동으로 포함하지 않는다.

### 창고와 위치의 선택

[Warehouse의 부모·회사 검사](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/warehouse/warehouse.py#L104-L117)와 [원장의 그룹 창고 검사](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_ledger_entry/stock_ledger_entry.py#L400-L409)를 확인했다. 그룹은 계층을 묶고 하위 창고를 수불 대상으로 쓰는 구조다.

| ERPNext 매핑 대안 | S1에서 S2로 10개 이동 시 기대 | 확인할 위험 |
|---|---|---|
| S1·S2를 하위 창고로 매핑 | 위치별 Bin 70→60, 30→40 | 센터 단위 예약에 여러 창고를 합산해야 한다. |
| W01 한 창고와 위치 차원 | 창고 총량 100 유지, 차원별 잔량 이동 | 이동 양쪽의 차원 값과 피킹·예약 필터가 유지되는지 시험한다. |
| 화주별 하위 창고 | A와 B의 창고 키가 다름 | 실제 위치 공유, 화주 이전, 창고 수 증가를 검토한다. |

이는 매핑 가설이다. ERPNext에서 실제 전표를 전기한 측정값은 없다. PRJ-001은 LOCATION과 WAREHOUSE를 복합 FK로 묶어 타 창고 위치를 차단한다. 입고장·출고장에 보유한 실물도 존재하지만 새 주문 가용량에는 보관장만 포함한다.

### 화주별 조회와 예약은 따로 검증한다

1. [Inventory Dimension](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/inventory_dimension/inventory_dimension.py#L164-L178)은 자식 문서와 Item·Warehouse·Batch·Serial No를 추가 차원의 기준 문서에서 제외한다. [필드 생성 코드](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/inventory_dimension/inventory_dimension.py#L261-L299)는 Stock Ledger Entry에 사용자 정의 필드를 추가한다.
2. [Stock Balance 보고서](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/report/stock_balance/stock_balance.py#L190-L241)는 차원별 표시와 필터를 처리한다. [원장 검증](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_ledger_entry/stock_ledger_entry.py#L208-L219)은 설정에 따라 차원별 음수 재고를 점검한다.
3. 반면 [표준 예약 가능량 함수](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/stock_reservation_entry/stock_reservation_entry.py#L525-L557)는 상품·창고, 선택적 batch_no와 제외할 예약을 받는다. 일반 분기에서는 상품·창고의 잔량에서 유효한 미출하 예약을 차감한다. 이 경로에서 화주 인자를 확인하지 못했다. [Bin의 유일성 선언](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/bin/bin.py#L212)도 상품·창고 조합이다.
4. 따라서 화주 차원을 추가한 뒤 A 60, B 40에서 A가 70을 예약하는 시험을 별도로 해야 한다. 합격 기준은 전량 예약 불허, B의 잔량·예약 불변이다. 부분 예약 허용 여부는 업무 정책에 따른다. ERPNext가 실제로 잘못 예약했다고 판정한 것은 아니다.

PRJ-001에서는 [권한 스키마](https://github.com/smg10djr/PRJ-001/blob/ef8e2191fd6ef173690836a2efacef6e67e0c634/app/prj001/db/16_auth.sql)의 SCOPE_GRANT가 사용자별 창고·화주 범위를 표현한다. 복합 FK는 데이터의 소속을 보장하지만 로그인 사용자의 열람·수정 권한까지 보장하지 않는다. 이번 시험은 권한 API를 호출하지 않았다.

## 3. PRJ-001의 구획 키와 가용량

```mermaid
erDiagram
    WAREHOUSE ||--o{ LOCATION : contains
    WAREHOUSE ||--o{ STOCK_AVAIL_CTRL : warehouse_id
    PARTY ||--o{ STOCK_AVAIL_CTRL : owner_id
    PRODUCT ||--o{ STOCK_AVAIL_CTRL : product_id
    PRODUCT ||--o{ LOT : product_id
    STOCK_AVAIL_CTRL ||--o{ STOCK_SLICE : scope
    LOCATION ||--o{ STOCK_SLICE : location_warehouse
    LOT |o--o{ STOCK_SLICE : lot_product
    STOCK_AVAIL_CTRL ||--o{ OUTBOUND_LINE : scope
    OUTBOUND_LINE ||--o{ STOCK_COMMITMENT : order_scope
    STOCK_SLICE |o--o{ STOCK_COMMITMENT : allocated_scope
```

| 제약 | 보호하는 규칙 |
|---|---|
| STOCK_AVAIL_CTRL PK (warehouse_id, owner_id, product_id) | 미할당 예약을 창고·화주·상품 단위로 관리 |
| STOCK_SLICE PK slice_id + 6개 속성 UK | 동일 창고·화주·상품·위치·LOT·상태에 현재고 한 행 |
| p03_no_lot 부분 유일 인덱스 | LOT가 없는 행도 나머지 다섯 값이 같으면 중복 차단 |
| LOCATION 및 LOT 복합 FK | 위치의 소속 창고와 LOT의 상품 일치 |
| STOCK_COMMITMENT의 주문상세·구획 복합 FK | 주문과 할당 구획의 창고·화주·상품 일치 |

[부분 인덱스 결정](../30-decisions/ADR-DEV-004-SQLite-Indexes.md)과 [기본 시험 마스터](https://github.com/smg10djr/PRJ-001/blob/ef8e2191fd6ef173690836a2efacef6e67e0c634/app/prj001/db/03_masters.sql)를 참조했다. 실제 위치·화주·상태를 한꺼번에 ERP 창고 코드에 넣으면 어느 값이 바뀌었는지 추적하기 어려워진다. 외부 코드 매핑과 내부 구획 키를 분리하는 방식을 권고한다.

**가용량 산식**은 창고·화주·상품별로 대상 구획의 보유량에서 할당량과 활성 보류량을 뺀 뒤 합산하고, 마지막에 미할당 예약량을 한 번 뺀다. V_AVAILABILITY는 STORAGE 및 AVAILABLE 조건을 모두 만족하고 활성 PICK_SHORTAGE가 없는 구획만 포함한다. 이 값은 LOT별 출고를 보증하지 않는다. L01 지정 요청에는 별도 후보 검사가 필요하다.

### 불량품을 비교할 때의 기준

[ERPNext 구매 처리 코드](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/buying_controller.py#L1470-L1487)는 rejected_qty가 0이 아니면 불량 창고와 해당 수량으로 수불 행을 추가하는 경로가 있다. [EX-007](PRJ-001-EX-007-Row-Trace.md)의 미인수 불량 10개는 인수한 90개에서 차감하지 않는다. 따라서 정상 90개만 비교하면 불량품의 보관 책임 차이를 놓친다. 정상·불량 창고의 수불과 인수 전 실물을 따로 대조해야 한다.

## 4. SQLite 독립 시험

SQLite 3.55.0에서 외래키를 켜고 빈 메모리 DB에 DDL을 적용했다. 아래 12개 검사는 모두 기대와 일치했다. 직접 구성한 데이터로 제약과 뷰를 분리 시험했으며 Rails 시나리오, WORK_EVENT·원장 생성, 재시도·동시성·성능은 시험하지 않았다.

| ID | 입력 또는 조작 | 기대 및 실제 |
|---|---|---|
| T01 | 기본 구획 4개 | A 60, B 40 |
| T02 | 구획 1과 같은 업무키 재등록 | UNIQUE 거절 |
| T03 | W01에 W02의 위치 지정 | FK 거절 |
| T04 | P001에 다른 상품의 LOT 지정 | FK 거절 |
| T05 | A 주문에 B의 구획 4 할당 | FK 거절 |
| T06 | LOT 없는 동일 격리 구획 재등록 | UNIQUE 거절 |
| T07 | 격리 1, 파손 2, 입고장 3, 출고장 4 추가 | 총보유 110, 가용 A 60·B 40 |
| T08 | A 미할당 예약 10 | A 50, B 40 |
| T09 | 예약 10을 구획 1 할당으로 전환 | A 50, B 40 유지 |
| T10 | 구획 2의 20개 중 일반 보류 5 | A 45, B 40 |
| T11 | 같은 보류 사유를 PICK_SHORTAGE로 바꾼 비교 조건 | 구획 2 전체 제외, A 30, B 40 |
| T12 | PRAGMA foreign_key_check | 위반 0건 |

T11은 두 조건의 뷰 계산을 비교하는 시험이다. 운영 중 보류 사유를 직접 수정하는 절차를 제안하지 않는다.

## 5. 설계 권고와 다음 검증

- **유지** · 재고구획의 6개 속성과 가용량 통제의 3개 속성을 구분한다. A7 엔진에 새 테이블을 추가하지 않았다.
- **업무 확인** · 화주별 동일 SKU가 같은 실물인지, 포장 단위 환산이 필요한지, 동일 제조번호가 공급자별로 반복되는지, 유통기한과 LOT 입력이 필수인 상품은 무엇인지 결정한다.
- **연계 제안** · 외부 시스템·화주·외부 SKU에서 내부 product_id를 찾는다. 단위 환산과 LOT 원문을 보존하고 매핑이 없거나 복수이면 자동 확정을 중단한다. 승인 전 물리 설계에는 반영하지 않는다.
- **REF-004** · 원장과 현재고를 동일 상품·창고 범위로 대조한 뒤 화주·위치·LOT별 차이를 추적한다. 이동 전후 총량, 예약 전환 시 중복 차감, 불량품 인수 경계를 검증한다.

## 부록 · 재현 코드

저장소 루트에서 아래 블록을 임시 파일 ref003.py로 저장한 뒤 `python ref003.py app/prj001/db/01_schema.sql`을 실행한다. 표준 라이브러리만 사용하며 실서비스 DB에 접속하지 않는다. 실제 시험 명령은 `python /tmp/check003.py /tmp/ref003.sql`이다.

```python
import sqlite3, sys
from pathlib import Path
db = sqlite3.connect(":memory:")
q = db.execute
q("PRAGMA foreign_keys=ON")
db.executescript(Path(sys.argv[1]).read_text(encoding="utf-8"))
assert q("PRAGMA foreign_keys").fetchone()[0] == 1
db.executescript("""
INSERT INTO warehouse VALUES(1),(2);
INSERT INTO party VALUES(1),(2);
INSERT INTO product VALUES(1),(2);
INSERT INTO location VALUES(1,1,'STORAGE'),(2,1,'STORAGE'),
 (3,1,'RECEIVING'),(4,1,'STAGING'),(5,2,'STORAGE');
INSERT INTO lot VALUES(1,1),(2,1),(3,2);
INSERT INTO stock_avail_ctrl VALUES(1,1,1,0),(1,2,1,0);
INSERT INTO outbound_order VALUES(1,1,1,2,'SO1','TEST',1,'OPEN');
INSERT INTO outbound_line VALUES(1,1,1,1,1,1,10,0,0);
""")
insert = """INSERT INTO stock_slice
(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty)
VALUES (?,1,?,1,?,?,?,?)"""
for row in [(1,1,1,1,'AVAILABLE',30),(2,1,2,1,'AVAILABLE',20),
            (3,1,2,2,'AVAILABLE',10),(4,2,1,1,'AVAILABLE',40)]:
    q(insert,row)
def check(n, expected):
    actual = tuple(x[0] for x in q("SELECT raw_available FROM v_availability ORDER BY owner_id"))
    assert actual == expected, (n,actual)
    print(n,actual)
def reject(n,sql,args,reason):
    try:
        q(sql,args)
    except sqlite3.IntegrityError as e:
        assert reason in str(e), e
        print(n,reason)
    else:
        raise AssertionError(n)
check(1,(60,40))
reject(2,insert,(5,1,1,1,'AVAILABLE',1),'UNIQUE')
reject(3,insert,(5,1,5,1,'AVAILABLE',1),'FOREIGN KEY')
reject(4,insert,(5,1,1,3,'AVAILABLE',1),'FOREIGN KEY')
commit = "INSERT INTO stock_commitment VALUES(1,1,1,1,1,?,'ALLOCATED',10)"
reject(5,commit,(4,),'FOREIGN KEY')
q(insert,(5,1,1,None,'QUARANTINE',1))
reject(6,insert,(6,1,1,None,'QUARANTINE',1),'UNIQUE')
for row in [(6,1,1,1,'DAMAGED',2),(7,1,3,1,'AVAILABLE',3),(8,1,4,1,'AVAILABLE',4)]:
    q(insert,row)
assert q("SELECT sum(on_hand_qty) FROM stock_slice").fetchone()[0] == 110
check(7,(60,40))
q("INSERT INTO stock_commitment VALUES(1,1,1,1,1,NULL,'UNALLOCATED',10)")
q("UPDATE stock_avail_ctrl SET unalloc_reserved_qty=10 WHERE owner_id=1")
check(8,(50,40))
q("UPDATE stock_commitment SET commitment_stage='ALLOCATED',slice_id=1")
q("UPDATE stock_avail_ctrl SET unalloc_reserved_qty=0 WHERE owner_id=1")
q("UPDATE stock_slice SET allocated_qty=10 WHERE slice_id=1")
check(9,(50,40))
q("INSERT INTO stock_hold VALUES(1,2,5,'QUALITY',NULL)")
check(10,(45,40))
q("UPDATE stock_hold SET hold_reason='PICK_SHORTAGE'")
check(11,(30,40))
assert not q("PRAGMA foreign_key_check").fetchall()
print(12, 'FK OK',sqlite3.sqlite_version)
```

[Wiki 운영지침](../wiki/운영지침.md)을 적용해 지식 지도·ERPNext 비교·재고구획·재고관리·Wiki 변경 기록 및 프로젝트 작업 일지에 이 보고서를 연결했다. 기존 REF-002 원본과 승인 설계는 유지했다.
