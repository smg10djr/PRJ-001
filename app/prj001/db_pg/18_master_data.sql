-- PRJ-001 MST-01 | ADR-DEV-034. PostgreSQL version of db/18_master_data.sql. Loaded by the WMS service only (the engine bundle does not load it). No trigger (ADR-DEV-004).
-- owner_id = the owner whose list the row belongs to. It stays empty for the owners themselves.
alter table product add owner_id bigint references party(party_id);
alter table product add active bigint default 1 not null check (active in (0,1));
alter table party add owner_id bigint references party(party_id);
alter table party add active bigint default 1 not null check (active in (0,1));
alter table location add location_code text;
alter table location add active bigint default 1 not null check (active in (0,1));
-- Rows made before this file: the owner is known only when a single owner uses them.
update product set owner_id=(select min(c.owner_id) from stock_avail_ctrl c where c.product_id=product.product_id)
 where (select count(distinct c.owner_id) from stock_avail_ctrl c where c.product_id=product.product_id)=1;
update party set owner_id=(select min(owner_id) from stock_avail_ctrl)
 where party_id not in (select owner_id from stock_avail_ctrl)
   and (select count(distinct owner_id) from stock_avail_ctrl)=1;
create unique index uk_product_code on product(owner_id,product_code);
create unique index uk_party_code on party(owner_id,party_code);
create unique index uk_location_code on location(warehouse_id,location_code);
create unique index uk_lot_no on lot(product_id,lot_no);
