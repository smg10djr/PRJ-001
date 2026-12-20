import os
import time
import unittest
import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from pathlib import Path
from threading import Barrier

import psycopg
from lease import Leases, LostLease


class LeaseTests(unittest.TestCase):
    def db(self):
        return psycopg.connect(os.environ["AUTO_TEST_DSN"], connect_timeout=4,
                               options=f"-c search_path={self.schema} -c statement_timeout=4000")

    def sql(self, query, *args):
        with self.db() as db:
            result = db.execute(query, args)
            if result.description:
                return result.fetchall()

    def setUp(self):
        self.schema = "auto_test_" + uuid.uuid4().hex
        with self.db() as db:
            db.execute(f"CREATE SCHEMA {self.schema}")
            db.execute(Path(__file__).with_name("enum_types.sql").read_text(encoding="utf-8"))
            db.execute(Path(__file__).with_name("fixture.sql").read_text(encoding="utf-8"))
        self.addCleanup(self.sql, f"DROP SCHEMA {self.schema} CASCADE")
        self.add(1)
        self.q = Leases(self.db)

    def add(self, n, priority=0):
        self.sql("INSERT INTO dev_task(task_id,status,priority) VALUES(%s,'APPROVED',%s)",n,priority)
        self.sql("INSERT INTO task_approval(approval_id,task_id,status) VALUES(%s,%s,'ACTIVE')",n+10,n)

    def expire(self):
        self.sql("UPDATE dev_task SET lease_until=clock_timestamp()-interval '1 second'")

    def test_native_status_columns(self):
        actual = self.sql("""SELECT table_name,udt_name FROM information_schema.columns
            WHERE table_schema=%s AND column_name='status' AND udt_schema=table_schema""",
            self.schema)
        self.assertEqual(dict(actual), dict(dev_task='dev_task_status',
                         task_approval='task_approval_status',dev_run='dev_run_status'))

    def test_all_enum_domains(self):
        types = self.sql("""SELECT t.typname FROM pg_type t JOIN pg_namespace n
            ON n.oid=t.typnamespace WHERE n.nspname=%s AND t.typtype='e'""", self.schema)
        self.assertEqual(len(types), 16)
        for name, in types:
            with self.subTest(domain=name):
                query = psycopg.sql.SQL("SELECT 'NOT_REGISTERED'::{}").format(
                    psycopg.sql.Identifier(name))
                with self.assertRaises(psycopg.errors.InvalidTextRepresentation):
                    self.sql(query)

    def test_wrong_domain_labels(self):
        self.q.claim("A")
        for table, label in [('dev_task','PASSED'),('task_approval','APPROVED'),
                             ('dev_run','WAIT_MERGE'),('dev_task','running')]:
            with self.subTest(table=table, label=label):
                with self.assertRaises(psycopg.errors.InvalidTextRepresentation):
                    self.sql(f"UPDATE {table} SET status=%s",label)

    def test_distinct_types_even_for_same_label(self):
        with self.assertRaises(psycopg.errors.UndefinedFunction):
            self.sql("SELECT 'RUNNING'::dev_task_status='RUNNING'::dev_run_status")

    def test_non_enum_constraints(self):
        with self.assertRaises(psycopg.errors.CheckViolation):
            self.sql("UPDATE dev_task SET status='RUNNING'")
        with self.assertRaises(psycopg.errors.UniqueViolation):
            self.sql("INSERT INTO task_approval(approval_id,task_id,status) VALUES(12,1,'ACTIVE')")

    def test_skip_locked_priority(self):
        self.add(2, 5)
        self.add(3)
        with self.db() as db:
            db.execute("SELECT 1 FROM dev_task WHERE task_id=2 FOR UPDATE")
            self.assertEqual(self.q.claim("B").task, 1)
        self.assertEqual(self.q.claim("A").task, 2)

    def test_eight_workers(self):
        barrier = Barrier(8)
        def start(n):
            barrier.wait(timeout=5)
            return self.q.claim(str(n))
        with ThreadPoolExecutor(8) as pool:
            self.assertEqual(sum(bool(t) for t in pool.map(start,range(8))),1)
        self.assertEqual(self.sql("SELECT count(*) FROM dev_run"),[(1,)])

    def test_rollback(self):
        self.sql("ALTER TABLE dev_run ADD CHECK (attempt_no<1)")
        with self.assertRaises(psycopg.errors.CheckViolation):
            self.q.claim("A")
        self.assertEqual(self.sql("SELECT status,lease_epoch FROM dev_task"),[("APPROVED",0)])

    def test_fence(self):
        t = self.q.claim("A")
        for bad in (replace(t,owner="B"),replace(t,epoch=0),replace(t,approval=77),replace(t,run=99)):
            for fn in (self.q.heartbeat,self.q.finish_verified):
                with self.assertRaises(LostLease):
                    fn(bad)
        self.q.finish_verified(t)
        with self.assertRaises(LostLease):
            self.q.finish_verified(t)
        self.assertEqual(self.sql("SELECT status,lease_owner,lease_until FROM dev_task"),
                         [("WAIT_MERGE",None,None)])

    def test_revoke(self):
        t = self.q.claim("A")
        self.sql("UPDATE task_approval SET status='REVOKED'")
        for fn in (self.q.heartbeat,self.q.finish_verified):
            with self.assertRaises(LostLease):
                fn(t)

    def test_invalid_approval(self):
        self.sql("UPDATE task_approval SET expires_at=clock_timestamp()")
        self.assertIsNone(self.q.claim("A"))

    def test_expire_and_reclaim(self):
        a = self.q.claim("same")
        self.assertIsNone(self.q.quarantine_one())
        self.expire()
        with self.assertRaises(LostLease):
            self.q.heartbeat(a)
        self.assertEqual(self.q.quarantine_one(),a.run)
        self.assertIsNone(self.q.quarantine_one())
        self.assertIsNone(self.q.claim("same"))
        # Only the fixture simulates an authorized recovery after reconciliation.
        self.sql("UPDATE dev_task SET status='APPROVED' WHERE status='BLOCKED'")
        b = self.q.claim("same")
        self.assertEqual(b.epoch,a.epoch+1)
        with self.assertRaises(LostLease):
            self.q.finish_verified(a)
        self.q.finish_verified(b)
        self.assertEqual(self.sql("SELECT attempt_no,status FROM dev_run ORDER BY attempt_no"),
                         [(1,"ABORTED"),(2,"PASSED")])

    def test_background_renewal(self):
        q = Leases(self.db,ttl=1,interval=0.1)
        t = q.claim("A")
        def work(stop):
            self.sql("SELECT 1 FROM dev_task FOR UPDATE NOWAIT")
            self.assertFalse(stop.wait(1.3))
            self.assertIsNone(q.quarantine_one())
            return True
        q.run_verified(t,work)
        self.assertGreater(self.sql("SELECT lock_version FROM dev_task")[0][0],3)

    def test_loss_signals_stop(self):
        q = Leases(self.db,ttl=1,interval=0.1)
        def work(stop):
            self.expire()
            self.assertTrue(stop.wait(3))
            return True
        with self.assertRaises(LostLease):
            q.run_verified(q.claim("A"),work)
        self.assertEqual(self.sql("SELECT status FROM dev_run"),[("RUNNING",)])

    def test_wait_past_expiry(self):
        q = Leases(self.db,ttl=0.6,interval=0.1)
        t = q.claim("A")
        with ThreadPoolExecutor(1) as pool:
            with self.db() as db:
                db.execute("SELECT 1 FROM dev_task FOR UPDATE")
                f = pool.submit(q.finish_verified,t)
                time.sleep(0.8)
            with self.assertRaises(LostLease):
                f.result()

    def test_unverified(self):
        with self.assertRaises(ValueError):
            self.q.run_verified(self.q.claim("A"),lambda stop:False)
        self.assertEqual(self.sql("SELECT status FROM dev_task"),[("RUNNING",)])


if __name__ == "__main__":
    unittest.main(verbosity=2)
