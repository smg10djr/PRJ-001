-- Empty lab only. Multi-line tasks, one receiving dock, one open day.
CREATE SEQUENCE be_seq START WITH 1000 NOCACHE;
CREATE TABLE be_period (business_day DATE PRIMARY KEY, status VARCHAR2(10) NOT NULL);
CREATE TABLE arrival (
 arrival_id NUMBER(19) PRIMARY KEY, warehouse_id NUMBER(19) NOT NULL REFERENCES warehouse(warehouse_id),
 dock_location_id NUMBER(19) NOT NULL, arrived_at TIMESTAMP(6) DEFAULT SYSTIMESTAMP NOT NULL,
 doc_no VARCHAR2(40) NOT NULL, UNIQUE(warehouse_id,doc_no),
 FOREIGN KEY(dock_location_id,warehouse_id) REFERENCES location(location_id,warehouse_id));
CREATE TABLE arrival_line (
 arrival_line_id NUMBER(19) PRIMARY KEY, arrival_id NUMBER(19) NOT NULL REFERENCES arrival(arrival_id),
 owner_id NUMBER(19) NOT NULL REFERENCES party(party_id), actual_product_id NUMBER(19) REFERENCES product(product_id),
 lot_id NUMBER(19), FOREIGN KEY(lot_id,actual_product_id) REFERENCES lot(lot_id,product_id),
 CHECK(lot_id IS NULL OR actual_product_id IS NOT NULL));
CREATE TABLE inspection (inspection_id NUMBER(19) PRIMARY KEY, arrival_line_id NUMBER(19) NOT NULL REFERENCES arrival_line(arrival_line_id), pass_qty NUMBER(18,3) NOT NULL, fail_qty NUMBER(18,3) NOT NULL, status VARCHAR2(20) NOT NULL, CHECK(pass_qty>=0 AND fail_qty>=0 AND pass_qty+fail_qty>0), UNIQUE(inspection_id,arrival_line_id));
CREATE TABLE receipt (confirmed_at TIMESTAMP(6) DEFAULT SYSTIMESTAMP NOT NULL, receipt_id NUMBER(19) PRIMARY KEY, owner_id NUMBER(19) NOT NULL REFERENCES party(party_id), warehouse_id NUMBER(19) NOT NULL REFERENCES warehouse(warehouse_id), status VARCHAR2(20) NOT NULL);
CREATE TABLE receipt_line (receipt_line_id NUMBER(19) PRIMARY KEY, receipt_id NUMBER(19) NOT NULL REFERENCES receipt(receipt_id), line_no NUMBER(10) NOT NULL, arrival_line_id NUMBER(19) NOT NULL, inspection_id NUMBER(19), slice_id NUMBER(19) NOT NULL REFERENCES stock_slice(slice_id), event_id NUMBER(19) NOT NULL UNIQUE REFERENCES work_event(event_id), confirmed_qty NUMBER(18,3) NOT NULL CHECK(confirmed_qty>0), UNIQUE(receipt_id,line_no), UNIQUE(receipt_line_id,arrival_line_id), FOREIGN KEY(arrival_line_id) REFERENCES arrival_line(arrival_line_id), FOREIGN KEY(inspection_id,arrival_line_id) REFERENCES inspection(inspection_id,arrival_line_id));
CREATE TABLE custody_movement (custody_move_id NUMBER(19) PRIMARY KEY, arrival_line_id NUMBER(19) NOT NULL REFERENCES arrival_line(arrival_line_id), from_location_id NUMBER(19), to_location_id NUMBER(19), move_type VARCHAR2(20) NOT NULL, qty NUMBER(18,3) NOT NULL CHECK(qty>0), receipt_line_id NUMBER(19),
 FOREIGN KEY(receipt_line_id,arrival_line_id) REFERENCES receipt_line(receipt_line_id,arrival_line_id),
 FOREIGN KEY(from_location_id) REFERENCES location(location_id),
 FOREIGN KEY(to_location_id) REFERENCES location(location_id),
 CHECK((move_type='ACCEPT' AND receipt_line_id IS NOT NULL) OR (move_type<>'ACCEPT' AND receipt_line_id IS NULL)));
CREATE TABLE warehouse_task (
 task_id NUMBER(19) PRIMARY KEY, task_type VARCHAR2(20) NOT NULL CHECK(task_type IN ('PUTAWAY','PICK')),
 status VARCHAR2(20) NOT NULL, warehouse_id NUMBER(19) NOT NULL REFERENCES warehouse(warehouse_id),
 owner_id NUMBER(19) NOT NULL REFERENCES party(party_id), task_no VARCHAR2(40) NOT NULL,
 assigned_user_id NUMBER(19) NOT NULL, UNIQUE(warehouse_id,owner_id,task_no));
CREATE TABLE warehouse_task_line (
 task_line_id NUMBER(19) PRIMARY KEY, task_id NUMBER(19) NOT NULL REFERENCES warehouse_task(task_id),
 line_no NUMBER(10) NOT NULL, from_slice_id NUMBER(19) NOT NULL REFERENCES stock_slice(slice_id),
 to_location_id NUMBER(19) NOT NULL REFERENCES location(location_id),
 receipt_line_id NUMBER(19) REFERENCES receipt_line(receipt_line_id),
 commitment_id NUMBER(19) REFERENCES stock_commitment(commitment_id),
 request_qty NUMBER(18,3) NOT NULL CHECK(request_qty>0),
 completed_qty NUMBER(18,3) DEFAULT 0 NOT NULL, cancelled_qty NUMBER(18,3) DEFAULT 0 NOT NULL,
 status VARCHAR2(20) NOT NULL, UNIQUE(task_id,line_no),
 CHECK(completed_qty>=0 AND cancelled_qty>=0 AND completed_qty+cancelled_qty<=request_qty),
 CHECK((receipt_line_id IS NULL AND commitment_id IS NOT NULL) OR
       (receipt_line_id IS NOT NULL AND commitment_id IS NULL)));
CREATE INDEX ix_task_claim ON warehouse_task_line(commitment_id);
CREATE INDEX ix_task_receipt ON warehouse_task_line(receipt_line_id);
ALTER TABLE work_event ADD task_line_id NUMBER(19) REFERENCES warehouse_task_line(task_line_id);
CREATE INDEX ix_event_task_type ON work_event(task_line_id,event_type,event_id);
