-- PRJ-001 P07-A | PostgreSQL 16 translation of db/01_schema.sql (ADR-DEV-018 Q4, Q12, Q13, Q16, Q17).
-- Same tables, columns, column order, constraints and views as the SQLite file. Changes are type and syntax only:
-- bigint -> bigint, numeric(18,3) -> numeric(18,3), timestamptz -> timestamptz, parenthesised expression index,
-- trunc(effective_date) check replaced by the date type (Q16), named unique constraint uk_command_request.
-- A7 V2.6 empty lab schema candidate; not a production migration.
create table warehouse (warehouse_id bigint primary key);
create table party (party_id bigint primary key);
create table product (product_id bigint primary key);
create table location (
 location_id bigint primary key, warehouse_id bigint not null references warehouse(warehouse_id),
 location_type text not null check (location_type in ('RECEIVING','STORAGE','STAGING')),
 unique (location_id,warehouse_id));
create table lot (lot_id bigint primary key, product_id bigint not null references product(product_id), unique(lot_id,product_id));
create table stock_avail_ctrl (
 warehouse_id bigint not null references warehouse(warehouse_id),
 owner_id bigint not null references party(party_id),
 product_id bigint not null references product(product_id),
 unalloc_reserved_qty numeric(18,3) default 0 not null check (unalloc_reserved_qty>=0),
 primary key (warehouse_id,owner_id,product_id));
-- External test double. ISSUED/CANCELLED are caches, not production evidence.
create table outbound_order (
 outbound_id bigint primary key, warehouse_id bigint not null references warehouse(warehouse_id),
 owner_id bigint not null references party(party_id), ship_to_party_id bigint not null references party(party_id),
 ext_order_no text not null, source_system text not null, split_no bigint not null,
 status text not null, unique(outbound_id,warehouse_id,owner_id),
 unique(warehouse_id,owner_id,source_system,ext_order_no,split_no));
create table outbound_line (
 outbound_id bigint, line_no bigint,
 outbound_line_id bigint primary key,
 warehouse_id bigint not null, owner_id bigint not null, product_id bigint not null,
 request_qty numeric(18,3) not null check (request_qty>0),
 issued_qty numeric(18,3) default 0 not null check (issued_qty>=0),
 cancelled_qty numeric(18,3) default 0 not null check (cancelled_qty>=0),
 unique(outbound_id,line_no), unique(outbound_line_id,outbound_id),
 foreign key(outbound_id,warehouse_id,owner_id) references outbound_order(outbound_id,warehouse_id,owner_id),
 check (round(issued_qty+cancelled_qty-request_qty,3)<=0),
 unique (outbound_line_id,warehouse_id,owner_id,product_id),
 foreign key (warehouse_id,owner_id,product_id) references stock_avail_ctrl(warehouse_id,owner_id,product_id));
create table command_receipt (
 command_id bigint primary key, source_system text not null,
 request_key text not null, payload_hash text not null,
 result_data text, created_at timestamptz default current_timestamp not null,
 constraint uk_command_request unique (source_system,request_key));
create table stock_slice (
 slice_id bigint primary key, warehouse_id bigint not null,
 owner_id bigint not null, product_id bigint not null, location_id bigint not null,
 lot_id bigint, stock_status text not null check (stock_status in ('AVAILABLE','DAMAGED','QUARANTINE')),
 on_hand_qty numeric(18,3) default 0 not null, allocated_qty numeric(18,3) default 0 not null,
 created_at timestamptz default current_timestamp not null, updated_at timestamptz default current_timestamp not null,
 check (on_hand_qty>=0 and allocated_qty>=0 and allocated_qty<=on_hand_qty),
 unique (warehouse_id,owner_id,product_id,location_id,lot_id,stock_status),
 unique (slice_id,warehouse_id,owner_id,product_id),
 foreign key (warehouse_id,owner_id,product_id) references stock_avail_ctrl(warehouse_id,owner_id,product_id),
 foreign key (location_id,warehouse_id) references location(location_id,warehouse_id),
 foreign key (lot_id,product_id) references lot(lot_id,product_id));
create table stock_commitment (
 commitment_id bigint primary key, outbound_line_id bigint not null,
 warehouse_id bigint not null, owner_id bigint not null, product_id bigint not null,
 slice_id bigint, commitment_stage text not null,
 open_qty numeric(18,3) default 0 not null check (open_qty>=0),
 check ((commitment_stage='UNALLOCATED' and slice_id is null) or (commitment_stage in ('ALLOCATED','PICKED') and slice_id is not null)),
 unique(commitment_id,outbound_line_id,slice_id), unique (outbound_line_id,slice_id), unique (commitment_id,slice_id),
 foreign key (outbound_line_id,warehouse_id,owner_id,product_id) references outbound_line(outbound_line_id,warehouse_id,owner_id,product_id),
 foreign key (slice_id,warehouse_id,owner_id,product_id) references stock_slice(slice_id,warehouse_id,owner_id,product_id),
 foreign key (warehouse_id,owner_id,product_id) references stock_avail_ctrl(warehouse_id,owner_id,product_id));
-- For lab use: full release per hold; split release is not implemented.
create table stock_hold (
 hold_id bigint primary key, slice_id bigint not null references stock_slice(slice_id),
 hold_qty numeric(18,3) not null check(hold_qty>0), hold_reason text not null,
 released_at timestamptz);
create table work_event (
 event_id bigint primary key, command_id bigint not null references command_receipt(command_id),
 source_key text not null, payload_hash text not null,
 event_type text not null, effective_date date not null,
 posted_at timestamptz default current_timestamp not null,
 original_event_id bigint references work_event(event_id),
 hold_id bigint references stock_hold(hold_id), hold_qty_delta numeric(18,3),
 constraint ck_event_hold check ((event_type='HOLD' and hold_id is not null and hold_qty_delta is not null and hold_qty_delta>0) or (event_type='RELEASE_HOLD' and hold_id is not null and hold_qty_delta is not null and hold_qty_delta<0) or (event_type not in ('HOLD','RELEASE_HOLD') and hold_id is null and hold_qty_delta is null)),
 unique (source_key),
 -- Q16: check (effective_date=trunc(effective_date)) is guaranteed by the date type (no time part).
 check ((event_type='REVERSE' and original_event_id is not null) or (event_type<>'REVERSE' and original_event_id is null)));
create table stock_ledger (
 event_id bigint not null references work_event(event_id), leg_no bigint not null check (leg_no>0),
 slice_id bigint references stock_slice(slice_id), commitment_id bigint references stock_commitment(commitment_id),
 on_hand_delta numeric(18,3) default 0 not null, commitment_delta numeric(18,3) default 0 not null,
 reason_code text, commitment_recorded_at timestamptz,
 primary key(event_id,leg_no),
 foreign key(commitment_id,slice_id) references stock_commitment(commitment_id,slice_id),
 check(on_hand_delta<>0 or commitment_delta<>0),
 check(on_hand_delta=0 or slice_id is not null),
 check(commitment_delta=0 or commitment_id is not null),
 check(slice_id is not null or (on_hand_delta=0 and commitment_delta<>0 and commitment_id is not null)),
 check((commitment_delta=0 and reason_code is null and commitment_recorded_at is null) or (commitment_delta<>0 and commitment_recorded_at is not null)));
-- Composite FK does not check NULL components; the service must check NULL-safe equality too.
create index ix_ledger_slice on stock_ledger(slice_id,event_id);
create index ix_ledger_commit on stock_ledger(commitment_id,slice_id);
create index ix_event_date on work_event(effective_date,event_id);
create view v_stock_ledger as
 select l.event_id,l.leg_no,l.slice_id,l.commitment_id,l.on_hand_delta as qty_delta,e.event_type,e.effective_date,e.posted_at
 from stock_ledger l join work_event e on e.event_id=l.event_id where l.on_hand_delta<>0;
create view v_stock_commitment_txn as
 select l.event_id,l.leg_no,l.commitment_id,l.commitment_delta as qty_delta,l.reason_code,l.commitment_recorded_at as created_at
 from stock_ledger l where l.commitment_delta<>0;
create index ix_commit_k on stock_commitment(warehouse_id,owner_id,product_id,commitment_stage);
create index ix_commit_slice on stock_commitment(slice_id,commitment_stage);
create index ix_hold_slice on stock_hold(slice_id,released_at);
-- Unique per hold and event type when a hold is present.
create unique index uk_event_hold_type on work_event((case when hold_id is not null then hold_id end), (case when hold_id is not null then event_type end));
create index ix_event_hold on work_event(hold_id);
create index ix_event_cmd on work_event(command_id);
create index ix_event_orig on work_event(original_event_id);
create view v_stock_balance as select slice_id,on_hand_qty,allocated_qty,updated_at from stock_slice;
create view v_hold_sum as select slice_id,sum(hold_qty) hold_qty from stock_hold where released_at is null group by slice_id;
create view v_count_block as
 select slice_id,hold_id from stock_hold where released_at is null and hold_reason='PICK_SHORTAGE';
create view v_availability as
 select c.warehouse_id,c.owner_id,c.product_id,
 round(coalesce(sum(case when l.location_type='STORAGE' and s.stock_status='AVAILABLE'
 and not exists (select 1 from v_count_block b where b.slice_id=s.slice_id)
 then s.on_hand_qty-s.allocated_qty-coalesce(h.hold_qty,0) else 0 end),0)-c.unalloc_reserved_qty,3) as raw_available
 from stock_avail_ctrl c left join stock_slice s on (s.warehouse_id=c.warehouse_id and s.owner_id=c.owner_id and s.product_id=c.product_id)
 left join location l on l.location_id=s.location_id left join v_hold_sum h on h.slice_id=s.slice_id
 group by c.warehouse_id,c.owner_id,c.product_id,c.unalloc_reserved_qty;
-- From zero or all opening balances recorded as events. For a migration, add opening checkpoint instead.
create view v_invariant_errors as
 select 'R1_LEDGER' rule_code,s.slice_id entity_id from stock_slice s
 left join (select slice_id,sum(qty_delta) q from v_stock_ledger group by slice_id) x on x.slice_id=s.slice_id
 where round(s.on_hand_qty-coalesce(x.q,0),3)<>0
 union all
 select 'R2_ALLOCATION',s.slice_id from stock_slice s
 left join (select slice_id,sum(open_qty) q from stock_commitment where slice_id is not null group by slice_id) x on x.slice_id=s.slice_id
 where round(s.allocated_qty-coalesce(x.q,0),3)<>0
 union all
 select 'R3_HISTORY',c.commitment_id from stock_commitment c
 left join (select commitment_id,sum(qty_delta) q from v_stock_commitment_txn group by commitment_id) x on x.commitment_id=c.commitment_id
 where round(c.open_qty-coalesce(x.q,0),3)<>0
 union all
 select 'R4_UNALLOC',c.product_id from stock_avail_ctrl c
 left join (select warehouse_id,owner_id,product_id,sum(open_qty) q from stock_commitment where commitment_stage='UNALLOCATED' group by warehouse_id,owner_id,product_id) x
 on x.warehouse_id=c.warehouse_id and x.owner_id=c.owner_id and x.product_id=c.product_id
 where round(c.unalloc_reserved_qty-coalesce(x.q,0),3)<>0
 union all
 select 'R5_ORDER_LIMIT',o.outbound_line_id from outbound_line o
 left join (select outbound_line_id,sum(open_qty) q from stock_commitment group by outbound_line_id) x on x.outbound_line_id=o.outbound_line_id
 where round(coalesce(x.q,0)+o.issued_qty+o.cancelled_qty-o.request_qty,3)>0
 union all
 select 'R6_HOLD',s.slice_id from stock_slice s join v_hold_sum h on h.slice_id=s.slice_id
 where round(s.allocated_qty+h.hold_qty-s.on_hand_qty,3)>0
 union all
 select 'R7_STAGE',c.commitment_id from stock_commitment c join stock_slice s on s.slice_id=c.slice_id join location l on l.location_id=s.location_id
 where c.open_qty>0 and ((c.commitment_stage='ALLOCATED' and (l.location_type<>'STORAGE' or s.stock_status<>'AVAILABLE')) or (c.commitment_stage='PICKED' and (l.location_type<>'STAGING' or s.stock_status<>'AVAILABLE')));

-- Compatibility/read projections: source and txn type are derived, not duplicated.
create view v_work_event_source as select e.*, c.source_system from work_event e join command_receipt c on c.command_id=e.command_id;
create view v_commitment_txn_detail as select t.*, e.event_type as txn_type, e.command_id from v_stock_commitment_txn t join work_event e on e.event_id=t.event_id;
create view v_stock_hold_command as select h.*, a.command_id, r.command_id as release_command_id from stock_hold h left join work_event a on a.hold_id=h.hold_id and a.event_type='HOLD' left join work_event r on r.hold_id=h.hold_id and r.event_type='RELEASE_HOLD';

-- ADR-DEV-004 / P03-01-A. No new tables or triggers.
create unique index p03_no_lot on stock_slice(warehouse_id,owner_id,product_id,location_id,stock_status)
 where lot_id is null;
create unique index p03_pool on stock_commitment(outbound_line_id) where slice_id is null;
create index p03_active_hold on stock_hold(slice_id) where released_at is null;

-- P05-E. One case per originating work event, subsequent actions are appended.
create table shortage_entry (
 case_id bigint not null references work_event(event_id),
 event_id bigint not null references work_event(event_id),
 outbound_line_id bigint not null references outbound_line(outbound_line_id),
 hold_id bigint references stock_hold(hold_id), slice_id bigint references stock_slice(slice_id),
 action text not null check(action in ('PICK_SHORTAGE','RESERVE_SHORT','DAMAGE','MISSING','WRONG_PICK','ASSIGN','SECURE','REDUCE','REOPEN')),
 qty numeric(18,3) not null, reallocated_qty numeric(18,3) not null default 0,
 assignee_id bigint, primary key(case_id,event_id),
 check((action='ASSIGN' and qty=0 and assignee_id is not null and assignee_id>0)
   or (action<>'ASSIGN' and qty>0 and assignee_id is null)),
 check(reallocated_qty>=0 and reallocated_qty<=qty),
 check((case_id=event_id and action not in ('ASSIGN','SECURE','REDUCE','REOPEN')) or
       (case_id<>event_id and action in ('ASSIGN','SECURE','REDUCE','REOPEN'))));
create view v_shortage_status as
 with progress as (
 select case_id, sum(case when action='SECURE' then qty else 0 end) secured,
 sum(case when action='REDUCE' then qty else 0 end) reduced,
 sum(case when action='REOPEN' then qty else 0 end) reopened,
 max(case when action='ASSIGN' then event_id end) assigned_event,
 max(case when action in ('SECURE','REDUCE') then event_id end) last_action
 from shortage_entry group by case_id)
 select o.case_id,o.outbound_line_id,o.action reason,e.posted_at opened_at,
 o.slice_id,s.location_id,o.qty,o.reallocated_qty,a.assignee_id,
 round(p.secured,3) secured_qty,round(p.reduced,3) reduced_qty,
 round(o.qty-o.reallocated_qty-p.secured-p.reduced+p.reopened,3) unresolved_qty,
 coalesce(p.last_action,case when o.reallocated_qty=o.qty then o.event_id end) coverage_event_id,
 o.hold_id,r.event_id count_event_id,
 case when o.hold_id is not null and r.event_id is null then 1 else 0 end investigation_open,
 round(p.reopened,3) reopened_qty
 from shortage_entry o join progress p on p.case_id=o.case_id
 join work_event e on e.event_id=o.event_id
 left join shortage_entry a on a.case_id=o.case_id and a.event_id=p.assigned_event
 left join stock_slice s on s.slice_id=o.slice_id
 left join work_event r on r.hold_id=o.hold_id and r.event_type='RELEASE_HOLD'
 where o.event_id=o.case_id;
create view v_reassignment as
 select c.commitment_id,c.outbound_line_id,c.slice_id,c.open_qty,b.hold_id
 from stock_commitment c join v_count_block b on b.slice_id=c.slice_id
 where c.commitment_stage='ALLOCATED' and c.open_qty>0;
