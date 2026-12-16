-- BE-005 lab only. Active checks, no reversals. One shipment line per command.
CREATE TABLE outbound_check (
 check_id NUMBER(19) PRIMARY KEY, commitment_id NUMBER(19) NOT NULL REFERENCES stock_commitment(commitment_id),
 pass_qty NUMBER(18,3) NOT NULL, fail_qty NUMBER(18,3) NOT NULL, status VARCHAR2(20) NOT NULL,
 CHECK(pass_qty>=0 AND fail_qty>=0 AND pass_qty+fail_qty>0), UNIQUE(check_id,commitment_id));
CREATE INDEX ix_outcheck_claim ON outbound_check(commitment_id,status,check_id);
CREATE TABLE shipment (
 confirmed_at TIMESTAMP(6) DEFAULT SYSTIMESTAMP NOT NULL,
 shipment_id NUMBER(19) PRIMARY KEY, outbound_id NUMBER(19) NOT NULL REFERENCES outbound_order(outbound_id),
 event_id NUMBER(19) NOT NULL UNIQUE REFERENCES work_event(event_id), shipment_no VARCHAR2(40) NOT NULL UNIQUE,
 status VARCHAR2(20) NOT NULL, UNIQUE(shipment_id,outbound_id));
CREATE TABLE shipment_line (
 shipment_id NUMBER(19) NOT NULL, seq_no NUMBER(10) NOT NULL, outbound_id NUMBER(19) NOT NULL,
 outbound_line_id NUMBER(19) NOT NULL, commitment_id NUMBER(19) NOT NULL, slice_id NUMBER(19) NOT NULL,
 ship_qty NUMBER(18,3) NOT NULL CHECK(ship_qty>0), PRIMARY KEY(shipment_id,seq_no),
 UNIQUE(shipment_id,seq_no,commitment_id),
 FOREIGN KEY(shipment_id,outbound_id) REFERENCES shipment(shipment_id,outbound_id),
 FOREIGN KEY(outbound_line_id,outbound_id) REFERENCES outbound_line(outbound_line_id,outbound_id),
 FOREIGN KEY(commitment_id,outbound_line_id,slice_id) REFERENCES stock_commitment(commitment_id,outbound_line_id,slice_id));
CREATE INDEX ix_ship_line_order ON shipment_line(outbound_line_id);
CREATE TABLE ship_check_use (
 shipment_id NUMBER(19) NOT NULL, seq_no NUMBER(10) NOT NULL, check_id NUMBER(19) NOT NULL,
 commitment_id NUMBER(19) NOT NULL, use_qty NUMBER(18,3) NOT NULL CHECK(use_qty>0),
 PRIMARY KEY(shipment_id,seq_no,check_id),
 FOREIGN KEY(shipment_id,seq_no,commitment_id) REFERENCES shipment_line(shipment_id,seq_no,commitment_id),
 FOREIGN KEY(check_id,commitment_id) REFERENCES outbound_check(check_id,commitment_id));
CREATE INDEX ix_use_check ON ship_check_use(check_id);
CREATE VIEW v_check_remaining AS
 SELECT c.check_id,c.commitment_id,c.status,c.pass_qty,c.fail_qty,COALESCE(u.used_qty,0) used_qty,
 c.pass_qty-COALESCE(u.used_qty,0) remaining_qty FROM outbound_check c LEFT JOIN
 (SELECT check_id,SUM(use_qty) used_qty FROM ship_check_use GROUP BY check_id) u ON u.check_id=c.check_id;
CREATE VIEW v_ship_errors AS
 SELECT 'CHECK_LIMIT' rule_code,check_id entity_id FROM v_check_remaining WHERE remaining_qty<0
 UNION ALL
 SELECT 'CHECK_USE',l.shipment_id FROM shipment_line l LEFT JOIN
 (SELECT shipment_id,seq_no,SUM(use_qty) q FROM ship_check_use GROUP BY shipment_id,seq_no) u
 ON u.shipment_id=l.shipment_id AND u.seq_no=l.seq_no WHERE l.ship_qty<>COALESCE(u.q,0)
 UNION ALL
 SELECT 'ISSUED',o.outbound_line_id FROM outbound_line o LEFT JOIN
 (SELECT outbound_line_id,SUM(ship_qty) q FROM shipment_line GROUP BY outbound_line_id) s
 ON s.outbound_line_id=o.outbound_line_id WHERE o.issued_qty<>COALESCE(s.q,0);
