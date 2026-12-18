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
