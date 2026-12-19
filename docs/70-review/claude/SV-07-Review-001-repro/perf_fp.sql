\timing on
set work_mem='96MB';
\echo === F1 design digest: string_agg ordered + sha256, 1M DAY rows
select encode(sha256(convert_to(E'v1|DAY|2026-12-15|1|1000000\n'||string_agg(concat_ws('|',slice_id,(opening_qty*1000)::bigint,(receipt_qty*1000)::bigint,(shipment_qty*1000)::bigint,(move_in_qty*1000)::bigint,(move_out_qty*1000)::bigint,(adjust_in_qty*1000)::bigint,(adjust_out_qty*1000)::bigint,(closing_qty*1000)::bigint,(allocated_qty*1000)::bigint,(hold_qty*1000)::bigint),E'\n' order by slice_id)||E'\n','UTF8')),'hex') d, pg_size_pretty(sum(length(slice_id::text)+11*12)::bigint) approx_payload from stock_daily where business_day='2026-12-15';
\echo === F1b same but rows pre-ordered via PK scan (no explicit sort) subquery
select encode(sha256(convert_to(string_agg(t,E'\n' ),'UTF8')),'hex') from (select concat_ws('|',slice_id,(opening_qty*1000)::bigint,(receipt_qty*1000)::bigint,(shipment_qty*1000)::bigint,(move_in_qty*1000)::bigint,(move_out_qty*1000)::bigint,(adjust_in_qty*1000)::bigint,(adjust_out_qty*1000)::bigint,(closing_qty*1000)::bigint,(allocated_qty*1000)::bigint,(hold_qty*1000)::bigint) t from stock_daily where business_day='2026-12-15' order by slice_id) q;
\echo === F2 order-independent: count + sum(hashtextextended(row text))
select count(*), sum(hashtextextended(concat_ws('|',slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty),0)::numeric) from stock_daily where business_day='2026-12-15';
\echo === F3 plain aggregates: count + column sums
select count(*),sum(opening_qty),sum(receipt_qty),sum(shipment_qty),sum(move_in_qty),sum(move_out_qty),sum(adjust_in_qty),sum(adjust_out_qty),sum(closing_qty),sum(allocated_qty),sum(hold_qty), sum(slice_id) from stock_daily where business_day='2026-12-15';
\echo === F4 md5 per row summed (cheaper hash)
select count(*), sum(('x'||substr(md5(concat_ws('|',slice_id,closing_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,opening_qty)),1,15))::bit(60)::bigint::numeric) from stock_daily where business_day='2026-12-15';
