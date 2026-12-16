-- SQLite prototype, EX-007. The runner installs this inside a transaction after preflight.
create unique index p03_no_lot on stock_slice(warehouse_id,owner_id,product_id,location_id,stock_status)
 where lot_id is null;
create unique index p03_pool on stock_commitment(outbound_line_id) where slice_id is null;
create index p03_active_hold on stock_hold(slice_id) where released_at is null;

create trigger p03_command_new before insert on command_receipt
when trim(new.source_system)='' or trim(new.request_key)='' or new.result_data is not null
begin select raise(abort,'P03_COMMAND'); end;

create trigger p03_command_finish before update on command_receipt
when old.result_data is not null or new.result_data is null or trim(new.result_data)=''
 or old.command_id is not new.command_id or old.source_system is not new.source_system
 or old.request_key is not new.request_key or old.payload_hash is not new.payload_hash
 or old.created_at is not new.created_at
begin select raise(abort,'P03_COMMAND_IMMUTABLE'); end;
create trigger p03_command_no_delete before delete on command_receipt
begin select raise(abort,'P03_COMMAND_IMMUTABLE'); end;

create trigger p03_event_new before insert on work_event
begin
 select raise(abort,'P03_EVENT_TYPE') where new.event_type not in
 ('RECEIPT','PUTAWAY','RESERVE','ALLOCATE','PICK','SHIP','HOLD','RELEASE_HOLD');
 select raise(abort,'P03_EVENT_DATE') where length(new.effective_date)<>10
 or date(new.effective_date,'+0 days') is not new.effective_date;
 select raise(abort,'P03_EVENT_CLOSED') where exists(select 1 from command_receipt
 where command_id=new.command_id and result_data is not null);
 select raise(abort,'P03_HOLD_LINK') where new.hold_id is not null and not exists
 (select 1 from stock_hold where hold_id=new.hold_id and released_at is null and hold_qty=abs(new.hold_qty_delta));
end;
create trigger p03_event_no_update before update on work_event
begin select raise(abort,'P03_EVENT_IMMUTABLE'); end;
create trigger p03_event_no_delete before delete on work_event
begin select raise(abort,'P03_EVENT_IMMUTABLE'); end;

create trigger p03_ledger_new before insert on stock_ledger
begin
 select raise(abort,'P03_LEDGER_CLOSED') where exists
 (select 1 from work_event e join command_receipt c using(command_id)
 where e.event_id=new.event_id and c.result_data is not null);
 select raise(abort,'P03_CLAIM_SLICE') where new.commitment_id is not null and not exists
 (select 1 from stock_commitment where commitment_id=new.commitment_id and slice_id is new.slice_id);
 select raise(abort,'P03_LEG_TYPE') where not exists
 (select 1 from work_event e where e.event_id=new.event_id and (
 (event_type='RECEIPT' and new.on_hand_delta>0 and new.commitment_delta=0 and new.commitment_id is null)
 or (event_type='PUTAWAY' and new.on_hand_delta<>0 and new.commitment_delta=0 and new.commitment_id is null)
 or (event_type='RESERVE' and new.on_hand_delta=0 and new.commitment_delta>0 and new.slice_id is null)
 or (event_type='ALLOCATE' and new.on_hand_delta=0 and
 ((new.slice_id is null and new.commitment_delta<0) or (new.slice_id is not null and new.commitment_delta>0)))
 or (event_type='PICK' and new.on_hand_delta=new.commitment_delta and new.on_hand_delta<>0)
 or (event_type='SHIP' and new.on_hand_delta=new.commitment_delta and new.on_hand_delta<0)));
end;
create trigger p03_ledger_no_update before update on stock_ledger
begin select raise(abort,'P03_LEDGER_IMMUTABLE'); end;
create trigger p03_ledger_no_delete before delete on stock_ledger
begin select raise(abort,'P03_LEDGER_IMMUTABLE'); end;

create trigger p03_slice_key before update on stock_slice
when new.slice_id is not old.slice_id or new.warehouse_id is not old.warehouse_id
 or new.owner_id is not old.owner_id or new.product_id is not old.product_id
 or new.location_id is not old.location_id or new.lot_id is not old.lot_id or new.stock_status is not old.stock_status
begin select raise(abort,'P03_SLICE_KEY'); end;
create trigger p03_claim_key before update on stock_commitment
when new.commitment_id is not old.commitment_id or new.outbound_line_id is not old.outbound_line_id
 or new.warehouse_id is not old.warehouse_id or new.owner_id is not old.owner_id or new.product_id is not old.product_id
 or new.slice_id is not old.slice_id or new.commitment_stage is not old.commitment_stage
begin select raise(abort,'P03_CLAIM_KEY'); end;
create trigger p03_hold_insert before insert on stock_hold
when trim(new.hold_reason)='' or new.released_at is not null or not exists
(select 1 from stock_slice s join location p using(location_id) where s.slice_id=new.slice_id
 and s.stock_status='AVAILABLE' and p.location_type='STORAGE'
 and s.on_hand_qty-s.allocated_qty >= new.hold_qty+
 (select coalesce(sum(hold_qty),0) from stock_hold where slice_id=new.slice_id and released_at is null))
begin select raise(abort,'P03_HOLD_LIMIT'); end;
create trigger p03_hold_update before update on stock_hold
when old.released_at is not null or new.released_at is null or new.hold_qty is not old.hold_qty
 or new.slice_id is not old.slice_id or new.hold_id is not old.hold_id or new.hold_reason is not old.hold_reason
 or not exists(select 1 from work_event where hold_id=new.hold_id and event_type='RELEASE_HOLD'
 and posted_at=new.released_at and hold_qty_delta=-old.hold_qty)
begin select raise(abort,'P03_HOLD_RELEASE'); end;
create trigger p03_hold_delete before delete on stock_hold
begin select raise(abort,'P03_HOLD_DELETE'); end;
create trigger p03_slice_free before update of on_hand_qty,allocated_qty on stock_slice
when new.allocated_qty+(select coalesce(sum(hold_qty),0) from stock_hold
 where slice_id=old.slice_id and released_at is null)>new.on_hand_qty
begin select raise(abort,'P03_SLICE_FREE'); end;

create trigger p03_move_new before insert on custody_movement when new.move_type not in ('ARRIVAL','ACCEPT','RETURN')
begin select raise(abort,'P03_MOVE_TYPE'); end;
create trigger p03_move_update before update of move_type on custody_movement when new.move_type not in ('ARRIVAL','ACCEPT','RETURN')
begin select raise(abort,'P03_MOVE_TYPE'); end;
create trigger p03_inspect_new before insert on inspection when new.status not in ('ACTIVE','VOID')
begin select raise(abort,'P03_INSPECTION'); end;
create trigger p03_inspect_update before update of status on inspection when new.status not in ('ACTIVE','VOID')
begin select raise(abort,'P03_INSPECTION'); end;

-- Reject non-numeric quantities that compare greater than zero under SQLite affinity.
create trigger p03_numeric_stock_avail_ctrl_insert before insert on stock_avail_ctrl
when typeof(new.unalloc_reserved_qty) not in ('real','integer')
begin select raise(abort,'P03_NUMBER'); end;
create trigger p03_numeric_stock_avail_ctrl_update before update on stock_avail_ctrl
when typeof(new.unalloc_reserved_qty) not in ('real','integer')
begin select raise(abort,'P03_NUMBER'); end;
create trigger p03_numeric_stock_slice_insert before insert on stock_slice
when typeof(new.on_hand_qty) not in ('real','integer') or typeof(new.allocated_qty) not in ('real','integer')
begin select raise(abort,'P03_NUMBER'); end;
create trigger p03_numeric_stock_slice_update before update on stock_slice
when typeof(new.on_hand_qty) not in ('real','integer') or typeof(new.allocated_qty) not in ('real','integer')
begin select raise(abort,'P03_NUMBER'); end;
create trigger p03_numeric_stock_commitment_insert before insert on stock_commitment
when typeof(new.open_qty) not in ('real','integer')
begin select raise(abort,'P03_NUMBER'); end;
create trigger p03_numeric_stock_commitment_update before update on stock_commitment
when typeof(new.open_qty) not in ('real','integer')
begin select raise(abort,'P03_NUMBER'); end;
create trigger p03_numeric_stock_hold_insert before insert on stock_hold
when typeof(new.hold_qty) not in ('real','integer')
begin select raise(abort,'P03_NUMBER'); end;
create trigger p03_numeric_work_event_insert before insert on work_event
when new.hold_qty_delta is not null and typeof(new.hold_qty_delta) not in ('real','integer')
begin select raise(abort,'P03_NUMBER'); end;
create trigger p03_numeric_stock_ledger_insert before insert on stock_ledger
when typeof(new.on_hand_delta) not in ('real','integer') or typeof(new.commitment_delta) not in ('real','integer')
begin select raise(abort,'P03_NUMBER'); end;
