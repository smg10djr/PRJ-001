"""AUTH-02 isolated design experiment. Run with python3, no WMS connection."""
import sqlite3
from pathlib import Path
from itertools import count

root = Path(__file__).resolve().parent
db = sqlite3.connect(':memory:', isolation_level=None)
db.row_factory = sqlite3.Row
q = db.execute
db.executescript("PRAGMA foreign_keys=ON; PRAGMA recursive_triggers=ON;")
for name in "01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007 15_count_evidence".split():
    db.executescript((root / '../../prj001/db' / (name+'.sql')).read_text(encoding='utf8'))
def one(sql, *args):
    return q(sql,args).fetchone()[0]
def tables():
    return one("SELECT count(*) FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'")
before = tables()
db.executescript((root/'auth02.draft.sql').read_text(encoding='utf8'))
ids = count(1)
def check(name, got, expected):
    if got != expected:
        raise AssertionError((name, got, expected))
    print('T%02d'%next(ids),name,got)
def reject(name, sql):
    try:
        q(sql)
    except sqlite3.IntegrityError:
        check(name,'rejected','rejected')
        return
    raise AssertionError(name)
check('added tables',tables()-before,3)
check('FK and recursive triggers',(one('PRAGMA foreign_keys'),one('PRAGMA recursive_triggers')),(1,1))
# U9 is the lab-only provisioning operator. U1 counts and executes, U2 approves.
for uid in (1,2,3,9):
    q("INSERT INTO wms_user VALUES(?,'lab',?,'ACTIVE',1,NULL)",(uid,str(uid)))
reject('duplicate subject',"INSERT INTO wms_user VALUES(5,'lab','1','ACTIVE',1,NULL)")
reject('self grant',"INSERT INTO scope_grant VALUES(98,1,1,1,'COUNTER',2,NULL,1,NULL)")
seq=count(1)
def audit(kind,actor,gid,action,ev=None,cmd=None,reason='OK',attempt=None):
    subject=one("SELECT user_id FROM scope_grant WHERE grant_id=?",gid) if gid else actor
    q("""INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,
      warehouse_id,owner_id,grant_id,evidence_id,command_id,decision,reason_code,
      policy_version,channel,occurred_at) VALUES(?,?,?,?,?,1,1,?,?,?,?,?,'lab-v1',?,?)""",
      (attempt or 'A'+str(next(seq)),kind,actor,subject,action,gid,ev,cmd,
       'DENY' if kind=='DENIED' else 'ALLOW',reason,'OPS' if actor==9 else 'API',now))
def give(gid,uid,role):
    q("INSERT INTO scope_grant VALUES(?,?,1,1,?,?,NULL,9,NULL)",(gid,uid,role,now))
    audit('GRANTED',9,gid,'GRANT')
def grant(uid,role,w=1,o=1):
    row=q("""SELECT grant_id FROM scope_grant JOIN wms_user USING(user_id)
     WHERE user_id=? AND warehouse_id=? AND owner_id=? AND role_code=? AND status='ACTIVE'
       AND valid_from<=? AND revoked_at IS NULL""",(uid,w,o,role,now)).fetchone()
    return row[0] if row else None
now=2
q('BEGIN')
for row in [(11,1,'COUNTER'),(12,1,'COUNT_EXECUTOR'),(13,2,'SUPERVISOR'),
            (14,2,'COUNT_EXECUTOR'),(15,1,'SUPERVISOR'),(16,3,'CANCELLER'),(17,3,'COUNT_EXECUTOR')]:
    give(*row)
q('COMMIT')
reject('duplicate grant',"INSERT INTO scope_grant VALUES(99,1,1,1,'COUNTER',2,NULL,9,NULL)")
check('other owner',grant(1,'COUNTER',1,2),None)
reject('cross scope audit',"UPDATE auth_audit SET owner_id=2 WHERE grant_id=11")
def command(cid,key,body):
    q("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES(?,'WMS',?,?,?)",(cid,key,body,'OK'))
def event(eid,cid,kind,delta=None):
    q("""INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,
         effective_date,hold_id,hold_qty_delta) VALUES(?,?,?,?,?,'2026-12-15',?,?)""",
      (eid,cid,'E'+str(eid),'fixture',kind,8 if delta else None,delta))
# Historical opening fixture for slice 2. No prior AUTH origin is fabricated.
command(600,'OPEN','seed')
event(600,600,'ADJUST_IN')
q("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES(600,1,2,100)")
q("UPDATE stock_slice SET on_hand_qty=100 WHERE slice_id=2")
q("INSERT INTO stock_hold(hold_id,slice_id,hold_qty,hold_reason) VALUES(8,2,10,'PICK_SHORTAGE')")
event(601,600,'HOLD',10)
def register(ev):
    gid=grant(1,'COUNTER')
    if not gid: raise ValueError('denied')
    q('BEGIN')
    q("""INSERT INTO count_evidence(evidence_id,issuer,source_ref,purpose_code,
     warehouse_id,owner_id,product_id,lot_id,location_id,slice_id,hold_id,ledger_mark,
     book_milli,counted_milli,counted_by,counted_at,status)
     VALUES(?,'lab',?,'SHORTAGE_COUNT',1,1,1,1,2,2,8,600,100000,90000,1,?,'PENDING')""",
     (ev,'R'+str(ev),now))
    audit('REGISTERED',1,gid,'EVIDENCE_REGISTER',ev)
    q('COMMIT')
def approve(ev,actor):
    q('BEGIN IMMEDIATE')
    gid=grant(actor,'SUPERVISOR')
    if gid and q("""UPDATE count_evidence SET status='APPROVED',approved_by=?,approved_at=?,
        approved_loss_milli=book_milli-counted_milli WHERE evidence_id=? AND counted_by<>?
        AND status='PENDING' AND warehouse_id=1 AND owner_id=1""",(actor,now,ev,actor)).rowcount==1:
        audit('APPROVAL_COMMITTED',actor,gid,'EVIDENCE_APPROVE',ev)
        q('COMMIT')
        return True
    q('ROLLBACK')
    audit('DENIED',actor,gid,'EVIDENCE_APPROVE',ev,reason='APPROVAL_DENIED')
    return False
def run(ev,actor,fault=False,body=None):
    body=body or 'fixture-'+str(ev)
    q('BEGIN IMMEDIATE')
    gid=grant(actor,'COUNT_EXECUTOR')
    attempt='R'+str(next(seq))
    def deny(reason):
        q('ROLLBACK')
        audit('DENIED',actor,gid,'SHORTAGE_COUNT',ev,reason=reason,attempt=attempt)
        return reason
    if not gid: return deny('NO_GRANT')
    prior=q("SELECT * FROM command_receipt WHERE source_system='WMS' AND request_key='K701'").fetchone()
    if prior:
        who=q("SELECT actor_id FROM auth_audit WHERE kind='COMMAND_COMMITTED' AND command_id=?",(prior['command_id'],)).fetchone()
        if not who or who[0]!=actor: return deny('NOT_ORIGIN')
        if prior['payload_hash']!=body: return deny('CONFLICT')
        audit('REPLAY_ALLOWED',actor,gid,'SHORTAGE_COUNT',ev,701,attempt=attempt)
        q('COMMIT')
        return prior['result_data']
    row=q("""SELECT e.approved_by,e.counted_by,a.grant_id FROM count_evidence e JOIN auth_audit a
        ON a.evidence_id=e.evidence_id AND a.kind='APPROVAL_COMMITTED' AND a.actor_id=e.approved_by
        AND a.warehouse_id=e.warehouse_id AND a.owner_id=e.owner_id
        WHERE e.evidence_id=? AND e.status='APPROVED' AND e.warehouse_id=1 AND e.owner_id=1
        AND e.purpose_code='SHORTAGE_COUNT' AND e.slice_id=2 AND e.hold_id=8
        AND e.approved_loss_milli=10000 AND e.counted_milli=90000
        AND e.ledger_mark=(SELECT max(event_id) FROM stock_ledger WHERE slice_id=2)""",(ev,)).fetchone()
    if not row: return deny('INVALID')
    mgr,counter,origin=row
    if mgr in (actor,counter): return deny('SEPARATION')
    if grant(mgr,'SUPERVISOR')!=origin: return deny('OLD_GRANT')
    command(701,'K701',body)
    audit('APPROVER_RECHECK',actor,origin,'EVIDENCE_APPROVE',ev,701,attempt=attempt)
    event(710,701,'SHORTAGE_COUNT')
    if q("""UPDATE count_evidence SET status='CONSUMED',consumed_at=?,consumed_event_id=710
          WHERE evidence_id=? AND status='APPROVED'""",(now,ev)).rowcount!=1: return deny('USED')
    event(711,701,'RELEASE_HOLD',-10)
    if q("""UPDATE stock_hold SET released_at=(SELECT posted_at FROM work_event WHERE event_id=711)
         WHERE hold_id=8 AND released_at IS NULL AND hold_qty=10""").rowcount!=1: return deny('HOLD')
    event(712,701,'ADJUST_OUT')
    q("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES(712,1,2,-10)")
    if q("UPDATE stock_slice SET on_hand_qty=90 WHERE slice_id=2 AND on_hand_qty=100").rowcount!=1: return deny('BOOK')
    audit('COMMAND_COMMITTED',actor,gid,'SHORTAGE_COUNT',ev,701,attempt=attempt)
    if fault: return deny('FAULT')
    q('COMMIT')
    return 'OK'
def snapshot():
    return tuple(one(sql) for sql in [
      "SELECT on_hand_qty FROM stock_slice WHERE slice_id=2",
      "SELECT sum(on_hand_delta) FROM stock_ledger WHERE slice_id=2",
      "SELECT count(*) FROM stock_hold WHERE hold_id=8 AND released_at IS NULL",
      "SELECT count(*) FROM command_receipt WHERE command_id=701",
      "SELECT count(*) FROM work_event WHERE command_id=701",
      "SELECT count(*) FROM auth_audit WHERE command_id=701 AND kind='COMMAND_COMMITTED'",
      "SELECT count(*) FROM count_evidence WHERE status='CONSUMED'"])
now=3
register(501)
now=4
check('self approval with role',approve(501,1),False)
check('independent approval',approve(501,2),True)
check('approver executes with role',run(501,2),'SEPARATION')
now=5
q('BEGIN')
q("UPDATE scope_grant SET revoked_at=5,revoked_by=9 WHERE grant_id=13 AND revoked_at IS NULL")
audit('REVOKED',9,13,'REVOKE',reason='TRANSFER')
q('COMMIT')
check('revoked',run(501,1),'OLD_GRANT')
reject('reopen',"UPDATE scope_grant SET revoked_at=NULL,revoked_by=NULL WHERE grant_id=13")
now=6
q('BEGIN')
give(23,2,'SUPERVISOR')
q('COMMIT')
check('current approval grant',grant(2,'SUPERVISOR'),23)
check('old evidence after regrant',run(501,1),'OLD_GRANT')
check('no writes to stock',snapshot(),(100,100,1,0,0,0,0))
now=7
q('BEGIN')
cancel=grant(3,'CANCELLER')
if not cancel: raise ValueError('denied')
check('cancel',q("UPDATE count_evidence SET status='CANCELLED' WHERE evidence_id=501 AND status='APPROVED'").rowcount,1)
audit('CANCELLED',3,cancel,'EVIDENCE_CANCEL',501,reason='REOBSERVE')
q('COMMIT')
now=8
register(502)
now=9
check('new approval',approve(502,2),True)
now=10
check('rollback request',run(502,1,True),'FAULT')
check('rollback facts',snapshot(),(100,100,1,0,0,0,0))
check('evidence restored',one("SELECT status FROM count_evidence WHERE evidence_id=502"),'APPROVED')
now=11
check('counter also executes',run(502,1),'OK')
check('parent event',one('SELECT consumed_event_id FROM count_evidence WHERE evidence_id=502'),710)
now=12
check('replay',run(502,1),'OK')
check('other actor',run(502,3),'NOT_ORIGIN')
check('different body',run(502,1,body='changed'),'CONFLICT')
reject('overwrite approval',"UPDATE auth_audit SET grant_id=23 WHERE kind='APPROVAL_COMMITTED' AND evidence_id=501")
reject('delete command origin',"DELETE FROM auth_audit WHERE kind='COMMAND_COMMITTED'")
reject('replace origin',"INSERT OR REPLACE INTO auth_audit SELECT * FROM auth_audit WHERE kind='COMMAND_COMMITTED'")
reject('duplicate command origin',"INSERT INTO auth_audit SELECT 1000,attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,evidence_id,command_id,decision,reason_code,policy_version,channel,agent_id,occurred_at FROM auth_audit WHERE kind='COMMAND_COMMITTED'")
# Separate branch, test authorization only. No MISSING stock posting.
q("SAVEPOINT missing")
q("INSERT INTO outbound_order VALUES(31,1,1,2,'X','WMS',1,'OPEN')")
q("INSERT INTO outbound_line VALUES(31,1,32,1,1,1,5,0,0)")
q("INSERT INTO stock_commitment VALUES(33,32,1,1,1,3,'PICKED',5)")
q("INSERT INTO outbound_check VALUES(34,33,0,5,'ACTIVE')")
command(800,'STAGE','seed')
event(800,800,'PICK')
q("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES(800,1,3,5)")
q("UPDATE stock_slice SET on_hand_qty=5,allocated_qty=5 WHERE slice_id=3")
q("""INSERT INTO count_evidence(evidence_id,issuer,source_ref,purpose_code,
 warehouse_id,owner_id,product_id,lot_id,location_id,slice_id,outbound_line_id,commitment_id,
 check_id,ledger_mark,book_milli,counted_milli,counted_by,counted_at,status,
 approved_by,approved_at,approved_loss_milli)
 VALUES(503,'lab','R503','MISSING',1,1,1,1,3,3,32,33,34,800,5000,0,1,12,'APPROVED',2,12,5000)""")
audit('APPROVAL_COMMITTED',2,23,'EVIDENCE_APPROVE',503)
def missing_allowed(actor,ev):
    row=q("""SELECT e.approved_by,e.counted_by,a.grant_id FROM count_evidence e JOIN auth_audit a
       ON a.evidence_id=e.evidence_id AND a.kind='APPROVAL_COMMITTED' AND a.actor_id=e.approved_by
       AND a.warehouse_id=e.warehouse_id AND a.owner_id=e.owner_id
       WHERE e.evidence_id=? AND e.status='APPROVED' AND e.purpose_code='MISSING'
       AND e.warehouse_id=1 AND e.owner_id=1 AND e.check_id=34""",(ev,)).fetchone()
    return bool(row and grant(actor,'LOSS_EXECUTOR') and row[0] not in (row[1],actor)
                and grant(row[0],'SUPERVISOR')==row[2])
check('count role alone cannot dispose',missing_allowed(1,503),False)
give(24,1,'LOSS_EXECUTOR')
give(25,2,'LOSS_EXECUTOR')
check('missing approver cannot execute',missing_allowed(2,503),False)
check('missing valid grant',missing_allowed(1,503),True)
check('missing purpose mismatch or used',missing_allowed(1,502),False)
q("UPDATE scope_grant SET revoked_at=13,revoked_by=9 WHERE grant_id=23")
now=14
give(26,2,'SUPERVISOR')
check('missing old approval after regrant',missing_allowed(1,503),False)
q('ROLLBACK TO missing')
q('RELEASE missing')
reject('identity reassignment',"UPDATE wms_user SET subject='new' WHERE user_id=2")
reject('delete original grant',"DELETE FROM scope_grant WHERE grant_id=13")
q("UPDATE wms_user SET status='DISABLED',disabled_at=13 WHERE user_id=1")
now=13
check('disabled replay',run(502,1),'NO_GRANT')
check('final facts',snapshot(),(90,90,0,1,3,1,1))
check('origins',[tuple(r) for r in q("SELECT evidence_id,grant_id FROM auth_audit WHERE kind='APPROVAL_COMMITTED' ORDER BY evidence_id")],[(501,13),(502,23)])
check('restriction errors',one("SELECT count(*) FROM v_restriction_errors"),0)
check('foreign keys',q('PRAGMA foreign_key_check').fetchall(),[])
check('integrity',one('PRAGMA integrity_check'),'ok')
print('SQLite',sqlite3.sqlite_version,'tables',before,tables())
print('audit', [tuple(r) for r in q('SELECT kind,count(*) FROM auth_audit GROUP BY kind ORDER BY kind')])
