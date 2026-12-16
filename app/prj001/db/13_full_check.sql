SELECT * FROM v_inbound_errors;
SELECT * FROM v_restriction_errors;
SELECT * FROM v_invariant_errors;
SELECT * FROM v_ship_errors;
SELECT * FROM v_availability;
SELECT h.hold_id,h.slice_id,h.hold_qty,h.hold_reason,h.released_at,
       e.source_key,e.event_type,e.hold_qty_delta,e.posted_at
FROM stock_hold h JOIN work_event e ON e.hold_id=h.hold_id ORDER BY e.event_id;
SELECT move_type,arrival_line_id,from_location_id,to_location_id,qty FROM custody_movement ORDER BY custody_move_id;
SELECT (SELECT COUNT(*) FROM work_event) AS events,
       (SELECT COUNT(*) FROM stock_ledger) AS legs,
       (SELECT COUNT(*) FROM v_stock_commitment_txn) AS claim_changes,
       (SELECT COUNT(*) FROM command_receipt) AS commands,
       (SELECT COUNT(*) FROM be_doc_request) AS documents FROM dual;
