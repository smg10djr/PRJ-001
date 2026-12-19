\timing on
set work_mem='96MB';
\echo === tie check: closing_qty vs live stock_slice (1M changed rows) incl. later-day ledger subtraction
explain (analyze, buffers, timing off, costs off)
select count(*) from stock_daily d join stock_slice s on s.slice_id=d.slice_id
 left join (select l.slice_id, sum(l.on_hand_delta) q from stock_ledger l join work_event e on e.event_id=l.event_id where e.effective_date>date '2026-12-15' group by 1) lt on lt.slice_id=d.slice_id
 where d.business_day=date '2026-12-15' and d.closing_qty<>s.on_hand_qty-coalesce(lt.q,0);
\echo === as-of query from design 4 (single slice, month_start 2026-12-01, as_of 2026-12-10) on 15M-row daily
explain (analyze, buffers, timing off, costs off)
WITH candidates AS (
  (SELECT business_day AS d, closing_qty, allocated_qty, hold_qty FROM stock_daily_nofk
    WHERE slice_id=1234567 AND business_day BETWEEN date '2026-12-01' AND date '2026-12-10' ORDER BY business_day DESC LIMIT 1)
  UNION ALL
  SELECT (date '2026-12-01' - 1), closing_qty, allocated_qty, hold_qty FROM stock_monthly
   WHERE slice_id=1234567 AND business_ym=(date '2026-12-01' - interval '1 month')::date)
SELECT * FROM candidates ORDER BY d DESC LIMIT 1;
\echo === as-of for 1000 random slices (batch lookup) via lateral
explain (analyze, buffers, timing off, costs off)
select count(*) from generate_series(1,1000) g cross join lateral (
 WITH c AS ((SELECT business_day d, closing_qty FROM stock_daily_nofk WHERE slice_id=g*4999 AND business_day BETWEEN date '2026-12-01' AND date '2026-12-10' ORDER BY business_day DESC LIMIT 1)
  UNION ALL SELECT date '2026-11-30', closing_qty FROM stock_monthly WHERE slice_id=g*4999 AND business_ym=date '2026-11-01') SELECT * FROM c ORDER BY d DESC LIMIT 1) x;
\echo === month-end full-snapshot page read (PK range, 100 rows after slice 2,500,000)
explain (analyze, buffers, timing off, costs off) select * from stock_monthly where business_ym=date '2026-11-01' and slice_id>2500000 order by slice_id limit 100;
