-- Isolated integration fixture only. Not a WMS migration.
CREATE TABLE dev_task (
 task_id bigint PRIMARY KEY, priority integer NOT NULL DEFAULT 0,
 status text NOT NULL CHECK(status IN ('APPROVED','RUNNING','BLOCKED','WAIT_MERGE')),
 lease_owner text, lease_until timestamptz, lease_epoch bigint NOT NULL DEFAULT 0,
 lock_version bigint NOT NULL DEFAULT 0,
 CHECK ((status='RUNNING' AND lease_owner IS NOT NULL AND lease_until IS NOT NULL)
     OR (status<>'RUNNING' AND lease_owner IS NULL AND lease_until IS NULL))
);
CREATE INDEX ready ON dev_task(priority DESC,task_id) WHERE status='APPROVED';
CREATE INDEX expired ON dev_task(lease_until,task_id) WHERE status='RUNNING';
CREATE TABLE task_approval (
 approval_id bigint PRIMARY KEY, task_id bigint NOT NULL REFERENCES dev_task,
 status text NOT NULL, expires_at timestamptz, revoked_at timestamptz
);
CREATE UNIQUE INDEX one_active ON task_approval(task_id) WHERE status='ACTIVE';
CREATE TABLE dev_run (
 run_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 approval_id bigint NOT NULL REFERENCES task_approval, attempt_no integer NOT NULL,
 status text NOT NULL CHECK(status IN ('RUNNING','PASSED','ABORTED')),
 started_at timestamptz NOT NULL DEFAULT clock_timestamp(), finished_at timestamptz,
 UNIQUE(approval_id,attempt_no)
);
CREATE UNIQUE INDEX one_running ON dev_run(approval_id) WHERE status='RUNNING';
