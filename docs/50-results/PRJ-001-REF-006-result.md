---
project: PRJ-001
id: REF-006
status: study
updated: 2026-12-18
---
# REF-006 · 반출지시에서 검수 잔량과 분할 출하까지

[화면 답변](PRJ-001-REF-006-Summary.md) · [반출 위키](../wiki/업무/반출.md) · [EX-007 원본](PRJ-001-EX-007-Row-Trace.md) · [승인된 예외 정책](../30-decisions/ADR-DEV-007-Outbound-Exceptions.md)

**반출지시, 출하확정, 검수 사용내역을 유지한다.** 첫 출하 후 주문 미출하 잔량은 50개, 이미 피킹하고 검수를 통과한 잔량은 20개다. 두 값을 한 잔량으로 합치면 다음에 피킹해야 할 30개를 구분하기 어렵다.

검토 기준은 ERPNext v15 cd8b39d, PRJ-001 main 7db44a1 A7 V2.6이다. ERPNext는 일반 외부 판매 재고상품의 Delivery Note 경로를 봤다. 내부이동, 묶음상품, 재고 갱신 판매송장은 별도 범위다. 두 앱을 구동하지 않았고 SQLite에서 문서 기록과 실제 제약 및 뷰를 검증했다.

## 1. 업무별 처리 기준과 소스 근거

| 질문 | ERPNext | PRJ-001 |
|---|---|---|
| 판매주문이 필수인가? | [so_required](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note/delivery_note.py#L292-L302)는 판매 설정에 따라 일반 출하의 주문 참조를 요구한다. [주문 없는 전표 생성](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/pick_list/pick_list.py#L1661-L1680)과 제출 검증은 구분한다. | [주문 DDL](https://github.com/smg10djr/PRJ-001/blob/7db44a166523ae0f05d0ccf39fbbf686aac7a1be/app/prj001/db/01_schema.sql#L17-L34)은 반출지시와 외부 출처·주문번호·분할번호를 둔다. 별도 판매 모듈 없이 지시를 표현한다. 출하에는 지시상세가 필요하다. |
| 분할 출하는 어떻게 추적하는가? | [원 판매주문 상세의 delivered_qty 갱신](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note/delivery_note.py#L165-L186)과 [피킹량에서 기출하량을 뺀 매핑](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/pick_list/pick_list.py#L1888-L1928)을 이용한다. | 한 지시상세에 여러 SHIPMENT_LINE이 연결된다. [출하 처리](https://github.com/smg10djr/PRJ-001/blob/7db44a166523ae0f05d0ccf39fbbf686aac7a1be/app/prj001/lib/shipping.rb#L76-L125)는 한 명령에 상세 한 행을 생성하고 미출하 상세가 남으면 PARTIALLY_SHIPPED, 모두 소진하면 COMPLETED로 바꾼다. |
| 피킹이 출하인가? | [Pick List 제출](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/pick_list/pick_list.py#L361-L368)은 피킹·참조 상태를 갱신한다. 이 경로 자체에서 판매 출고 수불을 쓰지 않는다. | EX-007에서 피킹은 보관장과 출고장 사이의 이동이다. 원장 두 행의 보유 증감 합은 0이다. 확보량도 같이 옮긴다. |
| 피킹·검수 근거는? | [pick_list_item은 Data](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note_item/delivery_note_item.json#L782-L793)이며 [품목 일치 검사](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note/delivery_note.py#L405-L425)를 한다. [quality_inspection은 단일 Link](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note_item/delivery_note_item.json#L511-L521)이고 [검수 필수 정책](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/stock_controller.py#L1614-L1665)은 설정의 영향을 받는다. | [검수 처리](https://github.com/smg10djr/PRJ-001/blob/7db44a166523ae0f05d0ccf39fbbf686aac7a1be/app/prj001/lib/shipping.rb#L6-L26)는 PICKED 확보량에서 기존 미사용 합격 및 미처리 불합격을 고려한다. SHIP_CHECK_USE는 각 검수의 사용 수량을 출하 상세별로 기록한다. |
| 언제 총보유가 줄어드는가? | [Delivery Note 제출](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note/delivery_note.py#L534-L576)에서 선행 문서와 예약을 갱신하고 [출발 창고 수불](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/selling_controller.py#L803-L880)을 음수로 기록한다. | [출하 검증](https://github.com/smg10djr/PRJ-001/blob/7db44a166523ae0f05d0ccf39fbbf686aac7a1be/app/prj001/lib/shipping.rb#L35-L77)은 출고장·상태·피킹 잔량·보유·할당·지시 상한을 확인한다. 출하 시 실물과 확보가 함께 감소한다. |
| 취소와 반품은? | [전표 취소](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/delivery_note/delivery_note.py#L577-L600)는 후속 문서를 검사하고 예약·수불·회계 처리를 갱신한다. [반품 검증](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/sales_and_purchase_return.py#L221-L337)은 원전표와 반품 상세를 확인한다. | [POL-04](../30-decisions/ADR-DEV-003-WMS-Policies.md)는 미확정분의 취소, 확정 후 오류 역처리, 물리적 반품을 구분한다. 확정 후 일반 취소는 허용하지 않는다. 반품 전체 구현은 이번 시험에서 확인하지 않았다. |

ERPNext의 품질검사 참조 하나를 PRJ-001의 사용내역 한 행과 동일하게 해석할 근거는 없다. ERPNext에서 검수 두 건을 출하 한 상세에 수량별로 배분해야 한다면 상세 분할 또는 추가 추적 구조의 필요성을 별도로 검증한다.

## 2. 논리 관계와 실제 키

```mermaid
erDiagram
    OUTBOUND_ORDER ||--|{ OUTBOUND_LINE : requests
    OUTBOUND_ORDER ||--o{ SHIPMENT : fulfills
    OUTBOUND_LINE ||--o{ STOCK_COMMITMENT : secures
    STOCK_COMMITMENT ||--o{ OUTBOUND_CHECK : inspected
    SHIPMENT ||--|{ SHIPMENT_LINE : contains
    OUTBOUND_LINE ||--o{ SHIPMENT_LINE : issues
    STOCK_COMMITMENT ||--o{ SHIPMENT_LINE : picked
    SHIPMENT_LINE ||--|{ SHIP_CHECK_USE : consumes
    OUTBOUND_CHECK ||--o{ SHIP_CHECK_USE : supplies
    OUTBOUND_CHECK ||--o{ CHECK_ACTION : resolves
    WORK_EVENT ||--o| SHIPMENT : confirms
    WORK_EVENT ||--o{ STOCK_LEDGER : posts
```

그림은 정상 확정 업무의 최소 관계를 표현한다. 자식이 한 행 이상 있어야 한다는 조건까지 FK만으로 보장하지 않는다. [출하 DDL과 뷰](https://github.com/smg10djr/PRJ-001/blob/7db44a166523ae0f05d0ccf39fbbf686aac7a1be/app/prj001/db/10_shipping.sql)를 기준으로 읽는다.

- 지시 1024 → 상세 1025 → 미할당 1028, 보관장 할당 1031, 피킹 확보 1037. 서로 다른 단계의 수량을 중복 합산하지 않는다.
- 피킹 작업상세 1034는 할당 1031을 근거로 실행한다. 출고장 확보 1037이 검수 1039·1049와 출하 두 건의 공통 근거다.
- 출하 1042 → 사건 1041 → 출고장 구획 3에서 −30. 출하 1052 → 사건 1051 → 같은 구획에서 −50. 출하 상세의 PK는 (shipment_id, seq_no)다.
- SHIP_CHECK_USE의 PK는 (shipment_id, seq_no, check_id)다. 두 복합 FK에 commitment_id가 들어 있어 출하와 검수가 같은 확보를 참조해야 한다. PK는 같은 조합의 중복을 막지만 여러 출하에 걸친 과다 사용은 잔량 검사가 맡는다.

## 3. EX-007의 12개 반출 시점

단위는 EA다. 검수 두 열은 사용 가능한 합격 잔량이며 검수 생성 전은 0으로 표시했다. 가용은 신규 주문에 배정할 수 있는 수량이다.

| STEP | 처리 | 보관장 | 출고장 | 검수 1039 | 검수 1049 | 가용 | 출하 누계 |
|---|---|---:|---:|---:|---:|---:|---:|
|09|지시 80|90|0|0|0|90|0|
|10|예약 80|90|0|0|0|10|0|
|11|할당 80|90|0|0|0|10|0|
|12|피킹지시|90|0|0|0|10|0|
|13|피킹 50|40|50|0|0|10|0|
|14|합격 50|40|50|50|0|10|0|
|15|출하 30|40|20|20|0|10|30|
|16|일반 보류 5|40|20|20|0|5|30|
|17|피킹 30|10|50|20|0|5|30|
|18|추가 합격 30|10|50|20|30|5|30|
|19|출하 50|10|0|0|0|5|80|
|20|보류 해제|10|0|0|0|10|80|

STEP 17에서 출고장에는 50개가 있지만 아직 합격 잔량은 20개다. 이때 50개를 출하하려 하면 [check_ship](https://github.com/smg10djr/PRJ-001/blob/7db44a166523ae0f05d0ccf39fbbf686aac7a1be/app/prj001/lib/shipping.rb#L48-L76)의 PASS_SHORTAGE 조건에 해당한다. STEP 18의 검수 후에야 50개 전량이 가능하다. 이는 정적 코드 판독이며 실제 거절 응답을 측정하지 않았다.

```mermaid
flowchart TD
    P["피킹 확보 1037"] --> A["검수 1039 · 합격 50"]
    P --> B["검수 1049 · 합격 30"]
    A -->|"30"| X["출하 1042 · 30"]
    A -->|"20"| Y["출하 1052 · 50"]
    B -->|"30"| Y
```

활성 검수는 check_id 오름차순으로 읽는다. 합격 잔량은 최초 합격 + PASS 재판정 − VOID_PASS 무효화 − 사용 누계다. 불합격 미처리량은 별도로 남는다. 검수번호 순서를 제조 LOT의 FIFO나 유통기한 FEFO로 해석하지 않는다.

### 검수별 사용량을 조회하는 SQL

```sql
SELECT l.outbound_line_id, l.shipment_id, l.seq_no, l.ship_qty,
       u.check_id, u.use_qty, c.remaining_qty AS current_remaining
FROM shipment_line l
JOIN ship_check_use u
  ON u.shipment_id=l.shipment_id AND u.seq_no=l.seq_no
 AND u.commitment_id=l.commitment_id
JOIN v_check_remaining c
  ON c.check_id=u.check_id AND c.commitment_id=u.commitment_id
WHERE l.outbound_line_id=1025
ORDER BY l.shipment_id,l.seq_no,u.check_id;
```

상세에 연결된 검수가 두 개면 ship_qty 50이 두 번 나온다. 출하 총량은 SHIPMENT_LINE에서 합산하거나 위 결과의 use_qty를 합산한다. current_remaining은 조회 시점 잔량이다. 첫 출하 직후의 20개를 보려면 당시 시점의 기록으로 재계산해야 한다.

## 4. 테이블을 줄여도 되는가?

| 후보 | 통합했을 때 잃는 정보 | 권고 |
|---|---|---|
| 지시와 출하 | 80개 요청과 30·50개 각각의 확정 시점·사건 | 분리 유지 |
| 출하상세에 check_id 한 개만 저장 | 두 번째 출하의 검수 두 건을 표현하려면 상세 자체를 쪼개야 함 | 연결 테이블 유지 |
| 검수에 used_qty만 갱신 | 출하별 사용 근거와 특정 출하의 정정 범위 | 원본과 사용내역 유지, 잔량은 뷰로 조회 |
| SHIPMENT와 SHIPMENT_LINE | 현재 한 명령 한 상세이지만 다중 상세 확장 시 전표 번호·사건 경계를 다시 설계해야 함 | 다중 품목 전표 요구가 확정되기 전 통합 보류 |
| CHECK_ACTION을 검수 상태 한 칸으로 대체 | 부분 무효화, 원인별 처리량, 증빙·승인 근거 | 이력 유지 |

화면은 지시상세 기준으로 요청·출하 누계·미출하·출고장 대기·검수 가능량을 먼저 보여준다. 출하를 선택하면 검수별 사용량을 펼친다. 테이블별 입력 화면을 추가할 필요는 없다.

## 5. 취소 예시와 반품 경계

STEP 15에서 주문 잔량은 50, 보관장 미피킹 할당은 30, 출고장 합격 미사용은 20이다. 고객이 10개를 줄이면 먼저 미피킹분 조정이 가능한지 확인한다. 이미 피킹한 10개를 되돌려야 한다면 [PICK_RETURN](https://github.com/smg10djr/PRJ-001/blob/7db44a166523ae0f05d0ccf39fbbf686aac7a1be/app/prj001/lib/outbound_changes.rb#L207-L248)이 미사용 합격을 VOID_PASS로 무효화하고 피킹 확보를 보관장 할당으로 돌린다. 불합격 격리분은 일반 복귀 대상에서 제외한다. 복귀만으로 주문 수량이 감소하지는 않는다. 작업 잔량·할당·지시 감량을 목적에 맞게 처리한다. 이미 출하한 30개는 일반 취소 대상에서 제외한다.

## 6. 검증 결과와 감사 보완점

저장소의 SQLite 스키마 6개를 메모리에 적용했다. EX-007 STEP 00~20의 관련 INSERT와 수량·상태 UPDATE를 선별 재생했다. 현재고와 할당은 같은 행에서 함께 갱신했다. STEP 09~20에서 여섯 수량씩 **72개**가 원문 요약과 일치했다. 각 시점에 보관장 + 출고장 + 출하 누계 = 90, FK 위반 0, 두 오류 뷰 결과 0을 확인했다. 원본 문서의 행 기록과 요약을 대조한 시험이다. 시각·해시·응답 원문은 복원하지 않았다.

| 시험 | 임시 변경 | 결과 |
|---|---|---|
| T01 | 2차 출하의 검수 1039 사용 20 삭제 | CHECK_USE 검출 |
| T02 | 2차 출하의 20+30을 21+29로 변경 | 출하 합계 50이 맞아도 CHECK_LIMIT 검출 |
| T03 | 지시 출하 누계를 79로 변경 | ISSUED 검출 |
| T04 | 1차 출하와 같은 검수 사용 행 추가 | PK 중복 거절 |
| T05 | 검수 사용의 확보를 1031로 변경 | 복합 FK 거절 |
| T06 | 최종 보관장 보유를 11로 변경 | R1_LEDGER 검출 |
| T07 | 1차 사용을 29+1, 2차 사용을 21+29로 재배분 | 두 뷰 오류 0. 단계 순서 대조로 1042 → 1049 모순 발견 |

T07에서는 두 출하 합계와 검수별 합계가 모두 보존된다. 그러나 STEP 15의 출하가 STEP 18에 생성된 검수 1049를 사용할 수는 없다. 테스트 DB에 사후 변경을 가한 결과이며 정상 서비스에서 동일한 변경이 가능하다는 증거는 없다. 출하 코드는 당시 존재하는 활성 검수만 잠그고 예상한 배분과 실제 사용량을 대조한다.

**감사 권고** · 검수 확정 사건과 출하 시점의 배분 근거가 기존 감사 기록에서 일관되게 복원되는지 먼저 확인한다. 검수 생성 순서를 ID 크기로 추정하지 않는다. 재구성할 수 없다면 검수 확정 사건 키와 동일 업무 범위 내 순서 보존을 검토한다. 시각 동률·재처리·부분 무효화도 다룬다. 신규 컬럼이나 트리거를 적용하지 않았다.

## 7. 재현과 한계

[위키 운영지침](../wiki/운영지침.md)에 따라 결과서·화면 답변·지식 지도·ERPNext 비교·반출·변경 기록·작업 일지를 반영했다. 기존 코드와 DDL은 유지했다. 다음 REF-007에서는 미할당 예약에서 할당·피킹으로 전환하는 시점과 동시 요청을 검토한다.

아래 코드를 check006.py로 저장하고 [기준 커밋](https://github.com/smg10djr/PRJ-001/tree/7db44a166523ae0f05d0ccf39fbbf686aac7a1be)의 저장소 루트에서 `python check006.py`를 실행한다. SQLite 3.55.0에서 확인했다. SQLite 제약 위반과 검산 뷰의 사후 검출은 다르다. ERPNext, Rails, PostgreSQL, 동시 출하·재전송, 실반품은 실행하지 않았다.

```python
import sqlite3,re
from pathlib import Path
db=sqlite3.connect(':memory:')
q=db.execute
q('pragma foreign_keys=on')
for n in ['01_schema','02_lab','03_masters','07_documents','10_shipping','12_ex007']:
    db.executescript(Path('app/prj001/db',n+'.sql').read_text(encoding='utf8'))
trace=Path('docs/50-results/PRJ-001-EX-007-Row-Trace.md').read_text(encoding='utf8')
steps=re.split(r'^### STEP \d\d ',trace,flags=re.M)[1:22]
allowed=set('inbound_order inbound_line arrival arrival_line inspection receipt receipt_line custody_movement command_receipt work_event stock_ledger warehouse_task warehouse_task_line outbound_order outbound_line stock_commitment outbound_check shipment shipment_line ship_check_use stock_hold'.split())
def scalar(sql):
    return q(sql).fetchone()[0] or 0
def errors():
    return {x[0] for x in q('select rule_code from v_ship_errors union select rule_code from v_invariant_errors')}
assert len(steps)==21
for i,block in enumerate(steps):
    for line in block.splitlines():
        if '| INSERT | [' not in line: continue
        _,_,_,label,pk,vals,_=map(str.strip,line.split('|'))
        table=label[1:].split()[0].lower()
        if table not in allowed: continue
        data=dict(x.split('=',1) for x in pk.split(', '))
        for pair in vals.split(', '):
            col,val=pair.split(' ',1)
            if col=='commitment_recorded_at': val='2026-12-15 12:00:00'
            elif col.endswith('_at'): continue
            data[col]='sample' if col=='payload_hash' else val
        assert set(data)<={x[1] for x in q(f'pragma table_info({table})')}
        q(f"insert into {table} ({','.join(data)}) values ({','.join('?'*len(data))})",tuple(data.values()))
    for line in block.splitlines():
        if '| UPDATE | [' not in line: continue
        _,_,_,label,pk,vals,_=map(str.strip,line.split('|'))
        table=label[1:].split()[0].lower()
        if table not in {'stock_slice','stock_commitment','stock_avail_ctrl','outbound_line','outbound_order','stock_hold','warehouse_task','warehouse_task_line'}: continue
        keys=dict(x.split('=',1) for x in pk.split(', '))
        updates={}
        for col,old,new in re.findall(r'(\w+) (\w+) → (\w+)',vals):
            if col=='released_at': new='2026-12-15 13:00:00'
            assert set(keys)|{col} <= {x[1] for x in q(f'pragma table_info({table})')}
            where=' and '.join(k+'=?' for k in keys)
            updates[col]=new
        if updates:
            changes=','.join(k+'=?' for k in updates)
            assert q(f'update {table} set {changes} where '+where,(*updates.values(),*keys.values())).rowcount==1
    if i<9: continue
    def remain(k):
        return scalar('select max(remaining_qty) from v_check_remaining where check_id='+str(k))
    actual=[scalar('select on_hand_qty from stock_slice where slice_id=2'),
            scalar('select on_hand_qty from stock_slice where slice_id=3'),
            remain(1039),remain(1049),scalar('select raw_available from v_availability'),
            scalar('select issued_qty from outbound_line')]
    summary=next(l for l in block.splitlines() if l.startswith('**커밋 후**'))
    nums=list(map(int,re.findall(r'-?\d+',summary)))
    assert actual==[nums[j] for j in (1,2,9,10,13,14)],(i,actual,nums)
    assert not errors() and not q('pragma foreign_key_check').fetchall(),(i,errors())
    assert actual[0]+actual[1]+actual[5]==90
    print(i,*actual)
db.commit()
# Use the documented steps, not the numeric order of IDs.
def created(table,key):
    return {int(m[1]):i for i,step in enumerate(steps)
            for line in step.splitlines() if '| INSERT | ['+table+' ' in line
            if (m:=re.search(key+r'=(\d+)',line))}
checks=created('OUTBOUND_CHECK','check_id')
ships=created('SHIPMENT','shipment_id')
def late():
    return [(s,c) for s,c in q('select shipment_id,check_id from ship_check_use')
            if checks[c]>ships[s]]
assert not late()
def probe(sql,expected,after=None):
    q('savepoint test')
    try:
        for stmt in sql.split(';'): q(stmt)
        got=errors()
        if after is not None: assert late()==after
    except sqlite3.IntegrityError as ex:
        got={str(ex).split()[0]}
    finally:
        q('rollback to test')
        q('release test')
    assert got==expected,(got,expected)
    print('matched',sorted(got))
probe("delete from ship_check_use where shipment_id=1052 and check_id=1039",{'CHECK_USE'})
probe("update ship_check_use set use_qty=case check_id when 1039 then 21 else 29 end where shipment_id=1052",{'CHECK_LIMIT'})
probe("update outbound_line set issued_qty=79",{'ISSUED'})
probe("insert into ship_check_use values(1042,1,1039,1037,1)",{'UNIQUE'})
probe("update ship_check_use set commitment_id=1031 where shipment_id=1042",{'FOREIGN'})
probe("update stock_slice set on_hand_qty=11 where slice_id=2",{'R1_LEDGER'})
probe("update ship_check_use set use_qty=29 where shipment_id=1042;insert into ship_check_use values(1042,1,1049,1037,1);update ship_check_use set use_qty=case check_id when 1039 then 21 else 29 end where shipment_id=1052",set(),[(1042,1049)])
assert not errors()
print('PASS',sqlite3.sqlite_version)
```
