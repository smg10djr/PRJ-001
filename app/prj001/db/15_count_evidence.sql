-- PRJ-001 P06-B-02 | ADR-DEV-010 | SQLite >=3.37 (STRICT). Additive: one WMS business table, no trigger,
-- no change to the A7 engine tables. Apply after 10_shipping.sql with foreign_keys=ON.
-- Source: app/labs/p06_b01/count_evidence.draft.sql, independently re-verified in
-- app/labs/p06_b02_review/ddl_review_test.rb. *_milli = quantity x 1000, *_at = integer UTC milliseconds.
-- Rules the DDL cannot enforce are enforced by lib/count_evidence.rb and tested: hold-slice link, slice
-- lot/location equality, ledger_mark per slice, state transitions only through conditional UPDATE, and
-- evidence-number namespace collisions with legacy CHECK_ACTION / SHORTAGE_COUNT numbers.
-- ADR-DEV-014 D8: approved_grant_id fixes the SCOPE_GRANT row used at approval. Always load 16_auth.sql right
-- after this file: the composite FK needs scope_grant even when the value is NULL (legacy approvals).
CREATE TABLE count_evidence (
  evidence_id INTEGER PRIMARY KEY CHECK (evidence_id > 0),
  issuer TEXT NOT NULL CHECK (length(trim(issuer)) > 0),
  source_ref TEXT NOT NULL CHECK (length(trim(source_ref)) > 0),
  evidence_type TEXT NOT NULL DEFAULT 'COUNT' CHECK (evidence_type = 'COUNT'),
  purpose_code TEXT NOT NULL CHECK (purpose_code IN ('SHORTAGE_COUNT','MISSING')),
  warehouse_id INTEGER NOT NULL,
  owner_id INTEGER NOT NULL,
  product_id INTEGER NOT NULL,
  lot_id INTEGER,
  location_id INTEGER NOT NULL,
  slice_id INTEGER NOT NULL,
  hold_id INTEGER REFERENCES stock_hold(hold_id),
  outbound_line_id INTEGER,
  commitment_id INTEGER,
  check_id INTEGER,
  ledger_mark INTEGER NOT NULL REFERENCES work_event(event_id),
  book_milli INTEGER NOT NULL CHECK (book_milli BETWEEN 0 AND 999999999999999),
  counted_milli INTEGER NOT NULL CHECK (counted_milli BETWEEN 0 AND book_milli),
  approved_loss_milli INTEGER,
  counted_by INTEGER NOT NULL CHECK (counted_by > 0),
  counted_at INTEGER NOT NULL CHECK (counted_at > 0),
  status TEXT NOT NULL CHECK (status IN ('PENDING','APPROVED','CANCELLED','CONSUMED')),
  approved_by INTEGER CHECK (approved_by > 0),
  approved_grant_id INTEGER,
  approved_at INTEGER CHECK (approved_at >= counted_at),
  consumed_event_id INTEGER UNIQUE REFERENCES work_event(event_id),
  consumed_at INTEGER CHECK (consumed_at >= approved_at),
  UNIQUE (issuer,source_ref),
  FOREIGN KEY (approved_grant_id,approved_by,warehouse_id,owner_id)
    REFERENCES scope_grant(grant_id,user_id,warehouse_id,owner_id),
  CHECK (approved_grant_id IS NULL OR approved_by IS NOT NULL),
  FOREIGN KEY (slice_id,warehouse_id,owner_id,product_id)
    REFERENCES stock_slice(slice_id,warehouse_id,owner_id,product_id),
  FOREIGN KEY (location_id,warehouse_id) REFERENCES location(location_id,warehouse_id),
  FOREIGN KEY (lot_id,product_id) REFERENCES lot(lot_id,product_id),
  FOREIGN KEY (commitment_id,outbound_line_id,slice_id)
    REFERENCES stock_commitment(commitment_id,outbound_line_id,slice_id),
  FOREIGN KEY (check_id,commitment_id) REFERENCES outbound_check(check_id,commitment_id),
  CHECK (
    (purpose_code='SHORTAGE_COUNT' AND hold_id IS NOT NULL
      AND outbound_line_id IS NULL AND commitment_id IS NULL AND check_id IS NULL)
    OR
    (purpose_code='MISSING' AND hold_id IS NULL AND outbound_line_id IS NOT NULL
      AND commitment_id IS NOT NULL AND check_id IS NOT NULL AND counted_milli < book_milli)
  ),
  CHECK (
    (status IN ('PENDING','CANCELLED') AND approved_by IS NULL
      AND approved_at IS NULL AND approved_loss_milli IS NULL)
    OR
    (status IN ('APPROVED','CANCELLED','CONSUMED') AND approved_by IS NOT NULL
      AND approved_at IS NOT NULL AND approved_loss_milli IS NOT NULL
      AND approved_loss_milli = book_milli - counted_milli)
  ),
  CHECK (
    (status='CONSUMED' AND consumed_event_id IS NOT NULL AND consumed_at IS NOT NULL)
    OR (status<>'CONSUMED' AND consumed_event_id IS NULL AND consumed_at IS NULL)
  )
) STRICT;
