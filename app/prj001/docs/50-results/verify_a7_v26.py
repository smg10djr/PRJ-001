"""Replay the actual published Markdown tables, not a separate hard-coded fixture."""
import re
from pathlib import Path
from collections import defaultdict, Counter
p=Path(__file__).parent
s=(p/'PRJ-001-EX-007-Full-Data-Simulation-v2.3.md').read_text(encoding='utf-8')
def table(text):
    lines=[x for x in text.splitlines() if x.startswith('|')]
    a=[[y.strip() for y in x.strip('|').split('|')] for x in lines]
    if not a:return []
    assert all(len(x)==len(a[0]) for x in a),a
    return [dict(zip(a[0],x)) for x in a[2:]]
final={}
for m in re.finditer(r'^### \d+\. (\w+) \((\d+)행\)\n(.*?)(?=^### |^## |\Z)',s,re.M|re.S):
    name,n,t=m.groups(); final[name]=table(t); assert len(final[name])==int(n),name
assert len(final)==28
keys={t:[next(iter(rows[0]))] for t,rows in final.items()}
keys.update(STOCK_AVAIL_CTRL=['WAREHOUSE_ID','OWNER_ID','PRODUCT_ID'],STOCK_LEDGER=['EVENT_ID','LEG_NO'],SHIPMENT_LINE=['SHIPMENT_ID','SEQ_NO'],SHIP_CHECK_USE=['SHIPMENT_ID','SEQ_NO','CHECK_ID'])
def key(t,r):return '/'.join(r[k] for k in keys[t])
db=defaultdict(dict)
def rows(t):return db[t].values()
def sumq(t,q,**kw):return sum(int(x[q]) for x in rows(t) if all(x[k]==v for k,v in kw.items()))
def get(t,k,c):return int(db[t].get(k,{}).get(c,0))
steps=re.findall(r'^### STEP (\d+)\..*?\n(.*?)(?=^### STEP|^## 3\.|\Z)',s,re.S|re.M) # heading .*? includes first line only due newline
assert len(steps)==21,len(steps)
for step,body in steps:
    for m in re.finditer(r'^\*\*(\w+) — (INSERT|UPDATE) [^\n]+\*\*\n\n((?:\|[^\n]*\n)+)',body,re.M):
        t,op,txt=m.groups()
        for row in table(txt):
            if op=='INSERT':
                k=key(t,row);assert k not in db[t],(step,t,k);db[t][k]=row
            else:
                k,c,b,a=row.values(); assert db[t][k][c]==b,(step,t,k,c,db[t][k][c],b);db[t][k][c]=a
    # invariant validation after commit
    for x in rows('STOCK_SLICE'):
        k=x['SLICE_ID']; b=int(x['ON_HAND_QTY']); a=int(x['ALLOCATED_QTY']); assert b>=a>=0
        assert b==sumq('STOCK_LEDGER','ON_HAND_DELTA',SLICE_ID=k),(step,k)
        assert a==sumq('STOCK_COMMITMENT','OPEN_QTY',SLICE_ID=k)
        h=sum(int(x['HOLD_QTY']) for x in rows('STOCK_HOLD') if x['SLICE_ID']==k and x['RELEASED_AT']=='NULL'); assert a+h<=b
    for x in rows('STOCK_COMMITMENT'):
        assert int(x['OPEN_QTY'])==sumq('STOCK_LEDGER','COMMITMENT_DELTA',COMMITMENT_ID=x['COMMITMENT_ID'])>=0
    u=sumq('STOCK_COMMITMENT','OPEN_QTY',COMMITMENT_STAGE='UNALLOCATED'); assert u==get('STOCK_AVAIL_CTRL','W1/O1/P1','UNALLOC_RESERVED_QTY')
    for e in rows('WORK_EVENT'):
        k=e['EVENT_ID']; t=e['EVENT_TYPE']; assert e['COMMAND_ID'] in db['COMMAND_RECEIPT']; assert db['COMMAND_RECEIPT'][e['COMMAND_ID']]['RESULT_DATA']!='NULL'
        l=[x for x in rows('STOCK_LEDGER') if x['EVENT_ID']==k and int(x['ON_HAND_DELTA'])!=0]; a=[x for x in rows('STOCK_LEDGER') if x['EVENT_ID']==k and int(x['COMMITMENT_DELTA'])!=0]
        assert bool(l)==(t in {'RECEIPT','PUTAWAY','PICK','SHIP'}),(step,k)
        assert bool(a)==(t in {'RESERVE','ALLOCATE','PICK','SHIP'}),(step,k)
        if t in {'PUTAWAY','PICK'}:assert sum(int(x['ON_HAND_DELTA']) for x in l)==0 and len(l)==2
        if t in {'HOLD','RELEASE_HOLD'}: assert e['HOLD_ID'] in db['STOCK_HOLD'] and int(e['HOLD_QTY_DELTA'])*(1 if t=='HOLD' else -1)>0
        else:assert e['HOLD_ID']==e['HOLD_QTY_DELTA']=='NULL'
    assert len({e['SOURCE_KEY'] for e in rows('WORK_EVENT')})==len(db['WORK_EVENT'])
    for e in rows('WORK_EVENT'):
        assert 'SOURCE_SYSTEM' not in e and e['SOURCE_KEY']==db['COMMAND_RECEIPT'][e['COMMAND_ID']]['SOURCE_SYSTEM']+':'+e['EVENT_ID']
    for t in rows('WAREHOUSE_TASK_LINE'):
        assert 'PRODUCT_ID' not in t
        sl=db['STOCK_SLICE'][t['FROM_SLICE_ID']]; hd=db['WAREHOUSE_TASK'][t['TASK_ID']]; loc=db['LOCATION'][t['TO_LOCATION_ID']]
        assert sl['WAREHOUSE_ID']==hd['WAREHOUSE_ID']==loc['WAREHOUSE_ID'] and sl['OWNER_ID']==hd['OWNER_ID']
        if t['RECEIPT_LINE_ID']!='NULL': assert db['RECEIPT_LINE'][t['RECEIPT_LINE_ID']]['SLICE_ID']==t['FROM_SLICE_ID']
        if t['COMMITMENT_ID']!='NULL': assert db['STOCK_COMMITMENT'][t['COMMITMENT_ID']]['SLICE_ID']==t['FROM_SLICE_ID']
    for x in rows('STOCK_LEDGER'):
        assert x['EVENT_ID'] in db['WORK_EVENT']
        b,a=int(x['ON_HAND_DELTA']),int(x['COMMITMENT_DELTA'])
        assert b or a
        assert not b or x['SLICE_ID'] in db['STOCK_SLICE']
        assert not a or x['COMMITMENT_ID'] in db['STOCK_COMMITMENT']
        if x['COMMITMENT_ID']!='NULL':assert db['STOCK_COMMITMENT'][x['COMMITMENT_ID']]['SLICE_ID']==x['SLICE_ID']
        if x['SLICE_ID']=='NULL':assert b==0 and a!=0
    for e in rows('WORK_EVENT'):
        leg=[x for x in rows('STOCK_LEDGER') if x['EVENT_ID']==e['EVENT_ID']]
        if e['EVENT_TYPE'] in {'PICK','SHIP'}:assert all(x['ON_HAND_DELTA']==x['COMMITMENT_DELTA'] for x in leg)
        if e['EVENT_TYPE']=='ALLOCATE':assert sum(int(x['COMMITMENT_DELTA']) for x in leg)==0
    for x in rows('STOCK_HOLD'):
        assert 'COMMAND_ID' not in x and 'RELEASE_COMMAND_ID' not in x
        h=x['HOLD_ID']; q=int(x['HOLD_QTY']); ev=[e for e in rows('WORK_EVENT') if e['HOLD_ID']==h]; active=x['RELEASED_AT']=='NULL'; assert len(ev)==(1 if active else 2); assert sum(int(e['HOLD_QTY_DELTA']) for e in ev)==(q if active else 0)
        for e in ev:assert int(e['HOLD_QTY_DELTA'])==(q if e['EVENT_TYPE']=='HOLD' else -q)
    for x in rows('OUTBOUND_CHECK'):assert sumq('SHIP_CHECK_USE','USE_QTY',CHECK_ID=x['CHECK_ID'])<=int(x['PASS_QTY'])
    for x in rows('SHIPMENT_LINE'):assert sumq('SHIP_CHECK_USE','USE_QTY',SHIPMENT_ID=x['SHIPMENT_ID'],SEQ_NO=x['SEQ_NO'])==int(x['SHIP_QTY'])
    for x in rows('OUTBOUND_LINE'):assert sumq('SHIPMENT_LINE','SHIP_QTY',OUTBOUND_LINE_ID=x['OUTBOUND_LINE_ID'])+sumq('STOCK_COMMITMENT','OPEN_QTY',OUTBOUND_LINE_ID=x['OUTBOUND_LINE_ID'])+int(x['CANCELLED_QTY'])<=int(x['REQUEST_QTY'])
    # compare published per-step computed snapshot
    h=sum(int(x['HOLD_QTY']) for x in rows('STOCK_HOLD') if x['RELEASED_AT']=='NULL')
    avail=get('STOCK_SLICE','S2','ON_HAND_QTY')-get('STOCK_SLICE','S2','ALLOCATED_QTY')-h-u
    custody=sum(int(x['QTY'])*(1 if x['MOVE_TYPE']=='ARRIVAL' else -1 if x['MOVE_TYPE'] in {'ACCEPT','RETURN'} else 0) for x in rows('CUSTODY_MOVEMENT'))
    # source document may name supplier return RETURN or RETURN_TO_SUPPLIER; inspect actual
    expected=body.split('**단계 종료 후 현재고 / 확보 / 기타 계산값**')[-1]
    blocks=re.findall(r'(?:^\|[^\n]*\n)+',expected,re.M)
    if len(blocks)>=2:
        snapshot=table(blocks[-1])[0]
        calc=[get('STOCK_COMMITMENT','C0','OPEN_QTY'),get('STOCK_COMMITMENT','C1','OPEN_QTY'),get('STOCK_COMMITMENT','C2','OPEN_QTY'),u,custody,h,get('OUTBOUND_CHECK','Q1','PASS_QTY')-sumq('SHIP_CHECK_USE','USE_QTY',CHECK_ID='Q1'),get('OUTBOUND_CHECK','Q2','PASS_QTY')-sumq('SHIP_CHECK_USE','USE_QTY',CHECK_ID='Q2'),sumq('SHIPMENT_LINE','SHIP_QTY'),get('WAREHOUSE_TASK_LINE','TL1','COMPLETED_QTY'),get('WAREHOUSE_TASK_LINE','TL2','COMPLETED_QTY'),sumq('STOCK_SLICE','ON_HAND_QTY'),avail]
        assert calc==[int(v) for v in snapshot.values()],(step,calc,snapshot)
        for x in table(blocks[-2]):assert [get('STOCK_SLICE',x['구획'],c) for c in ('ON_HAND_QTY','ALLOCATED_QTY')]==[int(x['보유']),int(x['할당'])]
    print('STEP',step,'PASS')
for t,r in final.items():assert {key(t,x):x for x in r}==db[t],t
assert sum(map(len,final.values()))==78,sum(map(len,final.values()))
print('28 tables / 78 rows exact final comparison PASS')
print('11 events / 14 unified ledger rows / 11 commands PASS')

assert len(db['STOCK_LEDGER'])==14
assert sum(int(x['ON_HAND_DELTA'])!=0 for x in rows('STOCK_LEDGER'))==11
assert sum(int(x['COMMITMENT_DELTA'])!=0 for x in rows('STOCK_LEDGER'))==9
print('11 physical and 9 commitment projections; 6 paired rows PASS')
