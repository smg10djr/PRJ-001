\timing on
insert into be_period(business_day,status) select d::date,'OPEN' from generate_series(date '2026-11-01', date '2027-01-31', interval '1 day') d;
checkpoint;
select pg_current_wal_lsn() l0 \gset
\echo === A: stock_monthly 5M rows WITH FK(slice_id, month_end) ===
begin;
insert into stock_monthly(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
 select date '2026-11-01', slice_id,10,0,0,0,0,0,0,10,0,0,1 from stock_slice;
select pg_wal_lsn_diff(pg_current_wal_lsn(), :'l0') as wal_bytes_before_commit;
commit;
select pg_wal_lsn_diff(pg_current_wal_lsn(), :'l0') as wal_bytes_total, pg_size_pretty(pg_total_relation_size('stock_monthly')) monthly_size, pg_size_pretty(pg_relation_size('stock_monthly')) heap, pg_size_pretty(pg_indexes_size('stock_monthly')) idx;
create table stock_monthly_nofk (like stock_monthly including all);
checkpoint;
select pg_current_wal_lsn() l1 \gset
\echo === B: same insert, NO FK ===
begin;
insert into stock_monthly_nofk(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
 select date '2026-11-01', slice_id,10,0,0,0,0,0,0,10,0,0,1 from stock_slice;
commit;
select pg_wal_lsn_diff(pg_current_wal_lsn(), :'l1') as wal_bytes_total, pg_size_pretty(pg_total_relation_size('stock_monthly_nofk')) size;
select pg_size_pretty(pg_total_relation_size('stock_slice')) slice_size_after;
