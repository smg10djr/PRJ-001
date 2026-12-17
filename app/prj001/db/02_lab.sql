-- Empty lab only. Multi-line tasks, one receiving dock, one open day.
create table lab_seq (id integer primary key autoincrement);
insert into lab_seq values(999);
create table be_period (business_day date primary key, status text not null);
create table arrival (
 arrival_id integer primary key, warehouse_id integer not null references warehouse(warehouse_id),
 dock_location_id integer not null, arrived_at datetime default current_timestamp not null,
 doc_no text not null, unique(warehouse_id,doc_no),
 foreign key(dock_location_id,warehouse_id) references location(location_id,warehouse_id));
create table arrival_line (
 arrival_line_id integer primary key, arrival_id integer not null references arrival(arrival_id),
 owner_id integer not null references party(party_id), actual_product_id integer references product(product_id),
 lot_id integer, foreign key(lot_id,actual_product_id) references lot(lot_id,product_id),
 check(lot_id is null or actual_product_id is not null));
create table inspection (inspection_id integer primary key, arrival_line_id integer not null references arrival_line(arrival_line_id), pass_qty decimal(18,3) not null, fail_qty decimal(18,3) not null, status text not null, check(pass_qty>=0 and fail_qty>=0 and pass_qty+fail_qty>0), unique(inspection_id,arrival_line_id));
create table receipt (confirmed_at datetime default current_timestamp not null, receipt_id integer primary key, owner_id integer not null references party(party_id), warehouse_id integer not null references warehouse(warehouse_id), status text not null);
create table receipt_line (receipt_line_id integer primary key, receipt_id integer not null references receipt(receipt_id), line_no integer not null, arrival_line_id integer not null, inspection_id integer, slice_id integer not null references stock_slice(slice_id), event_id integer not null unique references work_event(event_id), confirmed_qty decimal(18,3) not null check(confirmed_qty>0), unique(receipt_id,line_no), unique(receipt_line_id,arrival_line_id), foreign key(arrival_line_id) references arrival_line(arrival_line_id), foreign key(inspection_id,arrival_line_id) references inspection(inspection_id,arrival_line_id));
create table custody_movement (custody_move_id integer primary key, arrival_line_id integer not null references arrival_line(arrival_line_id), from_location_id integer, to_location_id integer, move_type text not null, qty decimal(18,3) not null check(qty>0), receipt_line_id integer,
 foreign key(receipt_line_id,arrival_line_id) references receipt_line(receipt_line_id,arrival_line_id),
 foreign key(from_location_id) references location(location_id),
 foreign key(to_location_id) references location(location_id),
 check((move_type='ACCEPT' and receipt_line_id is not null) or (move_type<>'ACCEPT' and receipt_line_id is null)));
create table warehouse_task (
 task_id integer primary key, task_type text not null check(task_type in ('PUTAWAY','PICK')),
 status text not null, warehouse_id integer not null references warehouse(warehouse_id),
 owner_id integer not null references party(party_id), task_no text not null,
 assigned_user_id integer not null, unique(warehouse_id,owner_id,task_no));
create table warehouse_task_line (
 task_line_id integer primary key, task_id integer not null references warehouse_task(task_id),
 line_no integer not null, from_slice_id integer not null references stock_slice(slice_id),
 to_location_id integer not null references location(location_id),
 receipt_line_id integer references receipt_line(receipt_line_id),
 commitment_id integer references stock_commitment(commitment_id),
 request_qty decimal(18,3) not null check(request_qty>0),
 completed_qty decimal(18,3) default 0 not null, cancelled_qty decimal(18,3) default 0 not null,
 status text not null, unique(task_id,line_no),
 check(completed_qty>=0 and cancelled_qty>=0 and round(completed_qty+cancelled_qty-request_qty,3)<=0),
 check((receipt_line_id is null and commitment_id is not null) or
       (receipt_line_id is not null and commitment_id is null)));
create index ix_task_claim on warehouse_task_line(commitment_id);
create index ix_task_receipt on warehouse_task_line(receipt_line_id);
alter table work_event add task_line_id integer references warehouse_task_line(task_line_id);
create index ix_event_task_type on work_event(task_line_id,event_type,event_id);
