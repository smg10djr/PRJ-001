"""AUTH-02 independent review probes. Isolated :memory: SQLite, no WMS connection, no application DDL changed.
Run from the repository root:  python3 app/labs/auth02_review/review_check.py
Each probe prints  R## <name> -> <observed>.  'FINDING' marks a gap in the candidate DDL, 'HELD' a protection that holds.
The probes use data written independently of app/labs/auth02/check.py."""
import sqlite3, time
from pathlib import Path

root = Path(__file__).resolve().parent
DB = root / '../../prj001/db'
LAB = root / '../auth02/auth02.draft.sql'
n = 0
results = []

def fresh(recursive=True, with_triggers=True):
    db = sqlite3.connect(':memory:', isolation_level=None)
    db.execute('PRAGMA foreign_keys=ON')
    db.execute('PRAGMA recursive_triggers=%d' % (1 if recursive else 0))
    for name in "01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007 15_count_evidence".split():
        db.executescript((DB / (name + '.sql')).read_text(encoding='utf8'))
    sql = LAB.read_text(encoding='utf8')
    if not with_triggers:
        sql = sql.split('-- Lab-only protection')[0]
    db.executescript(sql)
    for uid in (1, 2, 3, 9):
        db.execute("INSERT INTO wms_user VALUES(?,'idp',?,'ACTIVE',1,NULL)", (uid, 'u%d' % uid))
    return db

def probe(tag, name, verdict, detail):
    global n
    n += 1
    results.append((tag, name, verdict, detail))
    print('R%02d %-8s %s -> %s' % (n, verdict, name, detail))

def accepted(db, sql, *args):
    try:
        db.execute(sql, args)
        return True
    except sqlite3.IntegrityError as e:
        return str(e)[:60]

# --- R01 future-dated revocation is indistinguishable from an immediate one (the lookup filters revoked_at IS NULL)
db = fresh()
db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'SUPERVISOR',2,NULL,9,NULL)")
ok = accepted(db, "UPDATE scope_grant SET revoked_at=1000000,revoked_by=9 WHERE grant_id=10")
active_at_500 = db.execute("SELECT count(*) FROM scope_grant WHERE user_id=1 AND role_code='SUPERVISOR' AND valid_from<=500 AND revoked_at IS NULL").fetchone()[0]
probe('DDL', 'scheduled revocation (revoked_at in the future) accepted; lookup treats it as revoked now', 'FINDING' if ok is True and active_at_500 == 0 else 'HELD', 'accepted=%s active_at_500=%s' % (ok, active_at_500))

# --- R02 DISABLED -> ACTIVE reactivation silently revives every open grant
db = fresh()
db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'SUPERVISOR',2,NULL,9,NULL)")
db.execute("UPDATE wms_user SET status='DISABLED',disabled_at=5 WHERE user_id=1")
ok = accepted(db, "UPDATE wms_user SET status='ACTIVE',disabled_at=NULL WHERE user_id=1")
alive = db.execute("SELECT count(*) FROM scope_grant g JOIN wms_user u USING(user_id) WHERE g.grant_id=10 AND u.status='ACTIVE' AND g.revoked_at IS NULL").fetchone()[0]
probe('DDL', 'reactivating a disabled user is allowed and the old open grant is valid again', 'FINDING' if ok is True and alive == 1 else 'HELD', 'accepted=%s grant_valid=%s' % (ok, alive))

# --- R03 disabled_at can be rewritten after the fact
db = fresh()
db.execute("UPDATE wms_user SET status='DISABLED',disabled_at=5 WHERE user_id=2")
ok = accepted(db, "UPDATE wms_user SET disabled_at=99 WHERE user_id=2")
probe('DDL', 'disabled_at rewritten while DISABLED', 'FINDING' if ok is True else 'HELD', 'accepted=%s' % ok)

# --- R04 REPLACE bypass when recursive_triggers is off (a default Rails SQLite connection does not set it)
db = fresh(recursive=False)
db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'SUPERVISOR',2,5,9,9)")
ok = accepted(db, "INSERT OR REPLACE INTO scope_grant VALUES(10,1,1,1,'SUPERVISOR',2,NULL,9,NULL)")
reopened = db.execute("SELECT revoked_at FROM scope_grant WHERE grant_id=10").fetchone()[0]
probe('OPS', 'INSERT OR REPLACE un-revokes a grant when recursive_triggers=0', 'FINDING' if ok is True and reopened is None else 'HELD', 'accepted=%s revoked_at_after=%s' % (ok, reopened))
db = fresh(recursive=True)
db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'SUPERVISOR',2,5,9,9)")
ok = accepted(db, "INSERT OR REPLACE INTO scope_grant VALUES(10,1,1,1,'SUPERVISOR',2,NULL,9,NULL)")
probe('DDL', 'same REPLACE with recursive_triggers=1', 'HELD' if ok is not True else 'FINDING', 'result=%s' % ok)
db = fresh(recursive=False)
ok = accepted(db, "INSERT OR REPLACE INTO wms_user VALUES(2,'idp','attacker','ACTIVE',1,NULL)")
subj = db.execute("SELECT subject FROM wms_user WHERE user_id=2").fetchone()[0]
probe('OPS', 'INSERT OR REPLACE re-points a user number to another external account when recursive_triggers=0', 'FINDING' if ok is True and subj == 'attacker' else 'HELD', 'accepted=%s subject=%s' % (ok, subj))

# --- R05 first-writer-wins: an origin row can be planted with a false actor and then blocks the service insert
db = fresh()
db.execute("INSERT INTO scope_grant VALUES(10,3,1,1,'COUNT_EXECUTOR',2,NULL,9,NULL)")
db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES(701,'WMS','K','h','OK')")
cols = "(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,command_id,decision,reason_code,policy_version,channel,occurred_at)"
planted = accepted(db, "INSERT INTO auth_audit%s VALUES('x','COMMAND_COMMITTED',3,3,'SHORTAGE_COUNT',1,1,10,701,'ALLOW','OK','v','API',3)" % cols)
real = accepted(db, "INSERT INTO auth_audit%s VALUES('y','COMMAND_COMMITTED',3,3,'SHORTAGE_COUNT',1,1,10,701,'ALLOW','OK','v','API',3)" % cols)
probe('DDL', 'origin row accepted without proof it matches the command executor; second (real) origin is then refused', 'FINDING' if planted is True and real is not True else 'HELD', 'planted=%s real=%s (no DB-level link between COMMAND_RECEIPT and the actor)' % (planted, real))

# --- R06 APPROVAL_COMMITTED actor/scope are not tied to the evidence row (only the service join checks it)
db = fresh()
db.execute("INSERT INTO scope_grant VALUES(10,2,1,1,'SUPERVISOR',2,NULL,9,NULL)")
db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES(600,'WMS','S','h','OK')")
db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) VALUES(600,600,'E600','h','ADJUST_IN','2026-12-15')")
db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES(600,1,2,100)")
db.execute("INSERT INTO stock_hold(hold_id,slice_id,hold_qty,hold_reason) VALUES(8,2,10,'PICK_SHORTAGE')")
db.execute("""INSERT INTO count_evidence(evidence_id,issuer,source_ref,purpose_code,warehouse_id,owner_id,product_id,lot_id,location_id,slice_id,hold_id,ledger_mark,book_milli,counted_milli,counted_by,counted_at,status)
 VALUES(501,'lab','R1','SHORTAGE_COUNT',1,1,1,1,2,2,8,600,100000,90000,1,3,'PENDING')""")
ok = accepted(db, "INSERT INTO auth_audit%s VALUES('z','APPROVAL_COMMITTED',2,2,'EVIDENCE_APPROVE',1,1,10,NULL,'ALLOW','OK','v','API',4)" % cols.replace('command_id','evidence_id').replace('(attempt','(attempt'))
ok2 = accepted(db, "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,evidence_id,decision,reason_code,policy_version,channel,occurred_at) VALUES('z2','APPROVAL_COMMITTED',2,2,'EVIDENCE_APPROVE',1,1,10,501,'ALLOW','OK','v','API',4)")
st = db.execute("SELECT status,approved_by FROM count_evidence WHERE evidence_id=501").fetchone()
probe('DDL', 'APPROVAL_COMMITTED row accepted for an evidence still PENDING with no approver', 'FINDING' if ok2 is True and st[0] == 'PENDING' else 'HELD', 'with_evidence_id=%s evidence_state=%s' % (ok2, tuple(st)))

# --- R07 count_evidence.counted_by / approved_by are not foreign keys to wms_user
probe('DDL', 'count_evidence.counted_by/approved_by reference no user table', 'FINDING' if db.execute("SELECT count(*) FROM pragma_foreign_key_list('count_evidence') WHERE \"from\" IN ('counted_by','approved_by')").fetchone()[0] == 0 else 'HELD',
      'FK on those columns: 0; value 5 or 999 is accepted: ' + str(accepted(db, "UPDATE count_evidence SET counted_by=999 WHERE evidence_id=501")))

# --- R08 role_code is free text: case or spacing typos create a grant no lookup will ever match
db = fresh()
ok = accepted(db, "INSERT INTO scope_grant VALUES(10,1,1,1,' Supervisor ',2,NULL,9,NULL)")
probe('DDL', 'role_code accepts any non-blank text (D2 keeps mapping in code, so no table to check against)', 'FINDING-LOW' if ok is True else 'HELD', 'accepted=%s' % ok)

# --- R09 grant by a DISABLED user and revoke before grant are not blocked by the DDL
db = fresh()
db.execute("UPDATE wms_user SET status='DISABLED',disabled_at=5 WHERE user_id=9")
ok = accepted(db, "INSERT INTO scope_grant VALUES(10,1,1,1,'SUPERVISOR',6,NULL,9,NULL)")
probe('DDL', 'a DISABLED user can still appear as granted_by (no status check, no granter-role check)', 'FINDING-LOW' if ok is True else 'HELD', 'accepted=%s' % ok)

# --- R10 same person under two external accounts defeats D4 (DDL only knows issuer+subject)
db = fresh()
ok = accepted(db, "INSERT INTO wms_user VALUES(7,'idp','U1','ACTIVE',1,NULL)")
probe('POLICY', 'second account for the same human is accepted (case-different subject)', 'FINDING-LOW' if ok is True else 'HELD', 'accepted=%s; D4 cannot be enforced across accounts' % ok)

# --- R11 audit rows other than the two origin kinds are mutable and deletable (D5 scope), including DENIED/REGISTERED
db = fresh()
db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'COUNTER',2,NULL,9,NULL)")
db.execute("INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,decision,reason_code,policy_version,channel,occurred_at) VALUES('g','GRANTED',9,1,'GRANT',1,1,10,'ALLOW','OK','v','OPS',2)")
ok = accepted(db, "DELETE FROM auth_audit WHERE kind='GRANTED'")
probe('POLICY', 'GRANTED/REVOKED/REGISTERED/CANCELLED/DENIED audit rows can be deleted', 'NOTE' if ok is True else 'HELD', 'deleted=%s (consistent with D5 scope, but the grant history needed to explain an old approval is only in SCOPE_GRANT)' % ok)

# --- R12 GRANTED audit actor is not tied to scope_grant.granted_by
db = fresh()
db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'COUNTER',2,NULL,9,NULL)")
ok = accepted(db, "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,decision,reason_code,policy_version,channel,occurred_at) VALUES('g','GRANTED',3,1,'GRANT',1,1,10,'ALLOW','OK','v','OPS',2)")
probe('DDL', 'GRANTED audit row names an actor (3) other than granted_by (9)', 'FINDING-LOW' if ok is True else 'HELD', 'accepted=%s' % ok)

# --- R13 composite FK really blocks a cross-user grant reference, and partial NULLs cannot skip it
db = fresh()
db.execute("INSERT INTO scope_grant VALUES(10,2,1,1,'SUPERVISOR',2,NULL,9,NULL)")
a = accepted(db, "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,decision,reason_code,policy_version,channel,occurred_at) VALUES('a','ACCESS',1,1,'X',1,1,10,'ALLOW','OK','v','API',2)")   # grant 10 belongs to user 2
b = accepted(db, "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,decision,reason_code,policy_version,channel,occurred_at) VALUES('b','ACCESS',2,NULL,'X',1,1,10,'ALLOW','OK','v','API',2)")
c = accepted(db, "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,decision,reason_code,policy_version,channel,occurred_at) VALUES('c','ACCESS',2,2,'X',NULL,NULL,10,'ALLOW','OK','v','API',2)")
d = accepted(db, "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,decision,reason_code,policy_version,channel,occurred_at) VALUES('d','ACCESS',2,2,'X',1,2,10,'ALLOW','OK','v','API',2)")
probe('DDL', 'cross-user grant reference / NULL checked user / NULL scope / wrong owner are all refused', 'HELD' if all(x is not True for x in (a, b, c, d)) else 'FINDING', 'wrong_user(FK)=%s null_user=%s null_scope=%s wrong_owner(FK)=%s' % (a, b, c, d))

# --- R14 AI channel needs an agent id; non-AI may still carry one
db = fresh()
db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'COUNTER',2,NULL,9,NULL)")
ok = accepted(db, "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,decision,reason_code,policy_version,channel,occurred_at) VALUES('ai','ACCESS',1,1,'X',1,1,10,'ALLOW','OK','v','AI',2)")
probe('DDL', 'AI channel without agent_id', 'HELD' if ok is not True else 'FINDING', 'result=%s' % ok)

# --- R15 query plans for the lookups the service would run on every request
db = fresh()
def plan(q, *a):
    return ' | '.join(r[3] for r in db.execute('EXPLAIN QUERY PLAN ' + q, a).fetchall())
p1 = plan("SELECT grant_id FROM scope_grant JOIN wms_user USING(user_id) WHERE user_id=? AND warehouse_id=? AND owner_id=? AND role_code=? AND status='ACTIVE' AND valid_from<=? AND revoked_at IS NULL", 1, 1, 1, 'SUPERVISOR', 5)
p2 = plan("SELECT * FROM scope_grant WHERE user_id=? ORDER BY grant_id", 1)
p3 = plan("SELECT * FROM auth_audit WHERE evidence_id=? ORDER BY occurred_at", 501)
p4 = plan("SELECT * FROM auth_audit WHERE command_id=? AND kind='COMMAND_COMMITTED'", 701)
p5 = plan("SELECT * FROM auth_audit WHERE checked_user_id=?", 2)
probe('PERF', 'current-grant lookup uses uq_grant_open', 'HELD' if 'uq_grant_open' in p1 else 'FINDING', p1)
probe('PERF', 'all grants of a user (history screen, revocation audit)', 'NOTE' if 'SCAN' in p2.upper() and 'INDEX' not in p2.upper() else 'HELD', p2)
probe('PERF', 'origin lookup by command', 'HELD' if 'uq_command_origin' in p4 else 'NOTE', p4)
probe('PERF', 'audit by checked_user_id (who was checked) has no index', 'NOTE' if 'SCAN' in p5.upper() and 'INDEX' not in p5.upper() else 'HELD', p5)
probe('PERF', 'audit by evidence uses ix_auth_evidence', 'HELD' if 'ix_auth_evidence' in p3 else 'NOTE', p3)

# --- R16 bulk insert cost: 200k audit rows, one transaction, with / without secondary indexes and with / without triggers
def bulk(db, rows=200000):
    db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'COUNTER',2,NULL,9,NULL)")
    data = [('a%d' % i, 'ACCESS', 1, 1, 'X', 1, 1, 10, 'ALLOW', 'OK', 'v', 'API', 2 + i) for i in range(rows)]
    t = time.perf_counter()
    db.execute('BEGIN')
    db.executemany("INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,decision,reason_code,policy_version,channel,occurred_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)", data)
    db.execute('COMMIT')
    return time.perf_counter() - t
t_full = bulk(fresh())
t_notrig = bulk(fresh(with_triggers=False))
d3 = fresh(with_triggers=False)
d3.execute('DROP INDEX ix_auth_actor'); d3.execute('DROP INDEX ix_auth_evidence')
t_noidx = bulk(d3)
probe('PERF', '200k ACCESS audit rows in one transaction (in-memory, single connection)', 'NOTE',
      'full=%.2fs no_triggers=%.2fs no_secondary_indexes=%.2fs (insert path fires no trigger: all six are BEFORE UPDATE/DELETE)' % (t_full, t_notrig, t_noidx))

# --- R17 trigger firing cost on UPDATE of non-origin audit rows (only the WHEN clause is evaluated)
db = fresh()
bulk(db, 50000)
t = time.perf_counter()
db.execute("UPDATE auth_audit SET reason_code='X2' WHERE kind='ACCESS'")
t_up = time.perf_counter() - t
db2 = fresh(with_triggers=False)
bulk(db2, 50000)
t = time.perf_counter()
db2.execute("UPDATE auth_audit SET reason_code='X2' WHERE kind='ACCESS'")
t_up2 = time.perf_counter() - t
probe('PERF', 'UPDATE of 50k non-origin audit rows with / without trigger', 'NOTE', 'with=%.2fs without=%.2fs' % (t_up, t_up2))

# --- R18 legacy numeric actors: existing evidence rows carry counted_by=5 / approved_by=7 with no wms_user row
db = fresh()
db.execute("""INSERT INTO count_evidence(evidence_id,issuer,source_ref,purpose_code,warehouse_id,owner_id,product_id,lot_id,location_id,slice_id,hold_id,ledger_mark,book_milli,counted_milli,counted_by,counted_at,status)
 SELECT 1,'lab','legacy','SHORTAGE_COUNT',1,1,1,1,2,2,8,600,100000,90000,5,3,'PENDING' WHERE 0""")
probe('MIGRATION', 'existing numeric counted_by/approved_by (tests use 5 and 7) have no WMS_USER rows', 'NOTE', 'users present=%d; a mapping step is required before any FK or join on those columns' % db.execute('SELECT count(*) FROM wms_user WHERE user_id IN (5,7)').fetchone()[0])


# --- R25 how much of the delete protection the foreign keys already give when the six triggers are not installed
db = fresh(with_triggers=False)
db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'COUNTER',2,NULL,9,NULL)")
db.execute("INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,decision,reason_code,policy_version,channel,occurred_at) VALUES('g','GRANTED',9,1,'GRANT',1,1,10,'ALLOW','OK','v','OPS',2)")
d_ref = accepted(db, "DELETE FROM scope_grant WHERE grant_id=10")
d_user_ref = accepted(db, "DELETE FROM wms_user WHERE user_id=1")
db.execute("INSERT INTO scope_grant VALUES(11,2,1,1,'COUNTER',2,NULL,9,NULL)")
d_unref = accepted(db, "DELETE FROM scope_grant WHERE grant_id=11")
u_rewrite = accepted(db, "UPDATE scope_grant SET role_code='SUPERVISOR' WHERE grant_id=10")
probe('TRIGGER', 'without triggers: delete of a referenced grant / referenced user is blocked by FK; unreferenced grant and in-place role rewrite are not',
      'NOTE', 'referenced_grant=%s referenced_user=%s unreferenced_grant_deleted=%s role_rewrite_accepted=%s' % (d_ref, d_user_ref, d_unref, u_rewrite))

# --- R26 a BEFORE INSERT guard closes the REPLACE path even when recursive_triggers is off
db = fresh(recursive=False, with_triggers=False)
db.executescript("""CREATE TRIGGER grant_no_replace BEFORE INSERT ON scope_grant
 WHEN EXISTS(SELECT 1 FROM scope_grant WHERE grant_id=NEW.grant_id)
 BEGIN SELECT RAISE(ABORT,'grant exists'); END;""")
db.execute("INSERT INTO scope_grant VALUES(10,1,1,1,'SUPERVISOR',2,5,9,9)")
r = accepted(db, "INSERT OR REPLACE INTO scope_grant VALUES(10,1,1,1,'SUPERVISOR',2,NULL,9,NULL)")
probe('TRIGGER', 'BEFORE INSERT existence guard refuses REPLACE with recursive_triggers=0', 'HELD' if r is not True else 'FINDING', 'result=%s (one extra primary-key probe per insert; the six candidates do not include it)' % r)

print()
bad = [r for r in results if r[2].startswith('FINDING')]
print('probes', len(results), 'findings', len(bad), 'held', sum(r[2] == 'HELD' for r in results), 'notes', sum(r[2] == 'NOTE' for r in results))
