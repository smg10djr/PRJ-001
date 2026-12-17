-- PRJ-001 AUTH-04 draft | ADR-DEV-013 D1~D5, ADR-DEV-014 D6~D15 | SQLite >=3.37 STRICT.
-- Loaded right after 15_count_evidence.sql. No trigger (D10, ADR-DEV-004). Approved by ADR-DEV-014 D6-D15.
-- Load right after 15_count_evidence.sql: count_evidence.approved_grant_id references scope_grant and
-- auth_audit references count_evidence, so the two files are always loaded together.
-- *_at = integer UTC milliseconds. Rules the DDL cannot enforce (role map D2, current validity, D4 separation,
-- bootstrap identity check, write-path restriction) live in the WMS services and are tested there.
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
 user_id INTEGER NOT NULL REFERENCES wms_user(user_id),
 warehouse_id INTEGER NOT NULL REFERENCES warehouse(warehouse_id),
 owner_id INTEGER NOT NULL REFERENCES party(party_id),
 role_code TEXT NOT NULL CHECK(length(role_code) BETWEEN 1 AND 40 AND role_code NOT GLOB '*[^A-Z_]*'),
 valid_from INTEGER NOT NULL CHECK(valid_from>0),
 granted_by INTEGER NOT NULL REFERENCES wms_user(user_id),
 revoked_at INTEGER,
 revoked_by INTEGER REFERENCES wms_user(user_id),
 CHECK(granted_by<>user_id),
 CHECK((revoked_at IS NULL AND revoked_by IS NULL) OR
       (revoked_at IS NOT NULL AND revoked_by IS NOT NULL AND revoked_at>=valid_from)),
 UNIQUE(grant_id,user_id,warehouse_id,owner_id)
) STRICT;
CREATE UNIQUE INDEX uq_grant_open ON scope_grant(user_id,warehouse_id,owner_id,role_code) WHERE revoked_at IS NULL;

CREATE TABLE auth_audit (
 audit_id INTEGER PRIMARY KEY CHECK(audit_id>0),
 attempt_id TEXT NOT NULL CHECK(length(trim(attempt_id))>0),
 kind TEXT NOT NULL CHECK(kind IN ('BOOTSTRAP','USER_CREATED','USER_DISABLED','USER_ENABLED','GRANTED','REVOKED',
   'REGISTERED','CANCELLED','APPROVAL_COMMITTED','APPROVER_RECHECK','COMMAND_COMMITTED','REPLAY_ALLOWED','DENIED')),
 actor_id INTEGER REFERENCES wms_user(user_id),
 checked_user_id INTEGER REFERENCES wms_user(user_id),
 action_code TEXT NOT NULL CHECK(length(trim(action_code))>0),
 warehouse_id INTEGER REFERENCES warehouse(warehouse_id),
 owner_id INTEGER REFERENCES party(party_id),
 grant_id INTEGER,
 evidence_id INTEGER REFERENCES count_evidence(evidence_id),
 command_id INTEGER REFERENCES command_receipt(command_id),
 doc_request_id INTEGER REFERENCES be_doc_request(request_id),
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
 CHECK((kind='DENIED')=(decision='DENY')),
 CHECK(kind='DENIED' OR actor_id IS NOT NULL),
 -- D6: rows that prove a business permission carry the grant actually used
 CHECK(kind NOT IN ('GRANTED','REVOKED','REGISTERED','CANCELLED','APPROVAL_COMMITTED','APPROVER_RECHECK',
   'COMMAND_COMMITTED','REPLAY_ALLOWED') OR grant_id IS NOT NULL),
 -- D11/D15: account rows name the target account only
 CHECK(kind NOT IN ('BOOTSTRAP','USER_CREATED','USER_DISABLED','USER_ENABLED') OR
   (checked_user_id IS NOT NULL AND grant_id IS NULL AND evidence_id IS NULL AND command_id IS NULL AND doc_request_id IS NULL)),
 -- no self administration
 CHECK(kind NOT IN ('BOOTSTRAP','USER_CREATED','USER_DISABLED','USER_ENABLED','GRANTED','REVOKED') OR actor_id<>checked_user_id),
 CHECK(kind NOT IN ('REGISTERED','CANCELLED','APPROVAL_COMMITTED','APPROVER_RECHECK') OR evidence_id IS NOT NULL),
 -- D7: a success or replay proves exactly one request, either a stock command or a document request
 CHECK(kind NOT IN ('COMMAND_COMMITTED','REPLAY_ALLOWED') OR (command_id IS NOT NULL)+(doc_request_id IS NOT NULL)=1),
 CHECK(doc_request_id IS NULL OR kind IN ('COMMAND_COMMITTED','REPLAY_ALLOWED','DENIED')),
 CHECK(kind<>'APPROVER_RECHECK' OR (command_id IS NOT NULL AND actor_id<>checked_user_id)),
 CHECK(kind NOT IN ('REGISTERED','CANCELLED','APPROVAL_COMMITTED','COMMAND_COMMITTED','REPLAY_ALLOWED') OR actor_id=checked_user_id),
 CHECK(kind<>'APPROVAL_COMMITTED' OR action_code='EVIDENCE_APPROVE'),
 CHECK(channel<>'AI' OR (agent_id IS NOT NULL AND length(trim(agent_id))>0))
) STRICT;
CREATE UNIQUE INDEX uq_approval_origin ON auth_audit(evidence_id) WHERE kind='APPROVAL_COMMITTED';
CREATE UNIQUE INDEX uq_command_origin ON auth_audit(command_id) WHERE kind='COMMAND_COMMITTED' AND command_id IS NOT NULL;
CREATE UNIQUE INDEX uq_doc_origin ON auth_audit(doc_request_id) WHERE kind='COMMAND_COMMITTED' AND doc_request_id IS NOT NULL;
CREATE UNIQUE INDEX uq_bootstrap ON auth_audit(kind) WHERE kind='BOOTSTRAP';
CREATE INDEX ix_auth_actor ON auth_audit(actor_id,occurred_at);
CREATE INDEX ix_auth_evidence ON auth_audit(evidence_id,occurred_at);

-- D10 change detection. Must be empty after every service call and after a backup restore.
CREATE VIEW v_auth_errors AS
 SELECT 'OPEN_GRANT_OF_DISABLED_USER' AS error, g.grant_id AS ref FROM scope_grant g
   JOIN wms_user u ON u.user_id=g.user_id WHERE u.status='DISABLED' AND g.revoked_at IS NULL
 UNION ALL SELECT 'GRANT_WITHOUT_AUDIT', g.grant_id FROM scope_grant g
   WHERE NOT EXISTS (SELECT 1 FROM auth_audit a WHERE a.kind='GRANTED' AND a.grant_id=g.grant_id
     AND a.actor_id=g.granted_by AND a.checked_user_id=g.user_id)
 UNION ALL SELECT 'REVOKE_WITHOUT_AUDIT', g.grant_id FROM scope_grant g
   WHERE g.revoked_at IS NOT NULL AND NOT EXISTS (SELECT 1 FROM auth_audit a WHERE a.kind='REVOKED'
     AND a.grant_id=g.grant_id AND a.actor_id=g.revoked_by)
 UNION ALL SELECT 'APPROVAL_WITHOUT_ORIGIN', e.evidence_id FROM count_evidence e
   WHERE e.approved_grant_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM auth_audit a WHERE a.kind='APPROVAL_COMMITTED'
     AND a.evidence_id=e.evidence_id AND a.grant_id=e.approved_grant_id AND a.actor_id=e.approved_by)
 UNION ALL SELECT 'ORIGIN_EVIDENCE_MISMATCH', a.audit_id FROM auth_audit a JOIN count_evidence e ON e.evidence_id=a.evidence_id
   WHERE a.kind='APPROVAL_COMMITTED' AND (e.approved_grant_id IS NOT a.grant_id OR e.approved_by IS NOT a.actor_id)
 UNION ALL SELECT 'CONSUMED_WITHOUT_RECHECK', e.evidence_id FROM count_evidence e
   WHERE e.status='CONSUMED' AND e.approved_grant_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM auth_audit a
     WHERE a.kind='APPROVER_RECHECK' AND a.evidence_id=e.evidence_id AND a.grant_id=e.approved_grant_id)
 UNION ALL SELECT 'ORIGIN_WITHOUT_RESULT', a.audit_id FROM auth_audit a
   LEFT JOIN command_receipt c ON c.command_id=a.command_id LEFT JOIN be_doc_request d ON d.request_id=a.doc_request_id
   WHERE a.kind='COMMAND_COMMITTED' AND coalesce(c.result_data,d.result_data) IS NULL
 UNION ALL SELECT 'BOOTSTRAP_ACCOUNT_ACTIVE', u.user_id FROM auth_audit a JOIN wms_user u ON u.user_id=a.actor_id
   WHERE a.kind='BOOTSTRAP' AND u.status<>'DISABLED';
