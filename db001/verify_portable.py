from pathlib import Path
import sqlite3, re
ROOT=Path(__file__).resolve().parent

def convert(sql):
    return sql.replace("SYSTIMESTAMP", "CURRENT_TIMESTAMP").replace("TRUNC(EFFECTIVE_DATE)","date(EFFECTIVE_DATE)").replace("DATE '2026-12-15'","'2026-12-15'")

def verify(model):
    c=sqlite3.connect(':memory:')
    c.execute('PRAGMA foreign_keys=ON')
    c.executescript(convert((ROOT/model/'01_schema.sql').read_text()))
    f=(ROOT/model/'02_fixture.sql').read_text()
    parts=re.split(r'(?m)^PROMPT STEP (\d+): .*$',f)
    c.executescript('BEGIN;\n'+convert(parts[0]))
    for step,block in zip(parts[1::2],parts[2::2]):
        dml,check=block.split('DECLARE N NUMBER;',1)
        c.executescript(convert(dml))
        predicate=check.split('SELECT CASE WHEN ',1)[1].split(' THEN 1 ELSE 0 END INTO N FROM DUAL;',1)[0]
        assert c.execute('SELECT CASE WHEN '+predicate+' THEN 1 ELSE 0 END').fetchone()==(0,), (model,step)
        assert c.execute('SELECT COUNT(*) FROM V_INVARIANT_ERRORS').fetchone()==(0,), (model,step)
    invalid=["UPDATE STOCK_SLICE SET ON_HAND_QTY=-1 WHERE SLICE_ID=2", "UPDATE STOCK_SLICE SET ALLOCATED_QTY=999 WHERE SLICE_ID=2", "INSERT INTO STOCK_COMMITMENT VALUES(99,2,1,1,1,NULL,'PICKED',1)", "INSERT INTO COMMAND_RECEIPT(COMMAND_ID,SOURCE_SYSTEM,REQUEST_KEY,PAYLOAD_HASH) VALUES(99,'LAB','C1','x')", "INSERT INTO STOCK_LEDGER VALUES(1,99,2,3,-1)" if model=='A8' else "UPDATE WORK_EVENT SET FROM_COMMITMENT_ID=3 WHERE EVENT_ID=3"]
    for sql in invalid:
        try:
            c.execute(sql)
        except sqlite3.IntegrityError:
            c.rollback()
        else:
            raise AssertionError((model,sql))
    c.execute('BEGIN')
    c.execute('UPDATE STOCK_SLICE SET ON_HAND_QTY=ON_HAND_QTY-1 WHERE SLICE_ID=2')
    assert c.execute('SELECT COUNT(*) FROM V_INVARIANT_ERRORS').fetchone()==(1,)
    c.rollback()
    assert c.execute('SELECT COUNT(*) FROM V_INVARIANT_ERRORS').fetchone()==(0,)
    print(model, '12 steps; 5 rejected constraints; injection and rollback: PASS')
    return c.execute('SELECT EVENT_ID,LEG_NO,SLICE_ID,COMMITMENT_ID,QTY_DELTA FROM V_STOCK_LEDGER ORDER BY EVENT_ID,LEG_NO').fetchall()

assert verify('A8')==verify('B7')
print('A8/B7 ledger equality: PASS. SQLite only; Oracle execution pending.')
