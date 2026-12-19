-- $1 = D. After acquiring the D gate, execute in a fresh READ COMMITTED statement.
WITH future AS (
 SELECT l.slice_id,sum(l.on_hand_delta) h,sum(l.commitment_delta) a
 FROM work_event e JOIN stock_ledger l USING(event_id)
 WHERE e.effective_date>$1::date AND l.slice_id IS NOT NULL GROUP BY l.slice_id
), expected AS (
 SELECT s.slice_id,s.on_hand_qty-coalesce(f.h,0) h,s.allocated_qty-coalesce(f.a,0) a
 FROM stock_slice s LEFT JOIN future f USING(slice_id)
 WHERE s.first_business_day<=$1::date OR
 (s.first_business_day IS NULL AND EXISTS (
  SELECT 1 FROM stock_monthly m WHERE m.slice_id=s.slice_id
  AND m.business_ym=(date_trunc('month',$1::date::timestamp)-interval '1 month')::date))
), daily AS (
 SELECT * FROM stock_daily WHERE business_day=$1::date
)
SELECT d.slice_id FROM daily d LEFT JOIN expected x USING(slice_id)
WHERE x.slice_id IS NULL OR (d.closing_qty,d.allocated_qty) IS DISTINCT FROM (x.h,x.a);

-- $1 = month start, $2 = last day of that same month.
WITH scope_keys AS (
 SELECT slice_id FROM stock_slice
 WHERE first_business_day IS NULL OR first_business_day<=$2::date
), stored AS (
 SELECT slice_id FROM stock_monthly WHERE business_ym=$1::date
)
(SELECT slice_id FROM scope_keys EXCEPT SELECT slice_id FROM stored)
UNION ALL
(SELECT slice_id FROM stored EXCEPT SELECT slice_id FROM scope_keys);
