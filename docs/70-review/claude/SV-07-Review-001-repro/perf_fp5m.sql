\timing on
set work_mem='96MB';
\echo === design digest string_agg+sha256 over 5M MONTH rows (small values)
select encode(sha256(convert_to(string_agg(concat_ws('|',slice_id,(opening_qty*1000)::bigint,(receipt_qty*1000)::bigint,(shipment_qty*1000)::bigint,(move_in_qty*1000)::bigint,(move_out_qty*1000)::bigint,(adjust_in_qty*1000)::bigint,(adjust_out_qty*1000)::bigint,(closing_qty*1000)::bigint,(allocated_qty*1000)::bigint,(hold_qty*1000)::bigint),E'\n' order by slice_id),'UTF8')),'hex'), pg_size_pretty(sum(length(concat_ws('|',slice_id,(opening_qty*1000)::bigint,(receipt_qty*1000)::bigint,(shipment_qty*1000)::bigint,(move_in_qty*1000)::bigint,(move_out_qty*1000)::bigint,(adjust_in_qty*1000)::bigint,(adjust_out_qty*1000)::bigint,(closing_qty*1000)::bigint,(allocated_qty*1000)::bigint,(hold_qty*1000)::bigint))+1)) payload from stock_monthly where business_ym='2026-11-01';
\echo === same with realistic larger values (12-digit qty x1000 => 15 digits) 5M rows (synthetic) 
select length(string_agg(concat_ws('|',slice_id,(123456789.123*1000)::bigint,(123456789.123*1000)::bigint,(123456789.123*1000)::bigint,(123456789.123*1000)::bigint,(123456789.123*1000)::bigint,(123456789.123*1000)::bigint,(123456789.123*1000)::bigint,(123456789.123*1000)::bigint,(123456789.123*1000)::bigint,(123456789.123*1000)::bigint),E'\n')) from stock_slice;
\echo === order-independent hash over 5M MONTH rows
select count(*), sum(hashtextextended(concat_ws('|',slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty),0)::numeric) from stock_monthly where business_ym='2026-11-01';
\echo === plain aggregates over 5M MONTH rows
select count(*),sum(closing_qty),sum(opening_qty),sum(slice_id) from stock_monthly where business_ym='2026-11-01';
