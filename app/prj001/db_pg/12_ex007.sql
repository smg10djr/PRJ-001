-- PRJ-001 P07-A | PostgreSQL 16 copy of db/12_ex007.sql. No change was needed (checked by test_pg).
-- After 01,02,03_masters,07,10 on a new empty lab before any scenario.
alter table party add party_code text;
alter table party add name text;
alter table product add product_code text;
alter table product add base_uom text;
alter table product add name text;
alter table warehouse add warehouse_code text;
alter table location add allocatable text;
alter table lot add lot_no text;
update party set party_code='O1',name='A사(화주)' where party_id=1;
insert into party (party_id,party_code,name) values (2,'B1','고객 B');
insert into party (party_id,party_code,name) values (3,'V1','공급업체');
update product set product_code='NB01',base_uom='EA',name='노트북' where product_id=1;
update warehouse set warehouse_code='W1' where warehouse_id=1;
update location set allocatable=case when location_type='STORAGE' then 'Y' else 'N' end;
update lot set lot_no='LOT001' where lot_id=1;
create view v_restriction_errors as
select 'HOLD_HISTORY' rule_code,h.hold_id entity_id
from stock_hold h left join work_event a on a.hold_id=h.hold_id and a.event_type='HOLD'
left join work_event r on r.hold_id=h.hold_id and r.event_type='RELEASE_HOLD'
where a.event_id is null or a.hold_qty_delta<>h.hold_qty
 or (h.released_at is null and r.event_id is not null)
 or (h.released_at is not null and (r.event_id is null or r.hold_qty_delta<>-h.hold_qty or r.posted_at<>h.released_at or r.effective_date<a.effective_date))
union all
select 'HOLD_POSTING',e.event_id from work_event e where e.hold_id is not null and
 (exists (select 1 from stock_ledger l where l.event_id=e.event_id)
 or exists (select 1 from v_stock_commitment_txn t where t.event_id=e.event_id))
union all
select 'RETURN_LIMIT',a.arrival_line_id from arrival_line a
left join (select arrival_line_id,sum(fail_qty) failed from inspection where status='ACTIVE' group by arrival_line_id) i
on i.arrival_line_id=a.arrival_line_id
left join (select arrival_line_id,sum(case when move_type='RETURN' then qty else 0 end) returned,
 sum(case when move_type='ARRIVAL' then qty else -qty end) pending from custody_movement group by arrival_line_id) m
on m.arrival_line_id=a.arrival_line_id
where round(m.returned-coalesce(i.failed,0),3)>0 or round(m.pending,3)<0;

-- Single dock, no inspection exemptions, no reversals.
create view v_inbound_errors as
select 'ARRIVED_QTY' rule_code,a.arrival_line_id entity_id
from arrival_line a left join (
 select arrival_line_id,sum(qty) q from custody_movement where move_type='ARRIVAL' group by arrival_line_id
) m on m.arrival_line_id=a.arrival_line_id
where round(coalesce(m.q,0)-a.arrived_base_qty,3)<>0
union all
select 'INSPECT_LIMIT',a.arrival_line_id from arrival_line a join inspection i
 on i.arrival_line_id=a.arrival_line_id and i.status='ACTIVE'
group by a.arrival_line_id,a.arrived_base_qty having round(sum(i.pass_qty+i.fail_qty)-a.arrived_base_qty,3)>0
union all
select 'ACCEPT_LIMIT',i.inspection_id from inspection i join receipt_line r on r.inspection_id=i.inspection_id
group by i.inspection_id,i.status,i.pass_qty having i.status<>'ACTIVE' or round(sum(r.confirmed_qty)-i.pass_qty,3)>0
union all
select 'RECEIPT_BASIS',r.receipt_line_id from receipt_line r
 join receipt h on h.receipt_id=r.receipt_id
 join arrival_line a on a.arrival_line_id=r.arrival_line_id join arrival d on d.arrival_id=a.arrival_id
 join stock_slice s on s.slice_id=r.slice_id join work_event e on e.event_id=r.event_id
 left join (select receipt_line_id,sum(qty) q from custody_movement where move_type='ACCEPT' group by receipt_line_id) x
 on x.receipt_line_id=r.receipt_line_id
 left join stock_ledger l on l.event_id=r.event_id and l.leg_no=1
where r.inspection_id is null or e.event_type<>'RECEIPT' or h.owner_id<>a.owner_id or h.warehouse_id<>d.warehouse_id
 or s.owner_id<>a.owner_id or s.warehouse_id<>d.warehouse_id or s.location_id<>d.dock_location_id
 or a.actual_product_id is null or s.product_id<>a.actual_product_id or s.lot_id<>a.lot_id
 or (s.lot_id is null and a.lot_id is not null) or (s.lot_id is not null and a.lot_id is null)
 or round(coalesce(x.q,0)-r.confirmed_qty,3)<>0 or l.event_id is null or l.slice_id<>r.slice_id
 or l.on_hand_delta<>r.confirmed_qty or l.commitment_delta<>0
 or exists (select 1 from stock_ledger z where z.event_id=r.event_id and z.leg_no<>1);
