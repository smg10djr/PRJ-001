\timing on
insert into stock_daily_nofk(business_day,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
select (date '2026-12-01'+d), ((n::bigint*7919+d::bigint*104729) % 5000000)+1, 10,1,0,0,0,0,0,11,0,0,1
from generate_series(0,13) d, generate_series(1,1000000) n;
analyze stock_daily_nofk;
select count(*), count(distinct slice_id) from stock_daily_nofk;
