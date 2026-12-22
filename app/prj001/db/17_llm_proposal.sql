-- PRJ-001 LLM-01 | ADR-DEV-025. SQLite STRICT. Loaded right after 16_auth.sql. No trigger (ADR-DEV-004).
-- *_at = integer UTC milliseconds. TTL (30 min), pending limit (20) and the basis re-check live in the WMS services.
CREATE TABLE llm_proposal (
 proposal_id TEXT NOT NULL PRIMARY KEY CHECK(length(proposal_id)=34 AND substr(proposal_id,1,2)='p_' AND substr(proposal_id,3) NOT GLOB '*[^0-9a-f]*'),
 instance_id TEXT NOT NULL CHECK(length(instance_id)=36),
 proposer_id INTEGER NOT NULL REFERENCES wms_user(user_id),
 warehouse_id INTEGER NOT NULL REFERENCES warehouse(warehouse_id),
 owner_id INTEGER NOT NULL REFERENCES party(party_id),
 action_code TEXT NOT NULL CHECK(action_code IN ('INBOUND_REGISTER','ARRIVAL_REGISTER','INSPECTION_REGISTER','RECEIPT_CONFIRM')),
 proposal_channel TEXT NOT NULL CHECK(proposal_channel='MCP'),
 submission_id TEXT NOT NULL CHECK(length(submission_id) BETWEEN 1 AND 100 AND submission_id NOT GLOB '*[^A-Za-z0-9_-]*'),
 request_key TEXT NOT NULL UNIQUE CHECK(length(request_key) BETWEEN 1 AND 100 AND request_key NOT GLOB '*[^A-Za-z0-9_-]*'),
 input_version INTEGER NOT NULL CHECK(input_version>0),
 input_json TEXT NOT NULL CHECK(json_valid(input_json)),
 preview_json TEXT NOT NULL CHECK(json_valid(preview_json)),
 business_day TEXT NOT NULL CHECK(business_day GLOB '[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]'),
 status TEXT NOT NULL CHECK(status IN ('PENDING','CONFIRMED','CANCELLED','EXPIRED')),
 created_at INTEGER NOT NULL CHECK(created_at>0),
 expires_at INTEGER NOT NULL,
 processed_at INTEGER,
 processed_by INTEGER REFERENCES wms_user(user_id),
 reason_code TEXT CHECK(reason_code IN ('USER_CANCEL','BASIS_CHANGED','INSTANCE_ENDED','TTL')),
 doc_request_id INTEGER REFERENCES be_doc_request(request_id),
 command_id INTEGER REFERENCES command_receipt(command_id),
 UNIQUE(proposer_id,submission_id),
 CHECK(expires_at>created_at),
 CHECK(processed_at IS NULL OR processed_at>=created_at),
 CHECK((status='PENDING')=(processed_at IS NULL)),
 -- only the proposer confirms or cancels; system transitions carry no user
 CHECK((processed_by IS NOT NULL)=(status='CONFIRMED' OR (status='CANCELLED' AND reason_code IS 'USER_CANCEL'))),
 CHECK(processed_by IS NULL OR processed_by=proposer_id),
 CHECK((status IN ('CANCELLED','EXPIRED'))=(reason_code IS NOT NULL)),
 CHECK((status='EXPIRED')=(reason_code IS 'TTL')),
 CHECK(status<>'EXPIRED' OR processed_at>=expires_at),
 CHECK(status<>'CONFIRMED' OR processed_at<expires_at),
 -- a confirmed row names exactly one result, of the kind its action creates
 CHECK((doc_request_id IS NOT NULL)=(status='CONFIRMED' AND action_code<>'RECEIPT_CONFIRM')),
 CHECK((command_id IS NOT NULL)=(status='CONFIRMED' AND action_code='RECEIPT_CONFIRM'))
) STRICT;
CREATE UNIQUE INDEX uq_llm_proposal_doc ON llm_proposal(doc_request_id) WHERE doc_request_id IS NOT NULL;
CREATE UNIQUE INDEX uq_llm_proposal_command ON llm_proposal(command_id) WHERE command_id IS NOT NULL;
CREATE INDEX ix_llm_proposal_pending ON llm_proposal(proposer_id,status,expires_at);
