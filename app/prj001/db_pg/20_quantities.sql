ALTER TABLE stock_slice ADD COLUMN first_business_day date;
ALTER TABLE be_period
 ADD COLUMN day_rev bigint NOT NULL DEFAULT 1 CHECK(day_rev>0),
 ADD COLUMN day_verified_at timestamptz,
 ADD COLUMN day_rows bigint CHECK(day_rows>=0),
 ADD COLUMN day_digest bytea CHECK(octet_length(day_digest)=16),
 ADD CONSTRAINT ck_day_stamp CHECK(
    num_nonnulls(day_verified_at,day_rows,day_digest)=0 OR
    (num_nonnulls(day_verified_at,day_rows,day_digest)=3 AND status='CLOSED')),
 ADD COLUMN month_rev bigint NOT NULL DEFAULT 1 CHECK(month_rev>0),
 ADD COLUMN month_verified_at timestamptz,
 ADD COLUMN month_rows bigint CHECK(month_rows>=0),
 ADD COLUMN month_digest bytea CHECK(octet_length(month_digest)=16),
 ADD CONSTRAINT ck_month_stamp CHECK(
    num_nonnulls(month_verified_at,month_rows,month_digest)=0 OR
    (num_nonnulls(month_verified_at,month_rows,month_digest)=3 AND status='CLOSED' AND day_verified_at IS NOT NULL AND extract(day from business_day+1)=1));
CREATE TABLE stock_daily(
 business_day date NOT NULL REFERENCES be_period(business_day),
 slice_id bigint NOT NULL,
 opening_qty numeric(18,3) NOT NULL CHECK(opening_qty>=0),
 receipt_qty numeric(18,3) NOT NULL CHECK(receipt_qty>=0),
 shipment_qty numeric(18,3) NOT NULL CHECK(shipment_qty>=0),
 move_in_qty numeric(18,3) NOT NULL CHECK(move_in_qty>=0),
 move_out_qty numeric(18,3) NOT NULL CHECK(move_out_qty>=0),
 adjust_in_qty numeric(18,3) NOT NULL CHECK(adjust_in_qty>=0),
 adjust_out_qty numeric(18,3) NOT NULL CHECK(adjust_out_qty>=0),
 closing_qty numeric(18,3) NOT NULL CHECK(closing_qty>=0),
 allocated_qty numeric(18,3) NOT NULL CHECK(allocated_qty>=0),
 hold_qty numeric(18,3) NOT NULL CHECK(hold_qty>=0),
 revision bigint NOT NULL CHECK(revision>0),
 CHECK('NaN'::numeric not in (opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty)),
 PRIMARY KEY(business_day,slice_id),
 CHECK(closing_qty=opening_qty+receipt_qty-shipment_qty+move_in_qty-move_out_qty+adjust_in_qty-adjust_out_qty),
 CHECK(allocated_qty<=closing_qty)
);
CREATE TABLE stock_monthly(

 business_ym date NOT NULL CHECK(extract(day from business_ym)=1),
 slice_id bigint NOT NULL,
 opening_qty numeric(18,3) NOT NULL CHECK(opening_qty>=0),
 receipt_qty numeric(18,3) NOT NULL CHECK(receipt_qty>=0),
 shipment_qty numeric(18,3) NOT NULL CHECK(shipment_qty>=0),
 move_in_qty numeric(18,3) NOT NULL CHECK(move_in_qty>=0),
 move_out_qty numeric(18,3) NOT NULL CHECK(move_out_qty>=0),
 adjust_in_qty numeric(18,3) NOT NULL CHECK(adjust_in_qty>=0),
 adjust_out_qty numeric(18,3) NOT NULL CHECK(adjust_out_qty>=0),
 closing_qty numeric(18,3) NOT NULL CHECK(closing_qty>=0),
 allocated_qty numeric(18,3) NOT NULL CHECK(allocated_qty>=0),
 hold_qty numeric(18,3) NOT NULL CHECK(hold_qty>=0),
 revision bigint NOT NULL CHECK(revision>0),
 CHECK('NaN'::numeric not in (opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty)),
 PRIMARY KEY(business_ym,slice_id),
 CHECK(closing_qty=opening_qty+receipt_qty-shipment_qty+move_in_qty-move_out_qty+adjust_in_qty-adjust_out_qty),
 CHECK(allocated_qty<=closing_qty)
);
CREATE INDEX ix_daily_history ON stock_daily(slice_id,business_day DESC);

CREATE TABLE stock_discrepancy(
 discrepancy_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 scope text NOT NULL CHECK(scope IN ('DAY','MONTH')),
 period_end date NOT NULL,
 revision bigint NOT NULL CHECK(revision>0),
 rule_code text NOT NULL CHECK(btrim(rule_code)<>''),
 target text NOT NULL,
 slice_id bigint REFERENCES stock_slice(slice_id),
 commitment_id bigint REFERENCES stock_commitment(commitment_id),
 warehouse_id bigint,owner_id bigint,product_id bigint,
 FOREIGN KEY(warehouse_id,owner_id,product_id)
 REFERENCES stock_avail_ctrl(warehouse_id,owner_id,product_id) MATCH FULL,
 CHECK((target='PERIOD' AND num_nonnulls(slice_id,commitment_id,warehouse_id)=0)
 OR (target='SLICE' AND slice_id IS NOT NULL AND commitment_id IS NULL AND warehouse_id IS NULL)
 OR (target='COMMITMENT' AND commitment_id IS NOT NULL AND slice_id IS NULL AND warehouse_id IS NULL)
 OR (target='CTRL' AND warehouse_id IS NOT NULL AND slice_id IS NULL AND commitment_id IS NULL)),
 CHECK(scope='DAY' OR extract(day from period_end+1)=1),
 expected_qty numeric(18,3), actual_qty numeric(18,3),
 CHECK((expected_qty IS NULL)=(actual_qty IS NULL)),
 CHECK(expected_qty<>'NaN'::numeric AND actual_qty<>'NaN'::numeric),
 diff_qty numeric(19,3) GENERATED ALWAYS AS (actual_qty-expected_qty) STORED,
 evidence jsonb NOT NULL CHECK(jsonb_typeof(evidence)='object' AND evidence<>'{}'::jsonb),
 status text NOT NULL DEFAULT 'OPEN' CHECK(status IN ('OPEN','RESOLVED')),
 detected_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 occurrence_count bigint NOT NULL DEFAULT 1 CHECK(occurrence_count>0),
 last_seen_at timestamptz NOT NULL DEFAULT clock_timestamp() CHECK(last_seen_at>=detected_at),
 last_run_id uuid NOT NULL,
 approved_by bigint REFERENCES wms_user(user_id),
 resolved_at timestamptz, approval_ref text,
 correction_event_id bigint REFERENCES work_event(event_id),
 CHECK((status='OPEN' AND num_nonnulls(resolved_at,approval_ref,correction_event_id,approved_by)=0)
 OR (status='RESOLVED' AND resolved_at IS NOT NULL AND resolved_at>=last_seen_at AND approved_by IS NOT NULL
 AND approval_ref IS NOT NULL AND btrim(approval_ref)<>''))
);
CREATE UNIQUE INDEX uq_discrepancy_open ON stock_discrepancy
 (scope,period_end,rule_code,target,slice_id,commitment_id,warehouse_id,owner_id,product_id)
 NULLS NOT DISTINCT WHERE status='OPEN';
CREATE INDEX ix_discrepancy_history ON stock_discrepancy(period_end,rule_code,revision);
