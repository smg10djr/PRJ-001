-- ADR-DEV-004. For a pre-index SQLite copy only. Use Integrity.install.
create unique index p03_no_lot on stock_slice(warehouse_id,owner_id,product_id,location_id,stock_status)
 where lot_id is null;
create unique index p03_pool on stock_commitment(outbound_line_id) where slice_id is null;
create index p03_active_hold on stock_hold(slice_id) where released_at is null;
