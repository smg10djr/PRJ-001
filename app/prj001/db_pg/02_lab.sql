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
