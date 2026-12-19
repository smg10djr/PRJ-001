-- usage: -v day=2026-12-15 -v ms=2026-12-01 -v pm=2026-11-01
\timing on
checkpoint;
select pg_current_wal_lsn() l0 \gset
begin;
set local work_mem='96MB';
explain (analyze, buffers, wal, timing off, costs off)
insert into stock_daily(business_day,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
with flow as (
 select l.slice_id,
  sum(l.on_hand_delta) filter (where e.event_type='RECEIPT' and l.on_hand_delta>0) receipt,
  sum(-l.on_hand_delta) filter (where e.event_type='SHIP' and l.on_hand_delta<0) shipment,
  sum(l.on_hand_delta) filter (where e.event_type in ('PUTAWAY','PICK','PICK_RETURN') and l.on_hand_delta>0) move_in,
  sum(-l.on_hand_delta) filter (where e.event_type in ('PUTAWAY','PICK','PICK_RETURN') and l.on_hand_delta<0) move_out,
  sum(l.on_hand_delta) filter (where e.event_type in ('SHORTAGE_COUNT','CHECK_DISPOSE') and l.on_hand_delta>0) adj_in,
  sum(-l.on_hand_delta) filter (where e.event_type in ('ADJUST_OUT','SHORTAGE_COUNT','CHECK_DISPOSE') and l.on_hand_delta<0) adj_out,
  coalesce(sum(l.commitment_delta),0) alloc_delta
 from work_event e join stock_ledger l on l.event_id=e.event_id
 where e.effective_date=date :'day' and l.slice_id is not null
 group by l.slice_id),
base as (
 select f.*, s.first_business_day,
  coalesce(pd.closing_qty, m.closing_qty, case when s.first_business_day>=date :'ms' then 0 end) opening,
  coalesce(pd.allocated_qty, m.allocated_qty, 0) alloc0,
  coalesce(pd.hold_qty, m.hold_qty, 0) hold0
 from flow f join stock_slice s on s.slice_id=f.slice_id
 left join lateral (select d.closing_qty,d.allocated_qty,d.hold_qty from stock_daily d
    where d.slice_id=f.slice_id and d.business_day>=date :'ms' and d.business_day<date :'day'
    order by d.business_day desc limit 1) pd on true
 left join stock_monthly m on m.business_ym=date :'pm' and m.slice_id=f.slice_id)
select date :'day', slice_id, opening, coalesce(receipt,0), coalesce(shipment,0), coalesce(move_in,0), coalesce(move_out,0),
 coalesce(adj_in,0), coalesce(adj_out,0),
 opening+coalesce(receipt,0)-coalesce(shipment,0)+coalesce(move_in,0)-coalesce(move_out,0)+coalesce(adj_in,0)-coalesce(adj_out,0),
 alloc0+alloc_delta, hold0, 1
from base;
commit;
select pg_wal_lsn_diff(pg_current_wal_lsn(), :'l0') wal_bytes_incl_checkpoint_fpw;
select count(*) rows, sum(closing_qty) closing_sum, count(*) filter (where closing_qty<0) neg from stock_daily where business_day=date :'day';
