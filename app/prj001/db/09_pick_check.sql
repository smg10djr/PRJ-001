-- Run after test/oracle_pick.rb. Inspect the two journals independently.
SELECT t.task_no, t.status AS task_status, d.line_no, d.request_qty, d.completed_qty, d.status AS line_status
FROM warehouse_task t JOIN warehouse_task_line d ON d.task_id=t.task_id ORDER BY t.task_no,d.line_no;
SELECT e.source_key,l.leg_no,l.slice_id,l.commitment_id,l.qty_delta
FROM work_event e JOIN v_stock_ledger l ON e.event_id=l.event_id
WHERE e.event_type='PICK' ORDER BY e.source_key,l.leg_no;
SELECT e.source_key,x.leg_no,x.commitment_id,x.qty_delta
FROM work_event e JOIN v_stock_commitment_txn x ON e.event_id=x.event_id
WHERE e.event_type='PICK' ORDER BY e.source_key,x.leg_no;
SELECT slice_id,on_hand_qty,allocated_qty FROM stock_slice ORDER BY slice_id;
SELECT commitment_stage,open_qty FROM stock_commitment ORDER BY commitment_stage;
SELECT * FROM v_availability;
SELECT * FROM v_invariant_errors;
