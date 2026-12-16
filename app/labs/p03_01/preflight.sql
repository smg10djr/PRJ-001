-- Read-only. Any returned row blocks installation. Also run PRAGMA foreign_key_check.
select 'DUP_SLICE' problem,min(slice_id) example_id,count(*) n
 from stock_slice where lot_id is null group by warehouse_id,owner_id,product_id,location_id,stock_status having count(*)>1
union all
select 'DUP_POOL',min(commitment_id),count(*) from stock_commitment
 where slice_id is null group by outbound_line_id having count(*)>1;
