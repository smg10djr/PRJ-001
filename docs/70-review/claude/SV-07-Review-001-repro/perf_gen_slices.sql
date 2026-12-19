\timing on
insert into warehouse values(1);
insert into party select g from generate_series(1,10) g on conflict do nothing;
insert into product select g from generate_series(1,5000) g;
insert into location select g,1,'STORAGE' from generate_series(1,100) g;
insert into stock_avail_ctrl select 1,o,p,0 from generate_series(1,10) o, generate_series(1,5000) p;
insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty,allocated_qty,first_business_day)
 select i,1,1+(i-1)/500000,1+((i-1)/100)%5000,1+(i-1)%100,null,'AVAILABLE',10,0,date '2026-01-01' from generate_series(1,5000000) i;
analyze stock_slice;
select count(*), pg_size_pretty(pg_total_relation_size('stock_slice')) from stock_slice;
