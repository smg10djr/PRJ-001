\timing on
insert into warehouse values(1);
insert into party select g from generate_series(1,10) g on conflict do nothing;
insert into product select g from generate_series(1,5000) g;
insert into location select g,1,'STORAGE' from generate_series(1,100) g;
insert into stock_avail_ctrl select 1,o,p,0 from generate_series(1,10) o, generate_series(1,5000) p;
-- 5M migrated slices (first_business_day NULL = existed before migration, D-8)
insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty,allocated_qty,first_business_day)
 select i,1,1+(i-1)/500000,1+((i-1)/100)%5000,1+(i-1)%100,null,'AVAILABLE',10,0,null from generate_series(1,5000000) i;
-- previous month (2026-11) full snapshot, 5M rows
insert into be_period(business_day,status) select d::date,'OPEN' from generate_series(date '2026-10-01', date '2027-01-31', interval '1 day') d;
insert into stock_monthly(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
 select date '2026-11-01',slice_id,10,0,0,0,0,0,0,10,0,0,1 from stock_slice order by slice_id;
-- reservations/allocations: 10 orders (one per owner), one line per (owner,product), 200k allocated commitments on distinct slices
insert into outbound_order select o,1,o,o,'o'||o,'T',1,'OPEN' from generate_series(1,10) o;
insert into outbound_line select o,p,(o-1)*5000+p,1,o,p,1000000,0,0 from generate_series(1,10) o, generate_series(1,5000) p;
insert into stock_commitment(commitment_id,outbound_line_id,warehouse_id,owner_id,product_id,slice_id,commitment_stage,open_qty)
 select s.slice_id,(s.owner_id-1)*5000+s.product_id,1,s.owner_id,s.product_id,s.slice_id,'ALLOCATED',0
 from stock_slice s where s.slice_id % 25 = 0 order by s.slice_id;
analyze;
select count(*) slices from stock_slice; select count(*) commitments from stock_commitment; select pg_size_pretty(pg_database_size(current_database()));
