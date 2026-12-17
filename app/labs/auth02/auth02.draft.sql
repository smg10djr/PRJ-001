-- AUTH-02 SQLite lab candidate only. No application migration.
-- Require foreign_keys=ON and recursive_triggers=ON on every write connection.
CREATE TABLE wms_user (
 user_id INTEGER PRIMARY KEY CHECK(user_id>0),
 issuer TEXT NOT NULL CHECK(length(trim(issuer))>0),
 subject TEXT NOT NULL CHECK(length(trim(subject))>0),
 status TEXT NOT NULL CHECK(status IN ('ACTIVE','DISABLED')),
 created_at INTEGER NOT NULL CHECK(created_at>0),
 disabled_at INTEGER,
 UNIQUE(issuer,subject),
 CHECK((status='ACTIVE' AND disabled_at IS NULL) OR
       (status='DISABLED' AND disabled_at IS NOT NULL AND disabled_at>=created_at))
) STRICT;

CREATE TABLE scope_grant (
 grant_id INTEGER PRIMARY KEY CHECK(grant_id>0),
 user_id INTEGER NOT NULL REFERENCES wms_user,
 warehouse_id INTEGER NOT NULL REFERENCES warehouse,
 owner_id INTEGER NOT NULL REFERENCES party,
 role_code TEXT NOT NULL CHECK(length(trim(role_code))>0),
 valid_from INTEGER NOT NULL CHECK(valid_from>0),
 revoked_at INTEGER,
 granted_by INTEGER NOT NULL REFERENCES wms_user,
 revoked_by INTEGER REFERENCES wms_user,
 CHECK(granted_by<>user_id),
 CHECK((revoked_at IS NULL AND revoked_by IS NULL) OR
       (revoked_at IS NOT NULL AND revoked_by IS NOT NULL AND revoked_at>=valid_from)),
 UNIQUE(grant_id,user_id,warehouse_id,owner_id)
) STRICT;
CREATE UNIQUE INDEX uq_grant_open ON scope_grant(user_id,warehouse_id,owner_id,role_code)
 WHERE revoked_at IS NULL;

CREATE TABLE auth_audit (
 audit_id INTEGER PRIMARY KEY CHECK(audit_id>0),
 attempt_id TEXT NOT NULL CHECK(length(trim(attempt_id))>0),
 kind TEXT NOT NULL CHECK(kind IN ('GRANTED','REVOKED','REGISTERED','CANCELLED',
   'APPROVAL_COMMITTED','APPROVER_RECHECK','COMMAND_COMMITTED','REPLAY_ALLOWED','ACCESS','DENIED')),
 actor_id INTEGER REFERENCES wms_user,
 checked_user_id INTEGER REFERENCES wms_user,
 action_code TEXT NOT NULL CHECK(length(trim(action_code))>0),
 warehouse_id INTEGER REFERENCES warehouse,
 owner_id INTEGER REFERENCES party,
 grant_id INTEGER,
 evidence_id INTEGER REFERENCES count_evidence,
 command_id INTEGER REFERENCES command_receipt,
 decision TEXT NOT NULL CHECK(decision IN ('ALLOW','DENY')),
 reason_code TEXT NOT NULL CHECK(length(trim(reason_code))>0),
 policy_version TEXT NOT NULL CHECK(length(trim(policy_version))>0),
 channel TEXT NOT NULL CHECK(channel IN ('API','UI','AI','OPS')),
 agent_id TEXT,
 occurred_at INTEGER NOT NULL CHECK(occurred_at>0),
 FOREIGN KEY(grant_id,checked_user_id,warehouse_id,owner_id)
   REFERENCES scope_grant(grant_id,user_id,warehouse_id,owner_id),
 CHECK((warehouse_id IS NULL)=(owner_id IS NULL)),
 CHECK(grant_id IS NULL OR (checked_user_id IS NOT NULL AND warehouse_id IS NOT NULL)),
 CHECK((kind='DENIED' AND decision='DENY') OR
       (kind<>'DENIED' AND decision='ALLOW' AND actor_id IS NOT NULL AND grant_id IS NOT NULL)),
 CHECK(kind NOT IN ('REGISTERED','CANCELLED','APPROVAL_COMMITTED','APPROVER_RECHECK') OR evidence_id IS NOT NULL),
 CHECK(kind NOT IN ('COMMAND_COMMITTED','APPROVER_RECHECK','REPLAY_ALLOWED') OR command_id IS NOT NULL),
 CHECK(kind IN ('GRANTED','REVOKED','APPROVER_RECHECK','DENIED') OR actor_id=checked_user_id),
 CHECK(kind<>'APPROVER_RECHECK' OR actor_id<>checked_user_id),
 CHECK(kind<>'APPROVAL_COMMITTED' OR action_code='EVIDENCE_APPROVE'),
 CHECK(channel<>'AI' OR (agent_id IS NOT NULL AND length(trim(agent_id))>0))
) STRICT;
CREATE UNIQUE INDEX uq_approval_origin ON auth_audit(evidence_id) WHERE kind='APPROVAL_COMMITTED';
CREATE UNIQUE INDEX uq_command_origin ON auth_audit(command_id) WHERE kind='COMMAND_COMMITTED';
CREATE INDEX ix_auth_actor ON auth_audit(actor_id,occurred_at);
CREATE INDEX ix_auth_evidence ON auth_audit(evidence_id,occurred_at);

-- Lab-only protection candidates for D5. No triggers on existing business tables.
CREATE TRIGGER auth_origin_update BEFORE UPDATE ON auth_audit
 WHEN OLD.kind IN ('APPROVAL_COMMITTED','COMMAND_COMMITTED') OR NEW.kind IN ('APPROVAL_COMMITTED','COMMAND_COMMITTED')
 BEGIN SELECT RAISE(ABORT,'origin immutable'); END;
CREATE TRIGGER auth_origin_delete BEFORE DELETE ON auth_audit
 WHEN OLD.kind IN ('APPROVAL_COMMITTED','COMMAND_COMMITTED')
 BEGIN SELECT RAISE(ABORT,'origin immutable'); END;
CREATE TRIGGER grant_no_rewrite BEFORE UPDATE ON scope_grant
 WHEN OLD.revoked_at IS NOT NULL OR NEW.revoked_at IS NULL
   OR (NEW.grant_id,NEW.user_id,NEW.warehouse_id,NEW.owner_id,NEW.role_code,NEW.valid_from,NEW.granted_by)
   <> (OLD.grant_id,OLD.user_id,OLD.warehouse_id,OLD.owner_id,OLD.role_code,OLD.valid_from,OLD.granted_by)
 BEGIN SELECT RAISE(ABORT,'only revoke once'); END;
CREATE TRIGGER grant_no_delete BEFORE DELETE ON scope_grant
 BEGIN SELECT RAISE(ABORT,'retain grants'); END;
CREATE TRIGGER user_identity_fixed BEFORE UPDATE ON wms_user
 WHEN (OLD.user_id,OLD.issuer,OLD.subject,OLD.created_at)<>(NEW.user_id,NEW.issuer,NEW.subject,NEW.created_at)
 BEGIN SELECT RAISE(ABORT,'identity immutable'); END;
CREATE TRIGGER user_no_delete BEFORE DELETE ON wms_user
 BEGIN SELECT RAISE(ABORT,'retain identity'); END;
