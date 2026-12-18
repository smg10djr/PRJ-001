-- PRJ-001 P07-A | PostgreSQL 16 translation of db/10_shipping.sql. Types only.
-- New lab. Original check and shipment-use quantities remain immutable. One shipment line per command.
create table outbound_check (
 check_id bigint primary key, commitment_id bigint not null references stock_commitment(commitment_id),
 pass_qty numeric(18,3) not null, fail_qty numeric(18,3) not null, status text not null,
 check(pass_qty>=0 and fail_qty>=0 and pass_qty+fail_qty>0), unique(check_id,commitment_id));
create index ix_outcheck_claim on outbound_check(commitment_id,status,check_id);
create table shipment (
 confirmed_at timestamptz default current_timestamp not null,
 shipment_id bigint primary key, outbound_id bigint not null references outbound_order(outbound_id),
 event_id bigint not null unique references work_event(event_id), shipment_no text not null unique,
 status text not null, unique(shipment_id,outbound_id));
create table shipment_line (
 shipment_id bigint not null, seq_no bigint not null, outbound_id bigint not null,
 outbound_line_id bigint not null, commitment_id bigint not null, slice_id bigint not null,
 ship_qty numeric(18,3) not null check(ship_qty>0), primary key(shipment_id,seq_no),
 unique(shipment_id,seq_no,commitment_id),
 foreign key(shipment_id,outbound_id) references shipment(shipment_id,outbound_id),
 foreign key(outbound_line_id,outbound_id) references outbound_line(outbound_line_id,outbound_id),
 foreign key(commitment_id,outbound_line_id,slice_id) references stock_commitment(commitment_id,outbound_line_id,slice_id));
create index ix_ship_line_order on shipment_line(outbound_line_id);
create table ship_check_use (
 shipment_id bigint not null, seq_no bigint not null, check_id bigint not null,
 commitment_id bigint not null, use_qty numeric(18,3) not null check(use_qty>0),
 primary key(shipment_id,seq_no,check_id),
 foreign key(shipment_id,seq_no,commitment_id) references shipment_line(shipment_id,seq_no,commitment_id),
 foreign key(check_id,commitment_id) references outbound_check(check_id,commitment_id));
create index ix_use_check on ship_check_use(check_id);
create table check_action (
 event_id bigint not null references work_event(event_id),
 check_id bigint not null references outbound_check(check_id),
 action text not null check(action in ('PASS','DAMAGE','WRONG_PICK','MISSING','VOID_PASS')),
 qty numeric(18,3) not null check(qty>0), evidence_id bigint, manager_id bigint,
 check(action='VOID_PASS' or (evidence_id is not null and manager_id is not null)),
 primary key(event_id,check_id));
create view v_check_remaining as
 select c.check_id,c.commitment_id,c.status,c.pass_qty,
 round(c.fail_qty-coalesce(a.resolved,0),3) fail_qty,coalesce(u.used_qty,0) used_qty,
 round(c.pass_qty+coalesce(a.passed,0)-coalesce(a.voided,0)-coalesce(u.used_qty,0),3) remaining_qty
 from outbound_check c left join
 (select check_id,sum(case when action='PASS' then qty else 0 end) passed,
 sum(case when action='VOID_PASS' then qty else 0 end) voided,
 sum(case when action<>'VOID_PASS' then qty else 0 end) resolved
 from check_action group by check_id) a on a.check_id=c.check_id left join
 (select check_id,sum(use_qty) used_qty from ship_check_use group by check_id) u on u.check_id=c.check_id;
create view v_ship_errors as
 select 'CHECK_LIMIT' rule_code,check_id entity_id from v_check_remaining where remaining_qty<0 or fail_qty<0
 union all
 select 'CHECK_USE',l.shipment_id from shipment_line l left join
 (select shipment_id,seq_no,sum(use_qty) q from ship_check_use group by shipment_id,seq_no) u
 on u.shipment_id=l.shipment_id and u.seq_no=l.seq_no where round(l.ship_qty-coalesce(u.q,0),3)<>0
 union all
 select 'ISSUED',o.outbound_line_id from outbound_line o left join
 (select outbound_line_id,sum(ship_qty) q from shipment_line group by outbound_line_id) s
 on s.outbound_line_id=o.outbound_line_id where round(o.issued_qty-coalesce(s.q,0),3)<>0;
