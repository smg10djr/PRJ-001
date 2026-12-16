-- After 01,02,03_masters,07,10 on a new empty lab before any scenario.
ALTER TABLE party ADD party_code VARCHAR2(20);
ALTER TABLE party ADD name VARCHAR2(80 CHAR);
ALTER TABLE product ADD product_code VARCHAR2(20);
ALTER TABLE product ADD base_uom VARCHAR2(10);
ALTER TABLE product ADD name VARCHAR2(80 CHAR);
ALTER TABLE warehouse ADD warehouse_code VARCHAR2(20);
ALTER TABLE location ADD allocatable VARCHAR2(1);
ALTER TABLE lot ADD lot_no VARCHAR2(20);
UPDATE party SET party_code='O1',name='A사(화주)' WHERE party_id=1;
INSERT INTO party (party_id,party_code,name) VALUES (2,'B1','고객 B');
INSERT INTO party (party_id,party_code,name) VALUES (3,'V1','공급업체');
UPDATE product SET product_code='NB01',base_uom='EA',name='노트북' WHERE product_id=1;
UPDATE warehouse SET warehouse_code='W1' WHERE warehouse_id=1;
UPDATE location SET allocatable=CASE WHEN location_type='STORAGE' THEN 'Y' ELSE 'N' END;
UPDATE lot SET lot_no='LOT001' WHERE lot_id=1;
CREATE VIEW v_restriction_errors AS
SELECT 'HOLD_HISTORY' rule_code,h.hold_id entity_id
FROM stock_hold h LEFT JOIN work_event a ON a.hold_id=h.hold_id AND a.event_type='HOLD'
LEFT JOIN work_event r ON r.hold_id=h.hold_id AND r.event_type='RELEASE_HOLD'
WHERE a.event_id IS NULL OR a.hold_qty_delta<>h.hold_qty
 OR (h.released_at IS NULL AND r.event_id IS NOT NULL)
 OR (h.released_at IS NOT NULL AND (r.event_id IS NULL OR r.hold_qty_delta<>-h.hold_qty OR r.posted_at<>h.released_at OR r.effective_date<a.effective_date))
UNION ALL
SELECT 'HOLD_POSTING',e.event_id FROM work_event e WHERE e.hold_id IS NOT NULL AND
 (EXISTS (SELECT 1 FROM stock_ledger l WHERE l.event_id=e.event_id)
 OR EXISTS (SELECT 1 FROM v_stock_commitment_txn t WHERE t.event_id=e.event_id))
UNION ALL
SELECT 'RETURN_LIMIT',a.arrival_line_id FROM arrival_line a
LEFT JOIN (SELECT arrival_line_id,SUM(fail_qty) failed FROM inspection WHERE status='ACTIVE' GROUP BY arrival_line_id) i
ON i.arrival_line_id=a.arrival_line_id
LEFT JOIN (SELECT arrival_line_id,SUM(CASE WHEN move_type='RETURN' THEN qty ELSE 0 END) returned,
 SUM(CASE WHEN move_type='ARRIVAL' THEN qty ELSE -qty END) pending FROM custody_movement GROUP BY arrival_line_id) m
ON m.arrival_line_id=a.arrival_line_id
WHERE m.returned>COALESCE(i.failed,0) OR m.pending<0;

-- Single dock, no inspection exemptions, no reversals.
CREATE VIEW v_inbound_errors AS
SELECT 'ARRIVED_QTY' rule_code,a.arrival_line_id entity_id
FROM arrival_line a LEFT JOIN (
 SELECT arrival_line_id,SUM(qty) q FROM custody_movement WHERE move_type='ARRIVAL' GROUP BY arrival_line_id
) m ON m.arrival_line_id=a.arrival_line_id
WHERE COALESCE(m.q,0)<>a.arrived_base_qty
UNION ALL
SELECT 'INSPECT_LIMIT',a.arrival_line_id FROM arrival_line a JOIN inspection i
 ON i.arrival_line_id=a.arrival_line_id AND i.status='ACTIVE'
GROUP BY a.arrival_line_id,a.arrived_base_qty HAVING SUM(i.pass_qty+i.fail_qty)>a.arrived_base_qty
UNION ALL
SELECT 'ACCEPT_LIMIT',i.inspection_id FROM inspection i JOIN receipt_line r ON r.inspection_id=i.inspection_id
GROUP BY i.inspection_id,i.status,i.pass_qty HAVING i.status<>'ACTIVE' OR SUM(r.confirmed_qty)>i.pass_qty
UNION ALL
SELECT 'RECEIPT_BASIS',r.receipt_line_id FROM receipt_line r
 JOIN receipt h ON h.receipt_id=r.receipt_id
 JOIN arrival_line a ON a.arrival_line_id=r.arrival_line_id JOIN arrival d ON d.arrival_id=a.arrival_id
 JOIN stock_slice s ON s.slice_id=r.slice_id JOIN work_event e ON e.event_id=r.event_id
 LEFT JOIN (SELECT receipt_line_id,SUM(qty) q FROM custody_movement WHERE move_type='ACCEPT' GROUP BY receipt_line_id) x
 ON x.receipt_line_id=r.receipt_line_id
 LEFT JOIN stock_ledger l ON l.event_id=r.event_id AND l.leg_no=1
WHERE r.inspection_id IS NULL OR e.event_type<>'RECEIPT' OR h.owner_id<>a.owner_id OR h.warehouse_id<>d.warehouse_id
 OR s.owner_id<>a.owner_id OR s.warehouse_id<>d.warehouse_id OR s.location_id<>d.dock_location_id
 OR a.actual_product_id IS NULL OR s.product_id<>a.actual_product_id OR s.lot_id<>a.lot_id
 OR (s.lot_id IS NULL AND a.lot_id IS NOT NULL) OR (s.lot_id IS NOT NULL AND a.lot_id IS NULL)
 OR COALESCE(x.q,0)<>r.confirmed_qty OR l.event_id IS NULL OR l.slice_id<>r.slice_id
 OR l.on_hand_delta<>r.confirmed_qty OR l.commitment_delta<>0
 OR EXISTS (SELECT 1 FROM stock_ledger z WHERE z.event_id=r.event_id AND z.leg_no<>1);
