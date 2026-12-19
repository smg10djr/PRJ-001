-- usage: -v tgt=stock_monthly|stock_monthly_nofk -v src=stock_daily_nofk
\timing on
checkpoint;
select pg_current_wal_lsn() l0 \gset
begin;
set local work_mem='96MB';
set local max_parallel_workers_per_gather=0; set local work_mem='256MB'; set local enable_indexscan=off; set local enable_mergejoin=off; set local enable_indexonlyscan=off; set local enable_bitmapscan=off;
explain (analyze, buffers, wal, timing off, costs off)
insert into :tgt(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
with agg as (
  select slice_id, sum(receipt_qty) r, sum(shipment_qty) s, sum(move_in_qty) mi, sum(move_out_qty) mo, sum(adjust_in_qty) ai, sum(adjust_out_qty) ao
  from :src where business_day between date '2026-12-01' and date '2026-12-31' group by slice_id),
last as (
  select distinct on (slice_id) slice_id, closing_qty, allocated_qty, hold_qty
  from :src where business_day between date '2026-12-01' and date '2026-12-31' order by slice_id, business_day desc)
select date '2026-12-01', s.slice_id, coalesce(pm.closing_qty, 0),
  coalesce(a.r,0),coalesce(a.s,0),coalesce(a.mi,0),coalesce(a.mo,0),coalesce(a.ai,0),coalesce(a.ao,0),
  coalesce(pm.closing_qty,0)+coalesce(a.r,0)-coalesce(a.s,0)+coalesce(a.mi,0)-coalesce(a.mo,0)+coalesce(a.ai,0)-coalesce(a.ao,0),
  coalesce(l.allocated_qty, pm.allocated_qty), coalesce(l.hold_qty, pm.hold_qty), 1
from stock_slice s
left join stock_monthly pm on pm.business_ym=date '2026-11-01' and pm.slice_id=s.slice_id
left join agg a on a.slice_id=s.slice_id left join last l on l.slice_id=s.slice_id
where s.first_business_day <= date '2026-12-31';
commit;
select pg_wal_lsn_diff(pg_current_wal_lsn(), :'l0') wal_bytes;
