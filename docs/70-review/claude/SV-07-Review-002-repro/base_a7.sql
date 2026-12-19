-- PRJ-001 P07-A | ADR-DEV-018 Q4·Q5·Q13 | PostgreSQL 16 bundle. No trigger, no migration tool.
-- Replaces db/02_lab.sql's lab_seq table (autoincrement + insert 999) with one shared sequence. The engine draws
-- numbers with SELECT nextval('lab_seq') (lib/business_engine.rb uid). Numbers skipped by rolled-back requests are
-- not reused, the same as SQLite autoincrement. First value 1000, the same as SQLite.
create sequence lab_seq as bigint start with 1000 minvalue 1;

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
 action text not null check(action in ('PICK_SHORTAGE','RESERVE_SHORT','DAMAGE','MISSING','WRONG_PICK','ASSIGN','SECURE','REDUCE')),
 qty numeric(18,3) not null, reallocated_qty numeric(18,3) not null default 0,
 assignee_id bigint, primary key(case_id,event_id),
 check((action='ASSIGN' and qty=0 and assignee_id is not null and assignee_id>0)
   or (action<>'ASSIGN' and qty>0 and assignee_id is null)),
 check(reallocated_qty>=0 and reallocated_qty<=qty),
 check((case_id=event_id and action not in ('ASSIGN','SECURE','REDUCE')) or
       (case_id<>event_id and action in ('ASSIGN','SECURE','REDUCE'))));
create view v_shortage_status as
 with progress as (
 select case_id, sum(case when action='SECURE' then qty else 0 end) secured,
 sum(case when action='REDUCE' then qty else 0 end) reduced,
 max(case when action='ASSIGN' then event_id end) assigned_event,
 max(case when action in ('SECURE','REDUCE') then event_id end) last_action
 from shortage_entry group by case_id)
 select o.case_id,o.outbound_line_id,o.action reason,e.posted_at opened_at,
 o.slice_id,s.location_id,o.qty,o.reallocated_qty,a.assignee_id,
 round(p.secured,3) secured_qty,round(p.reduced,3) reduced_qty,
 round(o.qty-o.reallocated_qty-p.secured-p.reduced,3) unresolved_qty,
 coalesce(p.last_action,case when o.reallocated_qty=o.qty then o.event_id end) coverage_event_id,
 o.hold_id,r.event_id count_event_id,
 case when o.hold_id is not null and r.event_id is null then 1 else 0 end investigation_open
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

-- PRJ-001 P07-A | PostgreSQL 16 translation of db/02_lab.sql. Types only, plus named uk_arrival_doc_no (ADR-DEV-018 Q13).
-- Empty lab only. Multi-line tasks, one receiving dock, one open day.
-- lab_seq is a sequence in PostgreSQL (00_sequences.sql), not a table.
create table be_period (business_day date primary key, status text not null);
create table arrival (
 arrival_id bigint primary key, warehouse_id bigint not null references warehouse(warehouse_id),
 dock_location_id bigint not null, arrived_at timestamptz default current_timestamp not null,
 doc_no text not null, constraint uk_arrival_doc_no unique(warehouse_id,doc_no),
 foreign key(dock_location_id,warehouse_id) references location(location_id,warehouse_id));
create table arrival_line (
 arrival_line_id bigint primary key, arrival_id bigint not null references arrival(arrival_id),
 owner_id bigint not null references party(party_id), actual_product_id bigint references product(product_id),
 lot_id bigint, foreign key(lot_id,actual_product_id) references lot(lot_id,product_id),
 check(lot_id is null or actual_product_id is not null));
create table inspection (inspection_id bigint primary key, arrival_line_id bigint not null references arrival_line(arrival_line_id), pass_qty numeric(18,3) not null, fail_qty numeric(18,3) not null, status text not null, check(pass_qty>=0 and fail_qty>=0 and pass_qty+fail_qty>0), unique(inspection_id,arrival_line_id));
create table receipt (confirmed_at timestamptz default current_timestamp not null, receipt_id bigint primary key, owner_id bigint not null references party(party_id), warehouse_id bigint not null references warehouse(warehouse_id), status text not null);
create table receipt_line (receipt_line_id bigint primary key, receipt_id bigint not null references receipt(receipt_id), line_no bigint not null, arrival_line_id bigint not null, inspection_id bigint, slice_id bigint not null references stock_slice(slice_id), event_id bigint not null unique references work_event(event_id), confirmed_qty numeric(18,3) not null check(confirmed_qty>0), unique(receipt_id,line_no), unique(receipt_line_id,arrival_line_id), foreign key(arrival_line_id) references arrival_line(arrival_line_id), foreign key(inspection_id,arrival_line_id) references inspection(inspection_id,arrival_line_id));
create table custody_movement (custody_move_id bigint primary key, arrival_line_id bigint not null references arrival_line(arrival_line_id), from_location_id bigint, to_location_id bigint, move_type text not null, qty numeric(18,3) not null check(qty>0), receipt_line_id bigint,
 foreign key(receipt_line_id,arrival_line_id) references receipt_line(receipt_line_id,arrival_line_id),
 foreign key(from_location_id) references location(location_id),
 foreign key(to_location_id) references location(location_id),
 check((move_type='ACCEPT' and receipt_line_id is not null) or (move_type<>'ACCEPT' and receipt_line_id is null)));
create table warehouse_task (
 task_id bigint primary key, task_type text not null check(task_type in ('PUTAWAY','PICK')),
 status text not null, warehouse_id bigint not null references warehouse(warehouse_id),
 owner_id bigint not null references party(party_id), task_no text not null,
 assigned_user_id bigint not null, unique(warehouse_id,owner_id,task_no));
create table warehouse_task_line (
 task_line_id bigint primary key, task_id bigint not null references warehouse_task(task_id),
 line_no bigint not null, from_slice_id bigint not null references stock_slice(slice_id),
 to_location_id bigint not null references location(location_id),
 receipt_line_id bigint references receipt_line(receipt_line_id),
 commitment_id bigint references stock_commitment(commitment_id),
 request_qty numeric(18,3) not null check(request_qty>0),
 completed_qty numeric(18,3) default 0 not null, cancelled_qty numeric(18,3) default 0 not null,
 status text not null, unique(task_id,line_no),
 check(completed_qty>=0 and cancelled_qty>=0 and round(completed_qty+cancelled_qty-request_qty,3)<=0),
 check((receipt_line_id is null and commitment_id is not null) or
       (receipt_line_id is not null and commitment_id is null)));
create index ix_task_claim on warehouse_task_line(commitment_id);
create index ix_task_receipt on warehouse_task_line(receipt_line_id);
alter table work_event add task_line_id bigint references warehouse_task_line(task_line_id);
create index ix_event_task_type on work_event(task_line_id,event_type,event_id);

-- PRJ-001 P07-A | PostgreSQL 16 translation of db/07_documents.sql. Types, parenthesised expression index, named
-- uk_inbound_doc_no / uk_doc_request (ADR-DEV-018 Q13). Error mapping uses these names (lib/wms/error_mapper.rb).
-- Empty BE-003 lab only, after 01_schema, 02_lab and 03_masters.
create table inbound_order (
 inbound_id bigint primary key, warehouse_id bigint not null references warehouse(warehouse_id),
 owner_id bigint not null references party(party_id), doc_no text not null,
 source_party_id bigint references party(party_id), inbound_type text not null, constraint uk_inbound_doc_no unique(warehouse_id,owner_id,doc_no));
create table inbound_line (
 inbound_line_id bigint primary key, inbound_id bigint not null references inbound_order(inbound_id),
 line_no bigint not null, product_id bigint not null references product(product_id),
 plan_base_qty numeric(18,3) not null check(plan_base_qty>0), revision_no bigint default 1 not null, unique(inbound_id,line_no));
alter table arrival_line add inbound_line_id bigint references inbound_line(inbound_line_id);
alter table arrival_line add line_no bigint not null;
alter table arrival_line add arrived_base_qty numeric(18,3) not null check(arrived_base_qty>0);
create unique index uk_arrival_seq on arrival_line(arrival_id,line_no);
alter table inspection add portion_no bigint not null;
alter table inspection add revision_no bigint default 1 not null check(revision_no>0);
create unique index uk_inspection_part on inspection(arrival_line_id,portion_no,revision_no);
create unique index uk_inspection_active on inspection(
 (case when status='ACTIVE' then arrival_line_id end), (case when status='ACTIVE' then portion_no end));
create table be_doc_request (
 request_id bigint primary key, source_system text not null, request_key text not null,
 payload_hash text not null, result_data text, constraint uk_doc_request unique(source_system,request_key));
create index ix_al_plan on arrival_line(inbound_line_id);

-- PRJ-001 P07-A | PostgreSQL 16 translation of db/10_shipping.sql. Types only.
-- New lab. Original check and shipment-use quantities remain immutable. One shipment line per command.
create table outbound_check (
 check_id bigint primary key, commitment_id bigint not null references stock_commitment(commitment_id),
 pass_qty numeric(18,3) not null, fail_qty numeric(18,3) not null, status text not null,
 check(pass_qty>=0 and fail_qty>=0 and pass_qty+fail_qty>0), unique(check_id,commitment_id));
create index ix_outcheck_claim on outbound_check(commitment_id,status,check_id);
create table shipment (
 confirmed_at timestamptz default current_timestamp not null,
 shipment_id bigint primary key, outbound_id bigint not null references outbound_order(outbound_id),
 event_id bigint not null unique references work_event(event_id), shipment_no text not null unique,
 status text not null, unique(shipment_id,outbound_id));
create table shipment_line (
 shipment_id bigint not null, seq_no bigint not null, outbound_id bigint not null,
 outbound_line_id bigint not null, commitment_id bigint not null, slice_id bigint not null,
 ship_qty numeric(18,3) not null check(ship_qty>0), primary key(shipment_id,seq_no),
 unique(shipment_id,seq_no,commitment_id),
 foreign key(shipment_id,outbound_id) references shipment(shipment_id,outbound_id),
 foreign key(outbound_line_id,outbound_id) references outbound_line(outbound_line_id,outbound_id),
 foreign key(commitment_id,outbound_line_id,slice_id) references stock_commitment(commitment_id,outbound_line_id,slice_id));
create index ix_ship_line_order on shipment_line(outbound_line_id);
create table ship_check_use (
 shipment_id bigint not null, seq_no bigint not null, check_id bigint not null,
 commitment_id bigint not null, use_qty numeric(18,3) not null check(use_qty>0),
 primary key(shipment_id,seq_no,check_id),
 foreign key(shipment_id,seq_no,commitment_id) references shipment_line(shipment_id,seq_no,commitment_id),
 foreign key(check_id,commitment_id) references outbound_check(check_id,commitment_id));
create index ix_use_check on ship_check_use(check_id);
create table check_action (
 event_id bigint not null references work_event(event_id),
 check_id bigint not null references outbound_check(check_id),
 action text not null check(action in ('PASS','DAMAGE','WRONG_PICK','MISSING','VOID_PASS')),
 qty numeric(18,3) not null check(qty>0), evidence_id bigint, manager_id bigint,
 check(action='VOID_PASS' or (evidence_id is not null and manager_id is not null)),
 primary key(event_id,check_id));
create view v_check_remaining as
 select c.check_id,c.commitment_id,c.status,c.pass_qty,
 round(c.fail_qty-coalesce(a.resolved,0),3) fail_qty,coalesce(u.used_qty,0) used_qty,
 round(c.pass_qty+coalesce(a.passed,0)-coalesce(a.voided,0)-coalesce(u.used_qty,0),3) remaining_qty
 from outbound_check c left join
 (select check_id,sum(case when action='PASS' then qty else 0 end) passed,
 sum(case when action='VOID_PASS' then qty else 0 end) voided,
 sum(case when action<>'VOID_PASS' then qty else 0 end) resolved
 from check_action group by check_id) a on a.check_id=c.check_id left join
 (select check_id,sum(use_qty) used_qty from ship_check_use group by check_id) u on u.check_id=c.check_id;
create view v_ship_errors as
 select 'CHECK_LIMIT' rule_code,check_id entity_id from v_check_remaining where remaining_qty<0 or fail_qty<0
 union all
 select 'CHECK_USE',l.shipment_id from shipment_line l left join
 (select shipment_id,seq_no,sum(use_qty) q from ship_check_use group by shipment_id,seq_no) u
 on u.shipment_id=l.shipment_id and u.seq_no=l.seq_no where round(l.ship_qty-coalesce(u.q,0),3)<>0
 union all
 select 'ISSUED',o.outbound_line_id from outbound_line o left join
 (select outbound_line_id,sum(ship_qty) q from shipment_line group by outbound_line_id) s
 on s.outbound_line_id=o.outbound_line_id where round(o.issued_qty-coalesce(s.q,0),3)<>0;

-- PRJ-001 P07-A | PostgreSQL 16 copy of db/12_ex007.sql. No change was needed (checked by test_pg).
-- After 01,02,03_masters,07,10 on a new empty lab before any scenario.
alter table party add party_code text;
alter table party add name text;
alter table product add product_code text;
alter table product add base_uom text;
alter table product add name text;
alter table warehouse add warehouse_code text;
alter table location add allocatable text;
alter table lot add lot_no text;
update party set party_code='O1',name='A사(화주)' where party_id=1;
insert into party (party_id,party_code,name) values (2,'B1','고객 B');
insert into party (party_id,party_code,name) values (3,'V1','공급업체');
update product set product_code='NB01',base_uom='EA',name='노트북' where product_id=1;
update warehouse set warehouse_code='W1' where warehouse_id=1;
update location set allocatable=case when location_type='STORAGE' then 'Y' else 'N' end;
update lot set lot_no='LOT001' where lot_id=1;
create view v_restriction_errors as
select 'HOLD_HISTORY' rule_code,h.hold_id entity_id
from stock_hold h left join work_event a on a.hold_id=h.hold_id and a.event_type='HOLD'
left join work_event r on r.hold_id=h.hold_id and r.event_type='RELEASE_HOLD'
where a.event_id is null or a.hold_qty_delta<>h.hold_qty
 or (h.released_at is null and r.event_id is not null)
 or (h.released_at is not null and (r.event_id is null or r.hold_qty_delta<>-h.hold_qty or r.posted_at<>h.released_at or r.effective_date<a.effective_date))
union all
select 'HOLD_POSTING',e.event_id from work_event e where e.hold_id is not null and
 (exists (select 1 from stock_ledger l where l.event_id=e.event_id)
 or exists (select 1 from v_stock_commitment_txn t where t.event_id=e.event_id))
union all
select 'RETURN_LIMIT',a.arrival_line_id from arrival_line a
left join (select arrival_line_id,sum(fail_qty) failed from inspection where status='ACTIVE' group by arrival_line_id) i
on i.arrival_line_id=a.arrival_line_id
left join (select arrival_line_id,sum(case when move_type='RETURN' then qty else 0 end) returned,
 sum(case when move_type='ARRIVAL' then qty else -qty end) pending from custody_movement group by arrival_line_id) m
on m.arrival_line_id=a.arrival_line_id
where round(m.returned-coalesce(i.failed,0),3)>0 or round(m.pending,3)<0;

-- Single dock, no inspection exemptions, no reversals.
create view v_inbound_errors as
select 'ARRIVED_QTY' rule_code,a.arrival_line_id entity_id
from arrival_line a left join (
 select arrival_line_id,sum(qty) q from custody_movement where move_type='ARRIVAL' group by arrival_line_id
) m on m.arrival_line_id=a.arrival_line_id
where round(coalesce(m.q,0)-a.arrived_base_qty,3)<>0
union all
select 'INSPECT_LIMIT',a.arrival_line_id from arrival_line a join inspection i
 on i.arrival_line_id=a.arrival_line_id and i.status='ACTIVE'
group by a.arrival_line_id,a.arrived_base_qty having round(sum(i.pass_qty+i.fail_qty)-a.arrived_base_qty,3)>0
union all
select 'ACCEPT_LIMIT',i.inspection_id from inspection i join receipt_line r on r.inspection_id=i.inspection_id
group by i.inspection_id,i.status,i.pass_qty having i.status<>'ACTIVE' or round(sum(r.confirmed_qty)-i.pass_qty,3)>0
union all
select 'RECEIPT_BASIS',r.receipt_line_id from receipt_line r
 join receipt h on h.receipt_id=r.receipt_id
 join arrival_line a on a.arrival_line_id=r.arrival_line_id join arrival d on d.arrival_id=a.arrival_id
 join stock_slice s on s.slice_id=r.slice_id join work_event e on e.event_id=r.event_id
 left join (select receipt_line_id,sum(qty) q from custody_movement where move_type='ACCEPT' group by receipt_line_id) x
 on x.receipt_line_id=r.receipt_line_id
 left join stock_ledger l on l.event_id=r.event_id and l.leg_no=1
where r.inspection_id is null or e.event_type<>'RECEIPT' or h.owner_id<>a.owner_id or h.warehouse_id<>d.warehouse_id
 or s.owner_id<>a.owner_id or s.warehouse_id<>d.warehouse_id or s.location_id<>d.dock_location_id
 or a.actual_product_id is null or s.product_id<>a.actual_product_id or s.lot_id<>a.lot_id
 or (s.lot_id is null and a.lot_id is not null) or (s.lot_id is not null and a.lot_id is null)
 or round(coalesce(x.q,0)-r.confirmed_qty,3)<>0 or l.event_id is null or l.slice_id<>r.slice_id
 or l.on_hand_delta<>r.confirmed_qty or l.commitment_delta<>0
 or exists (select 1 from stock_ledger z where z.event_id=r.event_id and z.leg_no<>1);

-- PRJ-001 P07-A | PostgreSQL 16 translation of db/15_count_evidence.sql: INTEGER -> BIGINT (*_milli up to
-- 999999999999999 and *_at milliseconds do not fit 32-bit integer), STRICT dropped (PostgreSQL types are strict),
-- grant FK moved to 16_auth.sql. Original header follows.
-- PRJ-001 P06-B-02 | ADR-DEV-010 | SQLite >=3.37 (STRICT). Additive: one WMS business table, no trigger,
-- no change to the A7 engine tables. Apply after 10_shipping.sql with foreign_keys=ON.
-- Source: app/labs/p06_b01/count_evidence.draft.sql, independently re-verified in
-- app/labs/p06_b02_review/ddl_review_test.rb. *_milli = quantity x 1000, *_at = integer UTC milliseconds.
-- Rules the DDL cannot enforce are enforced by lib/count_evidence.rb and tested: hold-slice link, slice
-- lot/location equality, ledger_mark per slice, state transitions only through conditional UPDATE, and
-- evidence-number namespace collisions with legacy CHECK_ACTION / SHORTAGE_COUNT numbers.
-- ADR-DEV-014 D8: approved_grant_id fixes the SCOPE_GRANT row used at approval. Always load 16_auth.sql right
-- after this file: the composite FK needs scope_grant even when the value is NULL (legacy approvals).
CREATE TABLE count_evidence (
  evidence_id BIGINT PRIMARY KEY CHECK (evidence_id > 0),
  issuer TEXT NOT NULL CHECK (length(trim(issuer)) > 0),
  source_ref TEXT NOT NULL CHECK (length(trim(source_ref)) > 0),
  evidence_type TEXT NOT NULL DEFAULT 'COUNT' CHECK (evidence_type = 'COUNT'),
  purpose_code TEXT NOT NULL CHECK (purpose_code IN ('SHORTAGE_COUNT','MISSING')),
  warehouse_id BIGINT NOT NULL,
  owner_id BIGINT NOT NULL,
  product_id BIGINT NOT NULL,
  lot_id BIGINT,
  location_id BIGINT NOT NULL,
  slice_id BIGINT NOT NULL,
  hold_id BIGINT REFERENCES stock_hold(hold_id),
  outbound_line_id BIGINT,
  commitment_id BIGINT,
  check_id BIGINT,
  ledger_mark BIGINT NOT NULL REFERENCES work_event(event_id),
  book_milli BIGINT NOT NULL CHECK (book_milli BETWEEN 0 AND 999999999999999),
  counted_milli BIGINT NOT NULL CHECK (counted_milli BETWEEN 0 AND book_milli),
  approved_loss_milli BIGINT,
  counted_by BIGINT NOT NULL CHECK (counted_by > 0),
  counted_at BIGINT NOT NULL CHECK (counted_at > 0),
  status TEXT NOT NULL CHECK (status IN ('PENDING','APPROVED','CANCELLED','CONSUMED')),
  approved_by BIGINT CHECK (approved_by > 0),
  approved_grant_id BIGINT,
  approved_at BIGINT CHECK (approved_at >= counted_at),
  consumed_event_id BIGINT UNIQUE REFERENCES work_event(event_id),
  consumed_at BIGINT CHECK (consumed_at >= approved_at),
  UNIQUE (issuer,source_ref),
  -- fk_evidence_grant (approved_grant_id,approved_by,warehouse_id,owner_id) -> scope_grant is added by 16_auth.sql:
  -- PostgreSQL needs the referenced table to exist first. Same constraint as the SQLite file.
  CHECK (approved_grant_id IS NULL OR approved_by IS NOT NULL),
  FOREIGN KEY (slice_id,warehouse_id,owner_id,product_id)
    REFERENCES stock_slice(slice_id,warehouse_id,owner_id,product_id),
  FOREIGN KEY (location_id,warehouse_id) REFERENCES location(location_id,warehouse_id),
  FOREIGN KEY (lot_id,product_id) REFERENCES lot(lot_id,product_id),
  FOREIGN KEY (commitment_id,outbound_line_id,slice_id)
    REFERENCES stock_commitment(commitment_id,outbound_line_id,slice_id),
  FOREIGN KEY (check_id,commitment_id) REFERENCES outbound_check(check_id,commitment_id),
  CHECK (
    (purpose_code='SHORTAGE_COUNT' AND hold_id IS NOT NULL
      AND outbound_line_id IS NULL AND commitment_id IS NULL AND check_id IS NULL)
    OR
    (purpose_code='MISSING' AND hold_id IS NULL AND outbound_line_id IS NOT NULL
      AND commitment_id IS NOT NULL AND check_id IS NOT NULL AND counted_milli < book_milli)
  ),
  CHECK (
    (status IN ('PENDING','CANCELLED') AND approved_by IS NULL
      AND approved_at IS NULL AND approved_loss_milli IS NULL)
    OR
    (status IN ('APPROVED','CANCELLED','CONSUMED') AND approved_by IS NOT NULL
      AND approved_at IS NOT NULL AND approved_loss_milli IS NOT NULL
      AND approved_loss_milli = book_milli - counted_milli)
  ),
  CHECK (
    (status='CONSUMED' AND consumed_event_id IS NOT NULL AND consumed_at IS NOT NULL)
    OR (status<>'CONSUMED' AND consumed_event_id IS NULL AND consumed_at IS NULL)
  )
);

-- PRJ-001 P07-A | PostgreSQL 16 translation of db/16_auth.sql: INTEGER -> BIGINT, STRICT dropped, scope_grant/auth_audit
-- ids are IDENTITY (SQLite rowid; Wms::Sql.insert uses RETURNING), NOT GLOB -> regex, boolean sum -> num_nonnulls,
-- IS NOT -> IS DISTINCT FROM, count_evidence grant FK added here. Original header follows.
-- PRJ-001 AUTH-04 draft | ADR-DEV-013 D1~D5, ADR-DEV-014 D6~D15 | SQLite >=3.37 STRICT.
-- Loaded right after 15_count_evidence.sql. No trigger (D10, ADR-DEV-004). Approved by ADR-DEV-014 D6-D15.
-- Load right after 15_count_evidence.sql: count_evidence.approved_grant_id references scope_grant and
-- auth_audit references count_evidence, so the two files are always loaded together.
-- *_at = integer UTC milliseconds. Rules the DDL cannot enforce (role map D2, current validity, D4 separation,
-- bootstrap identity check, write-path restriction) live in the WMS services and are tested there.
CREATE TABLE wms_user (
 user_id BIGINT PRIMARY KEY CHECK(user_id>0),
 issuer TEXT NOT NULL CHECK(length(trim(issuer))>0),
 subject TEXT NOT NULL CHECK(length(trim(subject))>0),
 status TEXT NOT NULL CHECK(status IN ('ACTIVE','DISABLED')),
 created_at BIGINT NOT NULL CHECK(created_at>0),
 disabled_at BIGINT,
 UNIQUE(issuer,subject),
 CHECK((status='ACTIVE' AND disabled_at IS NULL) OR
       (status='DISABLED' AND disabled_at IS NOT NULL AND disabled_at>=created_at))
);

CREATE TABLE scope_grant (
 grant_id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY CHECK(grant_id>0),
 user_id BIGINT NOT NULL REFERENCES wms_user(user_id),
 warehouse_id BIGINT NOT NULL REFERENCES warehouse(warehouse_id),
 owner_id BIGINT NOT NULL REFERENCES party(party_id),
 role_code TEXT NOT NULL CHECK(length(role_code) BETWEEN 1 AND 40 AND role_code ~ '^[A-Z_]+$'),
 valid_from BIGINT NOT NULL CHECK(valid_from>0),
 granted_by BIGINT NOT NULL REFERENCES wms_user(user_id),
 revoked_at BIGINT,
 revoked_by BIGINT REFERENCES wms_user(user_id),
 CHECK(granted_by<>user_id),
 CHECK((revoked_at IS NULL AND revoked_by IS NULL) OR
       (revoked_at IS NOT NULL AND revoked_by IS NOT NULL AND revoked_at>=valid_from)),
 UNIQUE(grant_id,user_id,warehouse_id,owner_id)
);
ALTER TABLE count_evidence ADD CONSTRAINT fk_evidence_grant FOREIGN KEY (approved_grant_id,approved_by,warehouse_id,owner_id)
  REFERENCES scope_grant(grant_id,user_id,warehouse_id,owner_id);
CREATE UNIQUE INDEX uq_grant_open ON scope_grant(user_id,warehouse_id,owner_id,role_code) WHERE revoked_at IS NULL;

CREATE TABLE auth_audit (
 audit_id BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY CHECK(audit_id>0),
 attempt_id TEXT NOT NULL CHECK(length(trim(attempt_id))>0),
 kind TEXT NOT NULL CHECK(kind IN ('BOOTSTRAP','USER_CREATED','USER_DISABLED','USER_ENABLED','GRANTED','REVOKED',
   'REGISTERED','CANCELLED','APPROVAL_COMMITTED','APPROVER_RECHECK','COMMAND_COMMITTED','REPLAY_ALLOWED','DENIED')),
 actor_id BIGINT REFERENCES wms_user(user_id),
 checked_user_id BIGINT REFERENCES wms_user(user_id),
 action_code TEXT NOT NULL CHECK(length(trim(action_code))>0),
 warehouse_id BIGINT REFERENCES warehouse(warehouse_id),
 owner_id BIGINT REFERENCES party(party_id),
 grant_id BIGINT,
 evidence_id BIGINT REFERENCES count_evidence(evidence_id),
 command_id BIGINT REFERENCES command_receipt(command_id),
 doc_request_id BIGINT REFERENCES be_doc_request(request_id),
 decision TEXT NOT NULL CHECK(decision IN ('ALLOW','DENY')),
 reason_code TEXT NOT NULL CHECK(length(trim(reason_code))>0),
 policy_version TEXT NOT NULL CHECK(length(trim(policy_version))>0),
 channel TEXT NOT NULL CHECK(channel IN ('API','UI','AI','OPS')),
 agent_id TEXT,
 occurred_at BIGINT NOT NULL CHECK(occurred_at>0),
 FOREIGN KEY(grant_id,checked_user_id,warehouse_id,owner_id)
   REFERENCES scope_grant(grant_id,user_id,warehouse_id,owner_id),
 CHECK((warehouse_id IS NULL)=(owner_id IS NULL)),
 CHECK(grant_id IS NULL OR (checked_user_id IS NOT NULL AND warehouse_id IS NOT NULL)),
 CHECK((kind='DENIED')=(decision='DENY')),
 CHECK(kind='DENIED' OR actor_id IS NOT NULL),
 -- D6: rows that prove a business permission carry the grant actually used
 CHECK(kind NOT IN ('GRANTED','REVOKED','REGISTERED','CANCELLED','APPROVAL_COMMITTED','APPROVER_RECHECK',
   'COMMAND_COMMITTED','REPLAY_ALLOWED') OR grant_id IS NOT NULL),
 -- D11/D15: account rows name the target account only
 CHECK(kind NOT IN ('BOOTSTRAP','USER_CREATED','USER_DISABLED','USER_ENABLED') OR
   (checked_user_id IS NOT NULL AND grant_id IS NULL AND evidence_id IS NULL AND command_id IS NULL AND doc_request_id IS NULL)),
 -- no self administration
 CHECK(kind NOT IN ('BOOTSTRAP','USER_CREATED','USER_DISABLED','USER_ENABLED','GRANTED','REVOKED') OR actor_id<>checked_user_id),
 CHECK(kind NOT IN ('REGISTERED','CANCELLED','APPROVAL_COMMITTED','APPROVER_RECHECK') OR evidence_id IS NOT NULL),
 -- D7: a success or replay proves exactly one request, either a stock command or a document request
 CHECK(kind NOT IN ('COMMAND_COMMITTED','REPLAY_ALLOWED') OR num_nonnulls(command_id,doc_request_id)=1),
 CHECK(doc_request_id IS NULL OR kind IN ('COMMAND_COMMITTED','REPLAY_ALLOWED','DENIED')),
 CHECK(kind<>'APPROVER_RECHECK' OR (command_id IS NOT NULL AND actor_id<>checked_user_id)),
 CHECK(kind NOT IN ('REGISTERED','CANCELLED','APPROVAL_COMMITTED','COMMAND_COMMITTED','REPLAY_ALLOWED') OR actor_id=checked_user_id),
 CHECK(kind<>'APPROVAL_COMMITTED' OR action_code='EVIDENCE_APPROVE'),
 CHECK(channel<>'AI' OR (agent_id IS NOT NULL AND length(trim(agent_id))>0))
);
CREATE UNIQUE INDEX uq_approval_origin ON auth_audit(evidence_id) WHERE kind='APPROVAL_COMMITTED';
CREATE UNIQUE INDEX uq_command_origin ON auth_audit(command_id) WHERE kind='COMMAND_COMMITTED' AND command_id IS NOT NULL;
CREATE UNIQUE INDEX uq_doc_origin ON auth_audit(doc_request_id) WHERE kind='COMMAND_COMMITTED' AND doc_request_id IS NOT NULL;
CREATE UNIQUE INDEX uq_bootstrap ON auth_audit(kind) WHERE kind='BOOTSTRAP';
CREATE INDEX ix_auth_actor ON auth_audit(actor_id,occurred_at);
CREATE INDEX ix_auth_evidence ON auth_audit(evidence_id,occurred_at);

-- D10 change detection. Must be empty after every service call and after a backup restore.
CREATE VIEW v_auth_errors AS
 SELECT 'OPEN_GRANT_OF_DISABLED_USER' AS error, g.grant_id AS ref FROM scope_grant g
   JOIN wms_user u ON u.user_id=g.user_id WHERE u.status='DISABLED' AND g.revoked_at IS NULL
 UNION ALL SELECT 'GRANT_WITHOUT_AUDIT', g.grant_id FROM scope_grant g
   WHERE NOT EXISTS (SELECT 1 FROM auth_audit a WHERE a.kind='GRANTED' AND a.grant_id=g.grant_id
     AND a.actor_id=g.granted_by AND a.checked_user_id=g.user_id)
 UNION ALL SELECT 'REVOKE_WITHOUT_AUDIT', g.grant_id FROM scope_grant g
   WHERE g.revoked_at IS NOT NULL AND NOT EXISTS (SELECT 1 FROM auth_audit a WHERE a.kind='REVOKED'
     AND a.grant_id=g.grant_id AND a.actor_id=g.revoked_by)
 UNION ALL SELECT 'APPROVAL_WITHOUT_ORIGIN', e.evidence_id FROM count_evidence e
   WHERE e.approved_grant_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM auth_audit a WHERE a.kind='APPROVAL_COMMITTED'
     AND a.evidence_id=e.evidence_id AND a.grant_id=e.approved_grant_id AND a.actor_id=e.approved_by)
 UNION ALL SELECT 'ORIGIN_EVIDENCE_MISMATCH', a.audit_id FROM auth_audit a JOIN count_evidence e ON e.evidence_id=a.evidence_id
   WHERE a.kind='APPROVAL_COMMITTED' AND (e.approved_grant_id IS DISTINCT FROM a.grant_id OR e.approved_by IS DISTINCT FROM a.actor_id)
 UNION ALL SELECT 'CONSUMED_WITHOUT_RECHECK', e.evidence_id FROM count_evidence e
   WHERE e.status='CONSUMED' AND e.approved_grant_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM auth_audit a
     WHERE a.kind='APPROVER_RECHECK' AND a.evidence_id=e.evidence_id AND a.grant_id=e.approved_grant_id)
 UNION ALL SELECT 'ORIGIN_WITHOUT_RESULT', a.audit_id FROM auth_audit a
   LEFT JOIN command_receipt c ON c.command_id=a.command_id LEFT JOIN be_doc_request d ON d.request_id=a.doc_request_id
   WHERE a.kind='COMMAND_COMMITTED' AND coalesce(c.result_data,d.result_data) IS NULL
 UNION ALL SELECT 'BOOTSTRAP_ACCOUNT_ACTIVE', u.user_id FROM auth_audit a JOIN wms_user u ON u.user_id=a.actor_id
   WHERE a.kind='BOOTSTRAP' AND u.status<>'DISABLED';

