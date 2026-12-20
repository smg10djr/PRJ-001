"""AUTO-03A PostgreSQL lease component. Supply a factory of fresh psycopg3 connections."""
from dataclasses import dataclass
from datetime import timedelta
from threading import Event, Thread


class LostLease(RuntimeError):
    pass


@dataclass(frozen=True)
class Claim:
    task: int
    approval: int
    run: int
    owner: str
    epoch: int


VALID = """a.status='ACTIVE' AND a.revoked_at IS NULL
           AND (a.expires_at IS NULL OR a.expires_at > clock_timestamp())"""


class Leases:
    def __init__(self, connect, ttl=300, interval=60):
        if not 0 < interval < ttl:
            raise ValueError("require 0 < heartbeat interval < ttl")
        self.connect = connect
        self.ttl = timedelta(seconds=ttl)
        self.interval = interval

    def claim(self, owner):
        if not owner.strip():
            raise ValueError("empty owner")
        with self.connect() as db, db.transaction():
            row = db.execute(f"""
                SELECT t.task_id,a.approval_id FROM dev_task t
                JOIN task_approval a ON a.task_id=t.task_id
                WHERE t.status='APPROVED' AND {VALID}
                ORDER BY t.priority DESC,t.task_id LIMIT 1
                FOR UPDATE OF t SKIP LOCKED
            """).fetchone()
            if not row:
                return None
            task, approval = row
            # Task first, approval second. Recheck after acquiring the locks.
            if not db.execute(f"""SELECT 1 FROM task_approval a
                WHERE approval_id=%s AND task_id=%s AND {VALID}
                FOR UPDATE SKIP LOCKED""", (approval, task)).fetchone():
                return None
            epoch, = db.execute("""UPDATE dev_task SET status='RUNNING',
                lease_owner=%s, lease_until=clock_timestamp()+%s,
                lease_epoch=lease_epoch+1,lock_version=lock_version+1
                WHERE task_id=%s RETURNING lease_epoch""", (owner,self.ttl,task)).fetchone()
            run, = db.execute("""INSERT INTO dev_run(approval_id,attempt_no,status)
                SELECT %s,coalesce(max(attempt_no),0)+1,'RUNNING'
                FROM dev_run WHERE approval_id=%s RETURNING run_id""",
                (approval,approval)).fetchone()
            return Claim(task,approval,run,owner,epoch)

    def _write(self, token, finish=False):
        with self.connect() as db, db.transaction():
            db.execute("SET LOCAL lock_timeout='2s'")
            # Lock before checking wall-clock expiry, even if this transaction waited.
            db.execute("SELECT 1 FROM dev_task WHERE task_id=%s FOR UPDATE",(token.task,))
            db.execute("SELECT 1 FROM task_approval WHERE approval_id=%s FOR UPDATE",
                       (token.approval,))
            db.execute("SELECT 1 FROM dev_run WHERE run_id=%s FOR UPDATE",(token.run,))
            action = ("status='WAIT_MERGE',lease_owner=NULL,lease_until=NULL" if finish
                      else "lease_until=clock_timestamp()+%s")
            args = (() if finish else (self.ttl,)) + (
                token.task,token.owner,token.epoch,token.approval,token.run)
            updated = db.execute(f"""UPDATE dev_task t SET {action},lock_version=lock_version+1
                FROM task_approval a JOIN dev_run r USING(approval_id)
                WHERE t.task_id=%s AND t.status='RUNNING' AND t.lease_owner=%s
                  AND t.lease_epoch=%s AND t.lease_until > clock_timestamp()
                  AND a.task_id=t.task_id AND a.approval_id=%s AND {VALID}
                  AND r.run_id=%s AND r.status='RUNNING'""",args)
            if updated.rowcount != 1:
                raise LostLease(token)
            if finish:
                db.execute("""UPDATE dev_run SET status='PASSED',finished_at=clock_timestamp()
                              WHERE run_id=%s""",(token.run,))

    def heartbeat(self, token):
        self._write(token)

    def finish_verified(self, token):
        """Trusted caller must have verified SHA, CI and review. Never merges a PR."""
        self._write(token, finish=True)

    def run_verified(self, token, work):
        """work(stop_event) returns True only after independent checks. No DB lock while working."""
        stop = Event()
        errors = []

        def renew():
            while not stop.wait(self.interval):
                try:
                    self.heartbeat(token)
                except Exception as exc:
                    errors.append(exc)
                    stop.set()
                    return

        self.heartbeat(token)
        thread = Thread(target=renew, daemon=True)
        thread.start()
        try:
            verified = work(stop)
        finally:
            stop.set()
            thread.join()
        if errors:
            raise LostLease(token) from errors[0]
        if verified is not True:
            raise ValueError("verification missing")
        self.finish_verified(token)

    def quarantine_one(self):
        """Only quarantine. The recovery manager must reconcile external effects before reapproval."""
        with self.connect() as db, db.transaction():
            row = db.execute("""SELECT task_id FROM dev_task
                WHERE status='RUNNING' AND lease_until <= statement_timestamp()
                ORDER BY lease_until,task_id LIMIT 1 FOR UPDATE SKIP LOCKED""").fetchone()
            if not row:
                return None
            closed = db.execute("""UPDATE dev_run r SET status='ABORTED',
                finished_at=clock_timestamp() FROM task_approval a
                WHERE a.task_id=%s AND r.approval_id=a.approval_id
                  AND r.status='RUNNING' RETURNING r.run_id""",row)
            if closed.rowcount != 1:
                raise RuntimeError("ambiguous active run")
            db.execute("""UPDATE dev_task SET status='BLOCKED',lease_owner=NULL,
                 lease_until=NULL,lock_version=lock_version+1 WHERE task_id=%s""",row)
            return closed.fetchone()[0]
