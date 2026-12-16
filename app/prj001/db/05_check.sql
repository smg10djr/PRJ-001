SELECT * FROM v_invariant_errors;
SELECT * FROM v_availability;
SELECT c.request_key,c.result_data,e.source_key,e.event_type,e.task_line_id,l.leg_no,l.slice_id,l.qty_delta
FROM command_receipt c LEFT JOIN work_event e ON e.command_id=c.command_id
LEFT JOIN v_stock_ledger l ON l.event_id=e.event_id ORDER BY c.request_key,l.leg_no;
SELECT task_line_id, completed_qty, status FROM warehouse_task_line;
SELECT arrival_line_id, SUM(CASE WHEN to_location_id=1 THEN qty ELSE 0 END) -
SUM(CASE WHEN from_location_id=1 THEN qty ELSE 0 END) AS custody FROM custody_movement GROUP BY arrival_line_id;
SELECT commitment_id, slice_id, commitment_stage, open_qty FROM stock_commitment;
SELECT event_id,leg_no,commitment_id,qty_delta FROM v_stock_commitment_txn ORDER BY event_id,leg_no;
