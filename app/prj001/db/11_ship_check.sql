select * from v_ship_errors;
select * from v_invariant_errors;
select * from v_check_remaining order by check_id;
select s.shipment_no,u.seq_no,u.check_id,u.use_qty,e.source_key
from shipment s join ship_check_use u on s.shipment_id=u.shipment_id
join work_event e on e.event_id=s.event_id order by s.shipment_id,u.check_id;
select o.ext_order_no,o.status,l.line_no,l.request_qty,l.issued_qty,l.cancelled_qty
from outbound_order o join outbound_line l on l.outbound_id=o.outbound_id;
select slice_id,on_hand_qty,allocated_qty from stock_slice order by slice_id;
select * from v_availability;
