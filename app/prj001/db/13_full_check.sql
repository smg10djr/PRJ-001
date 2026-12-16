select * from v_inbound_errors;
select * from v_restriction_errors;
select * from v_invariant_errors;
select * from v_ship_errors;
select * from v_availability;
select h.hold_id,h.slice_id,h.hold_qty,h.hold_reason,h.released_at,
       e.source_key,e.event_type,e.hold_qty_delta,e.posted_at
from stock_hold h join work_event e on e.hold_id=h.hold_id order by e.event_id;
select move_type,arrival_line_id,from_location_id,to_location_id,qty from custody_movement order by custody_move_id;
select (select count(*) from work_event) as events,
       (select count(*) from stock_ledger) as legs,
       (select count(*) from v_stock_commitment_txn) as claim_changes,
       (select count(*) from command_receipt) as commands,
       (select count(*) from be_doc_request) as documents;
