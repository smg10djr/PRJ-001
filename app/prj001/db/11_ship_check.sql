SELECT * FROM v_ship_errors;
SELECT * FROM v_invariant_errors;
SELECT * FROM v_check_remaining ORDER BY check_id;
SELECT s.shipment_no,u.seq_no,u.check_id,u.use_qty,e.source_key
FROM shipment s JOIN ship_check_use u ON s.shipment_id=u.shipment_id
JOIN work_event e ON e.event_id=s.event_id ORDER BY s.shipment_id,u.check_id;
SELECT o.ext_order_no,o.status,l.line_no,l.request_qty,l.issued_qty,l.cancelled_qty
FROM outbound_order o JOIN outbound_line l ON l.outbound_id=o.outbound_id;
SELECT slice_id,on_hand_qty,allocated_qty FROM stock_slice ORDER BY slice_id;
SELECT * FROM v_availability;
