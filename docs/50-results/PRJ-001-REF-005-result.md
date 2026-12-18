---
project: PRJ-001
id: REF-005
status: study
updated: 2026-12-18
---
# REF-005 · 반입 업무와 인수 시점 비교 보고서

[화면 답변](PRJ-001-REF-005-Summary.md) · [반입 위키](../wiki/업무/반입.md) · [승인 ERD](../25-model/INBOUND-ERD-v1.2.md) · [REQ-002](../20-spec/REQ-002.md) · [EX-007](PRJ-001-EX-007-Row-Trace.md) · [REF-004](PRJ-001-REF-004-result.md)

**인수 전 이동과 반입확정을 분리한다.** 입고장 한 곳에 놓인 합격품과 반송 대기품은 보관 책임과 재고 반영 시점이 다르다. A7에 별도 불량 창고나 신규 원장을 추가할 근거는 이번 사례에서 확인되지 않았다. 단, 이미 인수한 물품의 파손·반품은 미인수 반송과 분리해야 한다.

ERPNext v15 cd8b39d와 PRJ-001 main 1d5b1e7의 코드를 읽었다. [ADR-002](../30-decisions/ADR-002.md)의 반입 V1.2 승인 범위는 논리 모델이다. SQLite 시험과 애플리케이션 실행을 구분한다.

## 1. 같은 실물 100개를 두 시스템에서 읽는 법

외부 공급자, 재고상품, 1 EA 단위, 환산비 1, 기초 0으로 가정한다. ERPNext는 내부이동·위탁가공이 없고 정상·불량 창고를 따로 지정하며 필요한 검수 조건을 충족한 구매입고다. 두 창고를 합한 물량과 PRJ-001의 확정재고를 직접 비교하면 반송 직전 10개 차이가 난다.

```mermaid
flowchart TD
    A["도착 100"] --> B["합격 90 · 불합격 10"]
    B --> C["ERPNext 구매입고 제출"]
    B --> D["PRJ-001 인수 확정"]
    C --> E["정상 창고 수불 +90"]
    C --> F["불량 창고 수불 +10"]
    D --> G["입고장 확정재고 +90"]
    D --> H["미인수 잔량 10"]
    F --> I["구매반품으로 불량 창고 −10"]
    H --> J["RETURN으로 미인수 −10"]
```

ERPNext의 수량은 코드로 예상한 결과다. 실제 예시 전표를 생성하지 않았다. PRJ-001의 미인수 잔량은 도착 100에서 ACCEPT 90을 빼고 남은 양이다. RETURN 10을 STOCK_LEDGER에도 −10으로 쓰면 정상 보유가 80으로 줄어드는 오류가 생긴다.

## 2. 업무별 대응과 소스 근거

| 업무 | ERPNext v15 | PRJ-001 A7 |
|---|---|---|
| 발주와 예정 | [Purchase Receipt의 발주 필수 설정](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/purchase_receipt/purchase_receipt.py#L361-L370)은 일반 구매에서 Buying Settings.po_required를 확인한다. | [예정 상세](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/db/07_documents.sql)는 구매 모듈 없이 상품과 예정 기준수량을 받는다. 구매발주와 WMS 도착 예정의 번호를 구분한다. |
| 분할·초과 도착 | [발주 상세 갱신](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/purchase_receipt/purchase_receipt.py#L169-L189)은 received_qty와 환산비를 사용한다. [초과 허용 검사](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/status_updater.py#L308-L366)는 설정과 적용 조건을 확인한다. | [도착 검증](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/lib/documents.rb#L215-L244)은 연결된 예정의 기도착량과 신규 수량을 합산한다. 다른 상품은 PRODUCT_MISMATCH, 초과는 PLAN_LIMIT이다. |
| 검수 | [품목 검수 설정](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/stock_controller.py#L1614-L1665)에 따라 검사하며 사후 검수 허용 설정 분기가 있다. [입고 수량 검증](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/buying_controller.py#L1073-L1098)은 수령량과 합격·거절량을 대조한다. | 유효 검수의 합격+불합격 누계가 실도착 이하여야 한다. [부분별 활성 검수 제약](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/db/07_documents.sql)과 확정 시 검사 ID·활성 상태를 함께 확인한다. |
| 반입확정 | [제출 순서](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/purchase_receipt/purchase_receipt.py#L403-L427)는 선행 문서 상태 갱신 후 재고원장, 회계 처리, 후속 재계산을 호출한다. | [확정 처리](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/lib/business_engine.rb#L369-L421)는 합격 잔량·도크 실물을 확인하고 확정상세와 ACCEPT를 연결한다. [원장과 현재고](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/lib/business_engine.rb#L445-L460)를 같은 명령에서 변경한다. |
| 분할 확정 | 한 발주 상세에 대한 입고 누계와 허용량을 검토한다. PRJ-001의 동일 검수 잔량을 소진하는 방식과 구분한다. | [다중행 사전 검사](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/lib/receipt_document.rb#L132-L166)는 검사별 누적 확정과 도착별 도크 잔량을 차감하며 다른 계획 출처 혼합을 막는다. |
| 불합격품 | [일반 입고 수량](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/buying_controller.py#L1117-L1125)과 [정상 창고 수불](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/buying_controller.py#L1357-L1438), [거절 창고 수불](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/buying_controller.py#L1470-L1486)을 구분한다. | [미인수 반송](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/lib/restrictions.rb#L12-L42)은 유효 불합격에서 기반송을 뺀 한도를 확인하고 RETURN과 도크 잔량을 대조한다. |
| 적치 | [입고 시 규칙 적용](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/purchase_receipt/purchase_receipt.py#L277-L282)과 [우선순위·여유 용량](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/putaway_rule/putaway_rule.py#L326-L354)은 목적 창고 배정을 지원한다. | 입고장 인수와 창고 작업 지시·실행을 구분한다. [적치 검사](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/lib/business_engine.rb#L378-L399) 후 출발·도착 원장으로 이동한다. 목적지 결정과 실물 작업 완료는 같은 사실이 아니다. |
| 취소·반품 | [on_cancel](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/stock/doctype/purchase_receipt/purchase_receipt.py#L428-L446)은 원장·회계 취소와 재계산을 호출한다. [반품 검증](https://github.com/frappe/erpnext/blob/cd8b39d3787f17594137fa5a09a24ccd09989d6a/erpnext/controllers/sales_and_purchase_return.py#L395-L449)은 원입고와 기존 반품량을 대조한다. | IN-08은 반영 전 취소, 반영 후 원사건 참조 역수불, 실물 반송을 구분한다. EX-007의 STEP 05는 미인수 반송이다. 확정 후 일반 취소의 실행 증거로 사용할 수 없다. |

**발주 잔량 주의점** · 발주 100, 수령 100, 합격 90이면 발주 측 수령량과 실제 인수량이 다를 수 있다. 반품 후 자동으로 10개를 재납품할 수 있다고 가정하지 않는다. PRJ-001에서 같은 예정에 추가 10개가 도착하면 기존 도착 100을 포함한 누계가 한도를 넘는다. 대체 납품 예정의 발급과 원전표 연결 정책을 결정해야 한다.

## 3. 반입 ERD와 실제 추적 키

```mermaid
erDiagram
    INBOUND_ORDER ||--o{ INBOUND_LINE : plans
    INBOUND_LINE |o--o{ ARRIVAL_LINE : optional_plan
    ARRIVAL ||--o{ ARRIVAL_LINE : receives
    ARRIVAL_LINE ||--o{ INSPECTION : checks
    ARRIVAL_LINE ||--o{ CUSTODY_MOVEMENT : custody
    ARRIVAL_LINE ||--o{ RECEIPT_LINE : origin
    INSPECTION |o--o{ RECEIPT_LINE : basis
    RECEIPT ||--o{ RECEIPT_LINE : confirms
    RECEIPT_LINE |o--o{ CUSTODY_MOVEMENT : accept
    WORK_EVENT ||--o| RECEIPT_LINE : event
    WORK_EVENT ||--o{ STOCK_LEDGER : legs
    STOCK_SLICE ||--o{ RECEIPT_LINE : destination
```

그림은 [실험 DDL](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/db/02_lab.sql)과 문서 확장을 기준으로 주요 관계만 표시했다. 검수 FK가 선택형이어도 현재 EX-007 경로는 검수를 요구한다. 승인 모델의 검수 면제와 실험 구현 범위는 다르다.

| 단계 | 추적 근거 | 미인수 | 입고장 보유 | 보관장 보유 | 누적 반송 | 가용 |
|---|---|---:|---:|---:|---:|---:|
| 00 초기 | 3개 구획 초기화 | 0 | 0 | 0 | 0 | 0 |
| 01 예정 | 예정상세 1002 | 0 | 0 | 0 | 0 | 0 |
| 02 도착 | 도착상세 1005 → ARRIVAL 1006 | 100 | 0 | 0 | 0 | 0 |
| 03 검수 | 검수 1008, 합격 90·불합격 10 | 100 | 0 | 0 | 0 | 0 |
| 04 확정 | 사건 1010, 확정상세 1012, ACCEPT 1013 | 10 | 90 | 0 | 0 | 0 |
| 05 반송 | RETURN 1015 | 0 | 90 | 0 | 10 | 0 |
| 06 적치지시 | 작업상세 1018 | 0 | 90 | 0 | 10 | 0 |
| 07 1차 적치 | 사건 1020, −60/+60 | 0 | 30 | 60 | 10 | 60 |
| 08 2차 적치 | 사건 1022, −30/+30 | 0 | 0 | 90 | 10 | 90 |

이 구간에서만 성립하는 검산식은 **누적 도착 = 미인수 잔량 + 확정 보유 + 누적 반송**이다. 출하·조정이 시작되면 그 증감도 포함해야 한다. 일반 다중 위치 모델에서는 도크 간 이동을 외부 반송처럼 빼면 안 된다.

## 4. 독립 시험 결과

SQLite 3.55.0 메모리 DB에 저장소의 6개 SQL을 적용했다. EX-007 문서의 반입 관련 INSERT를 선별해 넣고 현재고는 원장 증감으로 다시 계산했다. 결과에 직접 영향을 주지 않는 응답·해시·시각과 작업 완료 UPDATE는 원본 그대로 재현하지 않았다. [검산 뷰](https://github.com/smg10djr/PRJ-001/blob/1d5b1e7759aa09d31fa578bd02ea1362ac603853/app/prj001/db/12_ex007.sql)와 FK 검사, 독립 기대값을 사용했다.

- 정상 9개 시점의 5개 수량이 모두 일치했다. 출고장 0, 수량 보존, FK 위반 0건도 확인했다.
- 추가 8개 사례는 아래와 같다. 검산 뷰가 오류를 찾았다는 사실은 해당 INSERT가 DB에서 거절됐다는 의미와 다르다.

| 시험 | 변경 | 기대와 실제 |
|---|---|---|
| T01 | 검수 합격 91 + 불합격 10 | INSPECT_LIMIT 검출 |
| T02 | 같은 도착·부분에 활성 판정 중복 | 유일 인덱스가 INSERT 거절 |
| T03 | 확정 90에 유효 합격을 89로 축소 | ACCEPT_LIMIT 검출 |
| T04 | 인수 전환 ACCEPT 삭제 | RECEIPT_BASIS 검출 |
| T05 | 확정 원장 삭제 | RECEIPT_BASIS 검출 |
| T06 | 동일 검수에 60 + 30 분할 확정 | 검산 오류 0 |
| T07 | 두 번째 확정·인수·수불·보유를 함께 31로 증가 | 합계 91로 ACCEPT_LIMIT 검출 |
| T08 | 불합격 10에 반송 11 | RETURN_LIMIT 검출 |

T07은 확정상세와 원장의 수량이 서로 일치해도 합격량 한도를 따로 검사해야 함을 보여준다. T08은 불합격량 초과와 미인수 음수가 동시에 발생한다. [원래 반입 요구사항](../20-spec/REQ-002.md)의 동시 요청, 취소·재시도, 검수 면제 시험까지 통과한 것으로 해석할 수 없다.

## 5. 설계 권고와 미결 사항

1. **인수 전 이동 유지** · 실제 도착, 합격 판정, 인수, 적치마다 시점과 수량이 다르다. 각각의 행을 보존하되 작업 화면에서는 한 전표 흐름으로 조회할 수 있다.
2. **초과·대체 납품** · 예정 100, 실도착 105는 예정 대응 100과 미승인 5를 따로 추적하는 방안을 검토한다. 무예정 도착의 출처 구분만으로 예외 승인까지 보장할 수 없다. 승인 전 확정 차단과 반송 근거를 먼저 시험한다.
3. **전량 불량** · 100개 불합격이면 인수 0, 반송 전 미인수 100, 반송 후 0이 목표다. 수량 0인 확정상세를 억지로 만들지 않는다. 별도 앱 인수시험이 필요하다.
4. **확정 취소** · 적치·할당·출하가 존재하면 원상복구 가능 범위와 선행 취소 순서를 정한다. 반품 출고, 입력 오류 정정, 미인수품 회수를 구분한다.
5. **다음 REF-006** · ERPNext Delivery Note와 PRJ-001 반출지시·검수·분할 출하에서 동일 물량이 두 번 소비되지 않는지 비교한다.

프로그램·승인 원본·DDL 변경 없음. [위키 운영지침](../wiki/운영지침.md)에 따라 지식 지도, 반입, ERPNext 비교, 변경 기록, 프로젝트 작업 일지에 반영했다.

## 6. 재현 코드

프로젝트 루트에서 아래 블록을 임시 Python 파일로 저장해 실행한다. 검증 환경에서는 고정 커밋의 관련 파일을 별도 디렉터리에 준비하고 `python tools/inbound.py check`, `python check005.py`를 사용했다. 반입 설계 검사 입력은 승인된 11개 원본에 한정했다. 별도 분석 스크립트는 Python 표준 라이브러리를 사용한다.

```python
import sqlite3,re
from pathlib import Path
db=sqlite3.connect(':memory:')
q=db.execute
q('pragma foreign_keys=on')
for n in ['01_schema','02_lab','03_masters','07_documents','10_shipping','12_ex007']:
    db.executescript(Path('app/prj001/db',n+'.sql').read_text(encoding='utf8'))
trace=Path('docs/50-results/PRJ-001-EX-007-Row-Trace.md').read_text(encoding='utf8')
steps=re.split(r'^### STEP \d\d ',trace,flags=re.M)[1:10]
allowed=set('inbound_order inbound_line arrival arrival_line inspection receipt receipt_line custody_movement command_receipt work_event stock_ledger warehouse_task warehouse_task_line'.split())
def scalar(sql):
    return q(sql).fetchone()[0] or 0
def errors():
    return set(x[0] for x in q('select rule_code from v_inbound_errors union select rule_code from v_restriction_errors'))
def probe(sql,rule):
    q('savepoint test')
    q(sql)
    assert rule in errors(), (rule,errors())
    q('rollback to test')
    q('release test')
    print('detected',rule)
want=[(0,0,0,0,0),(0,0,0,0,0),(100,0,0,0,0),(100,0,0,0,0),
      (10,90,0,0,0),(0,90,0,10,0),(0,90,0,10,0),(0,30,60,10,60),(0,0,90,10,90)]
assert len(steps)==9
for i,block in enumerate(steps):
    for line in block.splitlines():
        if '| INSERT | [' not in line: continue
        _,_,_,label,pk,vals,_=map(str.strip,line.split('|'))
        table=label[1:].split()[0].lower()
        if table not in allowed: continue
        data=dict(x.split('=',1) for x in pk.split(', '))
        for pair in vals.split(', '):
            col,val=pair.split(' ',1)
            if col.endswith('_at'): continue
            data[col]='sample' if col=='payload_hash' else val
        assert set(data)<={x[1] for x in q(f'pragma table_info({table})')}
        q(f"insert into {table} ({','.join(data)}) values ({','.join('?'*len(data))})",tuple(data.values()))
    q('update stock_slice set on_hand_qty=coalesce((select sum(on_hand_delta) from stock_ledger l where l.slice_id=stock_slice.slice_id),0)')
    pending=scalar("select sum(case when move_type='ARRIVAL' then qty else -qty end) from custody_movement")
    returned=scalar("select sum(qty) from custody_movement where move_type='RETURN'")
    dock,storage,stage=[x[0] for x in q('select on_hand_qty from stock_slice order by slice_id')]
    actual=(pending,dock,storage,returned,scalar('select raw_available from v_availability'))
    assert actual==want[i] and not stage and not errors(), (i,actual,errors())
    assert pending+dock+storage+returned==(100 if i>=2 else 0)
    assert not q('pragma foreign_key_check').fetchall()
    print(i,actual)
    if i==3:
        probe('update inspection set pass_qty=91','INSPECT_LIMIT')
        try:
            q("insert into inspection values(9000,1005,90,10,'ACTIVE',1,2)")
        except sqlite3.IntegrityError as e:
            assert 'UNIQUE' in str(e)
            print('duplicate active blocked')
        else: raise AssertionError()
    if i==4:
        probe('update inspection set pass_qty=89','ACCEPT_LIMIT')
        probe("delete from custody_movement where move_type='ACCEPT'",'RECEIPT_BASIS')
        probe('delete from stock_ledger where event_id=1010','RECEIPT_BASIS')
        q('savepoint split')
        q('update receipt_line set confirmed_qty=60')
        q("update custody_movement set qty=60 where move_type='ACCEPT'")
        q('update stock_ledger set on_hand_delta=60')
        q('update stock_slice set on_hand_qty=60 where slice_id=1')
        assert not errors()
        q("insert into command_receipt(command_id,source_system,request_key,payload_hash) values(9001,'TEST','split','sample')")
        q("insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values(9002,9001,'TEST:2','sample','RECEIPT','2026-12-15')")
        q("insert into receipt(receipt_id,owner_id,warehouse_id,status) values(9003,1,1,'CONFIRMED')")
        q("insert into receipt_line values(9004,9003,1,1005,1008,1,9002,30)")
        q("insert into custody_movement values(9005,1005,1,NULL,'ACCEPT',30,9004)")
        q("insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta) values(9002,1,1,30)")
        q('update stock_slice set on_hand_qty=90 where slice_id=1')
        assert not errors() and scalar('select sum(confirmed_qty) from receipt_line')==90
        print('split 60+30 OK')
        q('update receipt_line set confirmed_qty=31 where receipt_line_id=9004')
        q('update custody_movement set qty=31 where receipt_line_id=9004')
        q('update stock_ledger set on_hand_delta=31 where event_id=9002')
        q('update stock_slice set on_hand_qty=91 where slice_id=1')
        assert errors()=={'ACCEPT_LIMIT'}
        print('split 60+31 detected')
        q('rollback to split')
        q('release split')
    if i==5:
        probe("update custody_movement set qty=11 where move_type='RETURN'",'RETURN_LIMIT')
print('PASS',sqlite3.sqlite_version)
```
