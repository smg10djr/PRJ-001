-- Every query must return zero rows on committed valid data. Initial scope only.
select e.event_id,e.event_type from work_event e
 where (e.event_type in ('RESERVE','UNRESERVE','ALLOCATE','DEALLOCATE','HOLD','RELEASE_HOLD') and exists(select 1 from v_stock_ledger l where l.event_id=e.event_id))
 or (e.event_type in ('RECEIPT','PUTAWAY','MOVE','PICK','SHIP','ADJUST_IN','ADJUST_OUT','RETURN_TO_STOCK') and not exists(select 1 from v_stock_ledger l where l.event_id=e.event_id))
 or (e.event_type in ('RESERVE','UNRESERVE','ALLOCATE','DEALLOCATE','PICK','SHIP') and not exists(select 1 from v_stock_commitment_txn t where t.event_id=e.event_id));
select h.hold_id from stock_hold h left join work_event e on e.hold_id=h.hold_id
 group by h.hold_id,h.hold_qty,h.released_at
 having sum(case when e.event_type='HOLD' and e.hold_qty_delta=h.hold_qty then 1 else 0 end)<>1
 or sum(case when e.event_type='RELEASE_HOLD' and e.posted_at=h.released_at and e.hold_qty_delta=-h.hold_qty then 1 else 0 end)<>case when h.released_at is null then 0 else 1 end
 or sum(case when e.event_type='RELEASE_HOLD' then 1 else 0 end)<>case when h.released_at is null then 0 else 1 end
 or coalesce(sum(e.hold_qty_delta),0)<>case when h.released_at is null then h.hold_qty else 0 end;
select * from v_invariant_errors;

-- NULL-safe ledger/commitment slice consistency; composite FK skips NULL component.
select l.event_id,l.leg_no from stock_ledger l join stock_commitment c on c.commitment_id=l.commitment_id
 where l.slice_id<>c.slice_id or (l.slice_id is null and c.slice_id is not null) or (l.slice_id is not null and c.slice_id is null);
-- For initial normal cases, forbid unrelated commitment changes and physical/commitment mismatch.
select l.event_id,l.leg_no from stock_ledger l join work_event e on e.event_id=l.event_id
 where (e.event_type in ('RECEIPT','PUTAWAY','MOVE','ADJUST_IN','ADJUST_OUT','HOLD','RELEASE_HOLD') and l.commitment_delta<>0)
 or (e.event_type in ('PICK','SHIP') and l.on_hand_delta<>l.commitment_delta)
 or e.event_type in ('HOLD','RELEASE_HOLD');
-- Service must also enforce per order, K, lot, source/destination, state, sign and authorization; these queries are diagnostics not sufficient enforcement.
