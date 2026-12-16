select * from v_invariant_errors;
select * from v_availability;
select c.request_key,c.result_data,e.source_key,e.event_type,e.task_line_id,l.leg_no,l.slice_id,l.qty_delta
from command_receipt c left join work_event e on e.command_id=c.command_id
left join v_stock_ledger l on l.event_id=e.event_id order by c.request_key,l.leg_no;
select task_line_id, completed_qty, status from warehouse_task_line;
select arrival_line_id, sum(case when to_location_id=1 then qty else 0 end) -
sum(case when from_location_id=1 then qty else 0 end) as custody from custody_movement group by arrival_line_id;
select commitment_id, slice_id, commitment_stage, open_qty from stock_commitment;
select event_id,leg_no,commitment_id,qty_delta from v_stock_commitment_txn order by event_id,leg_no;
