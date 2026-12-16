-- Read-only. Any returned row blocks installation. Also run PRAGMA foreign_key_check.
select 'DUP_SLICE' problem,min(slice_id) example_id,count(*) n
 from stock_slice where lot_id is null group by warehouse_id,owner_id,product_id,location_id,stock_status having count(*)>1
union all
select 'DUP_POOL',min(commitment_id),count(*) from stock_commitment
 where slice_id is null group by outbound_line_id having count(*)>1
union all
select 'BAD_EVENT',event_id,1 from work_event where
 event_type not in ('RECEIPT','PUTAWAY','RESERVE','ALLOCATE','PICK','SHIP','HOLD','RELEASE_HOLD')
 or date(effective_date,'+0 days') is not effective_date or length(effective_date)<>10
union all
select 'BAD_SLICE',l.event_id,l.leg_no from stock_ledger l join stock_commitment c using(commitment_id)
 where c.slice_id is not l.slice_id
union all
select 'BAD_MOVE',custody_move_id,1 from custody_movement where move_type not in ('ARRIVAL','ACCEPT','RETURN')
union all
select 'BAD_INSPECTION',inspection_id,1 from inspection where status not in ('ACTIVE','VOID')
union all
select 'BAD_REQUEST',command_id,1 from command_receipt where trim(request_key)='' or trim(source_system)='' or result_data is null
union all
select 'BAD_HOLD',hold_id,1 from stock_hold where trim(hold_reason)=''
union all
select rule_code,entity_id,1 from v_invariant_errors
union all select 'BAD_NUMBER_stock_avail_ctrl',product_id,1 from stock_avail_ctrl where (unalloc_reserved_qty is not null and typeof(unalloc_reserved_qty) not in ('real','integer'))
union all select 'BAD_NUMBER_stock_slice',slice_id,1 from stock_slice where (on_hand_qty is not null and typeof(on_hand_qty) not in ('real','integer')) or (allocated_qty is not null and typeof(allocated_qty) not in ('real','integer'))
union all select 'BAD_NUMBER_stock_commitment',commitment_id,1 from stock_commitment where (open_qty is not null and typeof(open_qty) not in ('real','integer'))
union all select 'BAD_NUMBER_stock_hold',hold_id,1 from stock_hold where (hold_qty is not null and typeof(hold_qty) not in ('real','integer'))
union all select 'BAD_NUMBER_work_event',event_id,1 from work_event where (hold_qty_delta is not null and typeof(hold_qty_delta) not in ('real','integer'))
union all select 'BAD_NUMBER_stock_ledger',event_id,1 from stock_ledger where (on_hand_delta is not null and typeof(on_hand_delta) not in ('real','integer')) or (commitment_delta is not null and typeof(commitment_delta) not in ('real','integer'));
