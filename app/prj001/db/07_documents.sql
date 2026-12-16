-- Empty BE-003 lab only, after 01_schema, 02_lab and 03_masters.
create table inbound_order (
 inbound_id integer primary key, warehouse_id integer not null references warehouse(warehouse_id),
 owner_id integer not null references party(party_id), doc_no text not null,
 source_party_id integer references party(party_id), inbound_type text not null, unique(warehouse_id,owner_id,doc_no));
create table inbound_line (
 inbound_line_id integer primary key, inbound_id integer not null references inbound_order(inbound_id),
 line_no integer not null, product_id integer not null references product(product_id),
 plan_base_qty decimal(18,3) not null check(plan_base_qty>0), revision_no integer default 1 not null, unique(inbound_id,line_no));
alter table arrival_line add inbound_line_id integer references inbound_line(inbound_line_id);
alter table arrival_line add line_no integer not null;
alter table arrival_line add arrived_base_qty decimal(18,3) not null check(arrived_base_qty>0);
create unique index uk_arrival_seq on arrival_line(arrival_id,line_no);
alter table inspection add portion_no integer not null;
alter table inspection add revision_no integer default 1 not null check(revision_no>0);
create unique index uk_inspection_part on inspection(arrival_line_id,portion_no,revision_no);
create unique index uk_inspection_active on inspection(
 case when status='ACTIVE' then arrival_line_id end, case when status='ACTIVE' then portion_no end);
create table be_doc_request (
 request_id integer primary key, source_system text not null, request_key text not null,
 payload_hash text not null, result_data text, unique(source_system,request_key));
create index ix_al_plan on arrival_line(inbound_line_id);
