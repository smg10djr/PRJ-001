"""EX-007 projection tests for additional candidates, not a production schema or policy test."""
import re, sqlite3
from pathlib import Path
from collections import Counter
p=Path(__file__).parent
s=(p/'PRJ-001-EX-007-Full-Data-Simulation-v2.3.md').read_text()
def table(t):
    a=[[x.strip() for x in l.strip('|').split('|')] for l in t.splitlines() if l.startswith('|')]
    return [dict(zip(a[0],x)) for x in a[2:]]
d={m[1]:table(m[2]) for m in re.finditer(r'^### \d+\. (\w+) \(\d+행\)\n(.*?)(?=^### |^## |\Z)',s,re.M|re.S)}
by=lambda name,k:{x[k]:x for x in d[name]}
events=by('WORK_EVENT','EVENT_ID'); commits=by('STOCK_COMMITMENT','COMMITMENT_ID'); orders=by('OUTBOUND_LINE','OUTBOUND_LINE_ID'); ships=by('SHIPMENT','EVENT_ID'); checks=by('OUTBOUND_CHECK','CHECK_ID')
# 1:1 candidate shipment detail projection.
projected=[]
for l in d['STOCK_LEDGER']:
    if events[l['EVENT_ID']]['EVENT_TYPE']!='SHIP':continue
    sh=ships[l['EVENT_ID']];c=commits[l['COMMITMENT_ID']];o=orders[c['OUTBOUND_LINE_ID']]
    assert c['SLICE_ID']==l['SLICE_ID'] and o['OUTBOUND_ID']==sh['OUTBOUND_ID']
    assert int(l['ON_HAND_DELTA'])==int(l['COMMITMENT_DELTA'])<0
    projected.append(dict(SHIPMENT_ID=sh['SHIPMENT_ID'],SEQ_NO=l['LEG_NO'],OUTBOUND_ID=o['OUTBOUND_ID'],OUTBOUND_LINE_ID=o['OUTBOUND_LINE_ID'],COMMITMENT_ID=c['COMMITMENT_ID'],SLICE_ID=l['SLICE_ID'],SHIP_QTY=str(-int(l['ON_HAND_DELTA']))))
assert projected==d['SHIPMENT_LINE']; print('Candidate SHIPMENT_LINE: 2 exact projected rows PASS')
# Candidate CHECK_ID per shipping leg. Preserve quantity and source-check use by splitting leg.
for line in projected:
    uses=[u for u in d['SHIP_CHECK_USE'] if (u['SHIPMENT_ID'],u['SEQ_NO'])==(line['SHIPMENT_ID'],line['SEQ_NO'])]
    assert sum(int(u['USE_QTY']) for u in uses)==int(line['SHIP_QTY'])
    assert all(checks[u['CHECK_ID']]['COMMITMENT_ID']==line['COMMITMENT_ID'] for u in uses)
for q in checks.values():assert sum(int(u['USE_QTY']) for u in d['SHIP_CHECK_USE'] if u['CHECK_ID']==q['CHECK_ID'])<=int(q['PASS_QTY'])
print('Candidate CHECK_ID split: 3 ship legs, same ship quantities and check use PASS')
# Current sample has one line per header. Do not infer future one-to-one requirement.
assert all(n==1 for n in Counter(x['TASK_ID'] for x in d['WAREHOUSE_TASK_LINE']).values())
assert len(d['WAREHOUSE_TASK_LINE'])==len(d['WAREHOUSE_TASK'])==2
print('Candidate task flatten: 2 task pairs in sample PASS (not proof of future batch semantics)')
# Test exact ledger CHECK/FK clauses of candidate DDL in SQLite using minimal parent doubles.
conn=sqlite3.connect(':memory:');conn.execute('PRAGMA foreign_keys=ON')
conn.executescript('CREATE TABLE WORK_EVENT(EVENT_ID INTEGER PRIMARY KEY); CREATE TABLE STOCK_SLICE(SLICE_ID INTEGER PRIMARY KEY); CREATE TABLE STOCK_COMMITMENT(COMMITMENT_ID INTEGER PRIMARY KEY,SLICE_ID INTEGER,UNIQUE(COMMITMENT_ID,SLICE_ID)); INSERT INTO WORK_EVENT VALUES(1); INSERT INTO STOCK_SLICE VALUES(1),(2); INSERT INTO STOCK_COMMITMENT VALUES(1,NULL),(2,1);')
ddl=(p.parents[1]/'db003/A7-v2.6/01_schema.sql').read_text(); sql=re.search(r'CREATE TABLE STOCK_LEDGER \(.*?\);',ddl,re.S)[0];conn.execute(sql)
ins='INSERT INTO STOCK_LEDGER(EVENT_ID,LEG_NO,SLICE_ID,COMMITMENT_ID,ON_HAND_DELTA,COMMITMENT_DELTA,COMMITMENT_RECORDED_AT) VALUES(?,?,?,?,?,?,?)'
valid=[(1,1,None,1,0,80,'t'),(1,2,1,2,-50,-50,'t'),(1,3,1,None,90,0,None)]
for row in valid:conn.execute(ins,row)
for row in [(1,4,1,None,0,0,None),(1,4,None,1,5,0,None),(1,4,1,None,0,5,'t'),(1,4,2,2,0,5,'t'),(1,4,None,999,0,5,'t'),(1,4,1,2,0,5,None),(1,4,1,1,0,5,'t')]:
    try:conn.execute(ins,row)
    except sqlite3.IntegrityError:pass
    else:raise AssertionError(row)
# A NULL child component passes composite FK but fails null-safe comparison.
conn.execute(ins,(1,4,None,2,0,5,'t'))
q='SELECT L.LEG_NO FROM STOCK_LEDGER L JOIN STOCK_COMMITMENT C ON L.COMMITMENT_ID=C.COMMITMENT_ID WHERE L.SLICE_ID<>C.SLICE_ID OR (L.SLICE_ID IS NULL AND C.SLICE_ID IS NOT NULL) OR (L.SLICE_ID IS NOT NULL AND C.SLICE_ID IS NULL) ORDER BY L.LEG_NO'
assert conn.execute(q).fetchall()==[(4,)]
print('SQLite ledger constraints: 3 valid / 7 rejected / 1 NULL mismatch detected by diagnostic PASS')
