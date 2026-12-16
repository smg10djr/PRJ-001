-- Empty BE-003 lab only, after 01_schema, 02_lab and 03_masters.
CREATE TABLE inbound_order (
 inbound_id NUMBER(19) PRIMARY KEY, warehouse_id NUMBER(19) NOT NULL REFERENCES warehouse(warehouse_id),
 owner_id NUMBER(19) NOT NULL REFERENCES party(party_id), doc_no VARCHAR2(40) NOT NULL,
 source_party_id NUMBER(19) REFERENCES party(party_id), inbound_type VARCHAR2(20) NOT NULL, UNIQUE(warehouse_id,owner_id,doc_no));
CREATE TABLE inbound_line (
 inbound_line_id NUMBER(19) PRIMARY KEY, inbound_id NUMBER(19) NOT NULL REFERENCES inbound_order(inbound_id),
 line_no NUMBER(10) NOT NULL, product_id NUMBER(19) NOT NULL REFERENCES product(product_id),
 plan_base_qty NUMBER(18,3) NOT NULL CHECK(plan_base_qty>0), revision_no NUMBER(10) DEFAULT 1 NOT NULL, UNIQUE(inbound_id,line_no));
ALTER TABLE arrival_line ADD inbound_line_id NUMBER(19) REFERENCES inbound_line(inbound_line_id);
ALTER TABLE arrival_line ADD line_no NUMBER(10) NOT NULL;
ALTER TABLE arrival_line ADD arrived_base_qty NUMBER(18,3) NOT NULL CHECK(arrived_base_qty>0);
CREATE UNIQUE INDEX uk_arrival_seq ON arrival_line(arrival_id,line_no);
ALTER TABLE inspection ADD portion_no NUMBER(10) NOT NULL;
ALTER TABLE inspection ADD revision_no NUMBER(10) DEFAULT 1 NOT NULL CHECK(revision_no>0);
CREATE UNIQUE INDEX uk_inspection_part ON inspection(arrival_line_id,portion_no,revision_no);
CREATE UNIQUE INDEX uk_inspection_active ON inspection(
 CASE WHEN status='ACTIVE' THEN arrival_line_id END, CASE WHEN status='ACTIVE' THEN portion_no END);
CREATE TABLE be_doc_request (
 request_id NUMBER(19) PRIMARY KEY, source_system VARCHAR2(30) NOT NULL, request_key VARCHAR2(100) NOT NULL,
 payload_hash VARCHAR2(64) NOT NULL, result_data CLOB, UNIQUE(source_system,request_key));
CREATE INDEX ix_al_plan ON arrival_line(inbound_line_id);
