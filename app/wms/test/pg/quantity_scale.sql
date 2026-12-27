-- Synthetic aggregate cost only, independent of WMS tables. The session owns both temporary tables.
\set ON_ERROR_STOP on
\timing on
BEGIN;
CREATE TEMP TABLE ops_slices ON COMMIT DROP AS SELECT n AS slice_id, (n%100)::numeric(18,3) AS qty FROM generate_series(1,5000000) n;
CREATE TEMP TABLE ops_legs ON COMMIT DROP AS SELECT n AS slice_id, 1::numeric(18,3) AS delta FROM generate_series(1,1000000) n;
ANALYZE ops_slices;
ANALYZE ops_legs;
SET LOCAL statement_timeout='90s';
DO $$
DECLARE total numeric; touched bigint;
BEGIN
  SELECT sum(qty+coalesce(delta,0)),count(delta) INTO total,touched FROM ops_slices LEFT JOIN ops_legs USING(slice_id);
  IF total<>248500000 OR touched<>1000000 THEN RAISE EXCEPTION 'quantity mismatch'; END IF;
END $$;
ROLLBACK;
