"""AUTH-04 DDL check (D16). In-memory SQLite only; the DDL folder is read, never written.
Run from the repository root:  python3 -I app/labs/auth04/check.py
Loads the REAL files 01,02,03,07,10,12,15_count_evidence,16_auth from app/prj001/db in that order into an empty
database. Nothing is patched or added: a missing approved_grant_id column or a wrong composite FK makes it fail.
AUTH04_DB_DIR points the check at another copy of the folder (used by f02_test.py). 16_auth.draft.sql in this folder
is kept as history and is not read."""
import os, sqlite3, sys
HERE = os.path.dirname(os.path.abspath(__file__))
DB = os.environ.get('AUTH04_DB_DIR') or os.path.join(HERE, '..', '..', 'prj001', 'db')
FILES = '01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007 15_count_evidence 16_auth'.split()
results = []

def boot():
    x = sqlite3.connect(':memory:')
    x.execute('PRAGMA foreign_keys=ON')
    for f in FILES:
        sql = open(os.path.join(DB, f + '.sql'), encoding='utf-8').read()
        x.executescript(sql)
    return x

def check(name, got, want):
    results.append((name, got == want))
    print(('PASS ' if got == want else 'FAIL ') + name + ('' if got == want else f'  got={got!r} want={want!r}'))

def blocked(name, fn, part):
    try:
        fn(); check(name, 'allowed', part)
    except sqlite3.DatabaseError as e:
        check(name, part if part in str(e) else str(e), part)

x = boot()
n = lambda q: x.execute(q).fetchone()[0]
# D16: the real DDL must carry the approval binding itself (nothing is added by this check)
check('T24 count_evidence.approved_grant_id exists in the real DDL', n("SELECT count(*) FROM pragma_table_info('count_evidence') WHERE name='approved_grant_id'"), 1)
fk = {}
for row in x.execute("SELECT id, seq, \"table\", \"from\", \"to\" FROM pragma_foreign_key_list('count_evidence') ORDER BY id, seq"):
    fk.setdefault(row[0], []).append(row)
shapes = [(r[0][2], tuple(c[3] for c in r), tuple(c[4] for c in r)) for r in fk.values()]
check('T25 composite FK to scope_grant has the approved columns in order',
      ('scope_grant', ('approved_grant_id', 'approved_by', 'warehouse_id', 'owner_id'), ('grant_id', 'user_id', 'warehouse_id', 'owner_id')) in shapes, True)
if not all(ok for _, ok in results):
    print('structure of the real DDL is wrong: stopping before the data checks')
    sys.exit(1)
check('T01 no trigger in schema', n("SELECT count(*) FROM sqlite_master WHERE type='trigger'"), 0)
check('T02 count_evidence has approved_grant_id', n("SELECT count(*) FROM pragma_table_info('count_evidence') WHERE name='approved_grant_id'"), 1)
# fixture: one shortage hold on slice 1 and one ledger event as ledger_mark (EX-007 seed has neither)
sid, wh, ow, pid, loc, lot = x.execute('SELECT slice_id, warehouse_id, owner_id, product_id, location_id, lot_id FROM stock_slice ORDER BY slice_id LIMIT 1').fetchone()
x.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES(600,'WMS','K600','h','{}')")
x.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) VALUES(600,600,'WMS:600','h','RECEIPT','2026-12-17')")
x.execute("INSERT INTO stock_hold(hold_id,slice_id,hold_qty,hold_reason) VALUES(8,?,1,'PICK_SHORTAGE')", (sid,))
A = "INSERT INTO auth_audit(audit_id,attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,evidence_id,command_id,doc_request_id,decision,reason_code,policy_version,channel,occurred_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,'auth-v1','OPS',10)"
def audit(i, kind, actor, checked, action='X', wo=(None, None), grant=None, ev=None, cmd=None, doc=None, decision='ALLOW'):
    x.execute(A, (i, 't', kind, actor, checked, action, *wo, grant, ev, cmd, doc, decision, 'OK'))
# D15 bootstrap: system account 90 (disabled at creation) registers admin 100 once
x.execute("INSERT INTO wms_user VALUES(90,'urn:wms:bootstrap','once','DISABLED',1,1)")
x.execute("INSERT INTO wms_user VALUES(100,'https://idp.test','admin','ACTIVE',1,NULL)")
audit(1, 'BOOTSTRAP', 90, 100, 'BOOTSTRAP')
blocked('T03 bootstrap only once', lambda: audit(2, 'BOOTSTRAP', 90, 100, 'BOOTSTRAP'), 'UNIQUE')
blocked('T04 self administration', lambda: audit(3, 'USER_CREATED', 100, 100, 'USER_CREATE'), 'CHECK')
x.execute("INSERT INTO scope_grant VALUES(10,100,?,?,'USER_ADMIN',1,90,NULL,NULL)", (wh, ow))
audit(4, 'GRANTED', 90, 100, 'GRANT', (wh, ow), 10)
blocked('T05 self grant', lambda: x.execute("INSERT INTO scope_grant VALUES(11,100,?,?,'SUPERVISOR',1,100,NULL,NULL)", (wh, ow)), 'CHECK')
blocked('T06 lowercase or wildcard role', lambda: x.execute("INSERT INTO scope_grant VALUES(12,100,?,?,'*',1,90,NULL,NULL)", (wh, ow)), 'CHECK')
for uid in (1, 2):
    x.execute("INSERT INTO wms_user VALUES(?,'https://idp.test',?,'ACTIVE',1,NULL)", (uid, f's{uid}'))
    audit(10 + uid, 'USER_CREATED', 100, uid, 'USER_CREATE')
x.execute("INSERT INTO scope_grant VALUES(13,2,?,?,'SUPERVISOR',1,100,NULL,NULL)", (wh, ow))
audit(20, 'GRANTED', 100, 2, 'GRANT', (wh, ow), 13)
x.execute("INSERT INTO scope_grant VALUES(14,1,?,?,'COUNT_EXECUTOR',1,100,NULL,NULL)", (wh, ow))
audit(21, 'GRANTED', 100, 1, 'GRANT', (wh, ow), 14)
check('T07 detection view empty after legal setup', x.execute('SELECT * FROM v_auth_errors').fetchall(), [])
# D8 composite FK on count_evidence: an evidence row approved with grant 13 must name user 2 and the same pair
mark, hid = 600, 8
E = ("INSERT INTO count_evidence(evidence_id,issuer,source_ref,purpose_code,warehouse_id,owner_id,product_id,lot_id,location_id,slice_id,hold_id,ledger_mark,book_milli,counted_milli,counted_by,counted_at,status,approved_by,approved_grant_id,approved_at,approved_loss_milli)"
     " VALUES(?, 'T', ?, 'SHORTAGE_COUNT', ?,?,?,?,?,?,?,?, 1000, 900, 1, 5, ?, ?, ?, ?, ?)")
ins = lambda i, st, by, g: x.execute(E, (i, f'R{i}', wh, ow, pid, lot, loc, sid, hid, mark, st, by, g, 6 if by else None, 100 if by else None))
blocked('T08 grant of another user', lambda: ins(501, 'APPROVED', 1, 13), 'FOREIGN KEY')
blocked('T09 grant without approver', lambda: ins(502, 'PENDING', None, 13), 'CHECK')
ins(503, 'APPROVED', 2, 13)
check('T10 unaudited approval detected', [r[0] for r in x.execute('SELECT error FROM v_auth_errors')], ['APPROVAL_WITHOUT_ORIGIN'])
audit(30, 'APPROVAL_COMMITTED', 2, 2, 'EVIDENCE_APPROVE', (wh, ow), 13, 503)
check('T11 audited approval clean', x.execute('SELECT * FROM v_auth_errors').fetchall(), [])
ins(504, 'APPROVED', 2, None)  # legacy row: allowed in DB, refused by the user-mode policy
check('T12 legacy approval without grant stays storable', n('SELECT count(*) FROM count_evidence WHERE evidence_id=504'), 1)
# D7 exactly one request reference
x.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES(701,'WMS','K701','h','{}')")
x.execute("INSERT INTO be_doc_request VALUES(701,'WMS','K701','h','{}')")
blocked('T13 both references', lambda: audit(40, 'COMMAND_COMMITTED', 1, 1, 'X', (wh, ow), 14, None, 701, 701), 'CHECK')
blocked('T14 no reference', lambda: audit(41, 'COMMAND_COMMITTED', 1, 1, 'X', (wh, ow), 14), 'CHECK')
audit(42, 'COMMAND_COMMITTED', 1, 1, 'X', (wh, ow), 14, None, 701)
audit(43, 'COMMAND_COMMITTED', 1, 1, 'X', (wh, ow), 14, None, None, 701)
blocked('T15 second document origin', lambda: audit(44, 'COMMAND_COMMITTED', 1, 1, 'X', (wh, ow), 14, None, None, 701), 'UNIQUE')
blocked('T16 doc reference on recheck', lambda: audit(45, 'APPROVER_RECHECK', 1, 2, 'X', (wh, ow), 13, 503, 701, 701), 'CHECK')
x.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES(702,'WMS','K702','h')")
audit(46, 'COMMAND_COMMITTED', 1, 1, 'X', (wh, ow), 14, None, 702)
check('T17 origin without result detected', [r[0] for r in x.execute('SELECT error FROM v_auth_errors')], ['ORIGIN_WITHOUT_RESULT'])
x.execute("DELETE FROM auth_audit WHERE audit_id=46")
# D11 disable revokes every open grant in one transaction
x.execute("UPDATE wms_user SET status='DISABLED', disabled_at=50 WHERE user_id=2")
check('T18 disabled user with open grant detected', [r[0] for r in x.execute('SELECT error FROM v_auth_errors')], ['OPEN_GRANT_OF_DISABLED_USER'])
x.execute("UPDATE scope_grant SET revoked_at=50, revoked_by=100 WHERE user_id=2 AND revoked_at IS NULL")
check('T19 revoke without audit detected', [r[0] for r in x.execute('SELECT error FROM v_auth_errors')], ['REVOKE_WITHOUT_AUDIT'])
audit(50, 'REVOKED', 100, 2, 'REVOKE', (wh, ow), 13)
audit(51, 'USER_DISABLED', 100, 2, 'USER_DISABLE')
check('T20 disable sequence clean', x.execute('SELECT * FROM v_auth_errors').fetchall(), [])
x.execute("UPDATE wms_user SET status='ACTIVE', disabled_at=NULL WHERE user_id=2")
check('T21 re-enabled user has no open grant', n("SELECT count(*) FROM scope_grant WHERE user_id=2 AND revoked_at IS NULL"), 0)
x.execute("UPDATE wms_user SET status='ACTIVE', disabled_at=NULL WHERE user_id=90")
check('T22 active bootstrap account detected', [r[0] for r in x.execute('SELECT error FROM v_auth_errors')], ['BOOTSTRAP_ACCOUNT_ACTIVE'])
check('T23 foreign_key_check', x.execute('PRAGMA foreign_key_check').fetchall(), [])
print(f"sqlite {sqlite3.sqlite_version}, python {sys.version.split()[0]}: {sum(ok for _, ok in results)}/{len(results)} passed")
sys.exit(0 if all(ok for _, ok in results) else 1)
