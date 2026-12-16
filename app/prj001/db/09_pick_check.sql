-- Inspect both projections after picking.
select t.task_no, t.status as task_status, d.line_no, d.request_qty, d.completed_qty, d.status as line_status
from warehouse_task t join warehouse_task_line d on d.task_id=t.task_id order by t.task_no,d.line_no;
select e.source_key,l.leg_no,l.slice_id,l.commitment_id,l.qty_delta
from work_event e join v_stock_ledger l on e.event_id=l.event_id
where e.event_type='PICK' order by e.source_key,l.leg_no;
select e.source_key,x.leg_no,x.commitment_id,x.qty_delta
from work_event e join v_stock_commitment_txn x on e.event_id=x.event_id
where e.event_type='PICK' order by e.source_key,x.leg_no;
select slice_id,on_hand_qty,allocated_qty from stock_slice order by slice_id;
select commitment_stage,open_qty from stock_commitment order by commitment_stage;
select * from v_availability;
select * from v_invariant_errors;
