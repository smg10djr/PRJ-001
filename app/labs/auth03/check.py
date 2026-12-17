"""AUTH-03 design checks. Only fresh temporary SQLite files. No Rails runtime."""
import sqlite3
from pathlib import Path
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parent
base = (root / '../auth02/auth02.draft.sql').read_text(encoding='utf8')
files = '01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007 15_count_evidence'
schema = '\n'.join((root / '../../prj001/db' / (f+'.sql')).read_text(encoding='utf8') for f in files.split())
def patch(sql, old, new):
    if sql.count(old) != 1:
        raise ValueError('AUTH-02 draft changed: '+old)
    return sql.replace(old,new)

# Candidate for new schemas only. Do not run ALTER/UPDATE on an existing DB.
candidate = patch(base, 'command_id INTEGER REFERENCES command_receipt,',
                  'command_id INTEGER REFERENCES command_receipt,\n doc_request_id INTEGER REFERENCES be_doc_request(request_id),')
candidate = patch(candidate,
    "CHECK(kind NOT IN ('COMMAND_COMMITTED','APPROVER_RECHECK','REPLAY_ALLOWED') OR command_id IS NOT NULL),",
    """CHECK(kind NOT IN ('COMMAND_COMMITTED','REPLAY_ALLOWED') OR
           (command_id IS NOT NULL) + (doc_request_id IS NOT NULL) = 1),
 CHECK(doc_request_id IS NULL OR kind IN ('COMMAND_COMMITTED','REPLAY_ALLOWED')),
 CHECK(kind<>'APPROVER_RECHECK' OR command_id IS NOT NULL),""")
candidate += """
CREATE UNIQUE INDEX uq_doc_origin ON auth_audit(doc_request_id)
 WHERE kind='COMMAND_COMMITTED' AND doc_request_id IS NOT NULL;
"""
def connect(path):
    c=sqlite3.connect(path,isolation_level=None,timeout=0)
    c.executescript('PRAGMA foreign_keys=ON; PRAGMA recursive_triggers=ON; PRAGMA journal_mode=WAL;')
    return c
def setup(c,ddl):
    c.executescript(schema+'\n'+ddl)
    c.executescript("""
    INSERT INTO wms_user VALUES(1,'demo','a','ACTIVE',1,NULL),(2,'demo','b','ACTIVE',1,NULL),(9,'demo','admin','ACTIVE',1,NULL);
    INSERT INTO scope_grant VALUES(11,1,1,1,'INBOUND',1,NULL,9,NULL),(12,2,1,1,'RECEIVER',1,NULL,9,NULL);
    INSERT INTO be_doc_request VALUES(701,'WMS','K','H','DOC');
    """)
def audit(c,cmd=None,doc=None,legacy=False,actor=1,kind='COMMAND_COMMITTED'):
    cols='actor_id,checked_user_id,grant_id,kind,action_code,command_id'
    values=[actor,actor,10+actor,kind,'INBOUND_REGISTER' if actor==1 else 'RECEIPT_CONFIRM',cmd]
    if not legacy:
        cols+=',doc_request_id'
        values.append(doc)
    c.execute(f"""INSERT INTO auth_audit({cols},attempt_id,warehouse_id,owner_id,
       decision,reason_code,policy_version,channel,occurred_at)
       VALUES({','.join('?' for _ in values)},'lab',1,1,'ALLOW','OK','v1','API',2)""",values)
def check(label,actual,expected):
    if actual!=expected:
        raise AssertionError((label,actual,expected))
    print(label,actual)
def blocked(label,fn,code):
    try:
        fn()
    except sqlite3.Error as e:
        check(label,e.sqlite_errorname,code)
    else:
        raise AssertionError(label)
def stock(c):
    c.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES(701,'WMS','K','H','STOCK')")
def active(c):
    return c.execute("SELECT count(*) FROM scope_grant WHERE grant_id=11 AND revoked_at IS NULL").fetchone()[0]
with TemporaryDirectory() as td:
    old=connect(Path(td)/'old.db')
    setup(old,base)
    blocked('A01',lambda:audit(old,701,legacy=True),'SQLITE_CONSTRAINT_FOREIGNKEY')
    stock(old)
    audit(old,701,legacy=True)
    check('A02 mislinked',old.execute("""SELECT result_data FROM auth_audit JOIN command_receipt USING(command_id)
        WHERE action_code='INBOUND_REGISTER'""").fetchone()[0],'STOCK')
    old.close()
    path=Path(td)/'new.db'
    x=connect(path)
    setup(x,candidate)
    y=connect(path)
    stock(x)
    audit(x,doc=701)
    audit(x,cmd=701,actor=2)
    check('A03 distinct',x.execute('SELECT actor_id,command_id,doc_request_id FROM auth_audit ORDER BY actor_id').fetchall(),
          [(1,None,701),(2,701,None)])
    blocked('A04',lambda:audit(x,701,701),'SQLITE_CONSTRAINT_CHECK')
    blocked('A05',lambda:audit(x),'SQLITE_CONSTRAINT_CHECK')
    blocked('A06',lambda:audit(x,doc=702),'SQLITE_CONSTRAINT_FOREIGNKEY')
    blocked('A07',lambda:audit(x,doc=701),'SQLITE_CONSTRAINT_UNIQUE')
    blocked('A08',lambda:audit(x,cmd=701,actor=2),'SQLITE_CONSTRAINT_UNIQUE')
    blocked('A09',lambda:x.execute("DELETE FROM auth_audit WHERE doc_request_id=701"),'SQLITE_CONSTRAINT_TRIGGER')
    x.execute('BEGIN')
    check('A10 before revoke',active(x),1)
    y.execute('UPDATE scope_grant SET revoked_at=3,revoked_by=9 WHERE grant_id=11')
    blocked('A11',lambda:audit(x,doc=701,kind='REPLAY_ALLOWED'),'SQLITE_BUSY_SNAPSHOT')
    x.rollback()
    check('A12 fresh grant',active(x),0)
    check('A13 stale replay rows',x.execute("SELECT count(*) FROM auth_audit WHERE kind='REPLAY_ALLOWED'").fetchone()[0],0)
    x.execute('BEGIN IMMEDIATE')
    blocked('A14',lambda:y.execute("UPDATE scope_grant SET revoked_at=4,revoked_by=9 WHERE grant_id=12"),'SQLITE_BUSY')
    audit(x,cmd=701,actor=2,kind='REPLAY_ALLOWED')
    x.commit()
    check('A15 revoke after commit',y.execute("UPDATE scope_grant SET revoked_at=4,revoked_by=9 WHERE grant_id=12").rowcount,1)
    check('A16 foreign keys',x.execute('PRAGMA foreign_key_check').fetchall(),[])
    x.close()
    y.close()
print('SQLite',sqlite3.sqlite_version)
