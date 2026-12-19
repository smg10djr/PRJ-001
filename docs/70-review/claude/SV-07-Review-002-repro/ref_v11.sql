-- Independent reference of SV-07 V1.1 contract (scratch schema sv07r in the review DB only; not a migration)
drop schema if exists sv07r cascade; create schema sv07r;
-- 16-byte candidate digest: two order-independent 64-bit sums of per-row hashes (seed 0 and 1)
create function sv07r.h16(q text) returns table(n bigint, h bytea) language plpgsql as $f$
declare a numeric; b numeric; c bigint; m numeric:=18446744073709551616; hi numeric:=9223372036854775808;
begin
 execute format($q$select count(*),coalesce(sum(hashtextextended(r,0)::numeric),0),coalesce(sum(hashtextextended(r,1)::numeric),0) from
  (select concat_ws('|',slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision) r from %s) x$q$, q) into c,a,b;
 a:=((a % m)+m)%m; b:=((b % m)+m)%m; if a>=hi then a:=a-m; end if; if b>=hi then b:=b-m; end if;
 return query select c, int8send(a::bigint)||int8send(b::bigint);
end $f$;
create function sv07r.sha_ser(q text) returns bytea language plpgsql as $f$
declare r bytea; begin
 execute format($q$select sha256(convert_to(coalesce(string_agg(concat_ws('|',slice_id,(opening_qty*1000)::bigint,(receipt_qty*1000)::bigint,(shipment_qty*1000)::bigint,(move_in_qty*1000)::bigint,(move_out_qty*1000)::bigint,(adjust_in_qty*1000)::bigint,(adjust_out_qty*1000)::bigint,(closing_qty*1000)::bigint,(allocated_qty*1000)::bigint,(hold_qty*1000)::bigint),E'\n' order by slice_id),''),'UTF8')) from %s$q$,q) into r; return r; end $f$;
create function sv07r.sums(q text) returns text language plpgsql as $f$
declare r text; begin
 execute format($q$select concat_ws('/',count(*),sum(opening_qty),sum(receipt_qty),sum(shipment_qty),sum(move_in_qty),sum(move_out_qty),sum(adjust_in_qty),sum(adjust_out_qty),sum(closing_qty),sum(allocated_qty),sum(hold_qty)) from %s$q$,q) into r; return r; end $f$;

create function sv07r.close_day(d date) returns bigint language plpgsql as $f$
declare ms date:=date_trunc('month',d)::date; pm date:=(date_trunc('month',d)-interval '1 month')::date; r record; n bigint; h bytea; unm int; bad int; v bigint;
begin
 select * into r from be_period where business_day=d for update;               -- D gate only
 if r.business_day is null then raise exception 'PERIOD_MISSING'; end if;
 if r.status='CLOSED' and r.day_verified_at is not null then                   -- idempotent re-run: verify existing result, never re-insert
   select * into n,h from sv07r.h16(format('stock_daily where business_day=%L',d));
   if n=r.day_rows and h=r.day_digest then return n; else raise exception 'CLOSED_RESULT_MISMATCH'; end if; end if;
 if (select count(*) from be_period p where p.business_day>=ms and p.business_day<d and p.day_verified_at is not null)<>(d-ms) then raise exception 'PRIOR_DAY_UNVERIFIED_OR_MISSING'; end if;
 if d=ms and exists(select 1 from be_period p where p.business_day=ms-1 and p.month_verified_at is null) then raise exception 'PRIOR_MONTH_UNCONFIRMED'; end if;
 select count(*) into unm from work_event e join stock_ledger l using(event_id) where e.effective_date=d and l.on_hand_delta<>0
   and e.event_type not in ('RECEIPT','SHIP','PUTAWAY','PICK','PICK_RETURN','ADJUST_OUT','ADJUST_IN','SHORTAGE_COUNT','CHECK_DISPOSE');
 if unm>0 then raise exception 'UNMAPPED_EVENT_TYPE'; end if;
 v:=r.day_rev; delete from stock_daily where business_day=d;
 insert into stock_daily(business_day,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
 with flow as (
  select l.slice_id,
   sum(l.on_hand_delta) filter (where e.event_type in ('RECEIPT') and l.on_hand_delta>0) receipt,
   sum(-l.on_hand_delta) filter (where e.event_type='SHIP' and l.on_hand_delta<0) shipment,
   sum(l.on_hand_delta) filter (where e.event_type in ('PUTAWAY','PICK','PICK_RETURN') and l.on_hand_delta>0) move_in,
   sum(-l.on_hand_delta) filter (where e.event_type in ('PUTAWAY','PICK','PICK_RETURN') and l.on_hand_delta<0) move_out,
   sum(l.on_hand_delta) filter (where e.event_type in ('SHORTAGE_COUNT','CHECK_DISPOSE','ADJUST_IN') and l.on_hand_delta>0) adj_in,
   sum(-l.on_hand_delta) filter (where e.event_type in ('ADJUST_OUT','SHORTAGE_COUNT','CHECK_DISPOSE') and l.on_hand_delta<0) adj_out,
   coalesce(sum(l.commitment_delta),0) alloc_delta, 0::numeric hold_delta
  from work_event e join stock_ledger l on l.event_id=e.event_id where e.effective_date=d and l.slice_id is not null group by l.slice_id
  union all
  select h.slice_id,null,null,null,null,null,null,0,sum(e.hold_qty_delta)
  from work_event e join stock_hold h on h.hold_id=e.hold_id where e.effective_date=d and e.event_type in ('HOLD','RELEASE_HOLD') group by h.slice_id),
 f as (select slice_id,sum(receipt) receipt,sum(shipment) shipment,sum(move_in) move_in,sum(move_out) move_out,sum(adj_in) adj_in,sum(adj_out) adj_out,sum(alloc_delta) alloc_delta,sum(hold_delta) hold_delta from flow group by slice_id)
 select d,f.slice_id,coalesce(pd.closing_qty,m.closing_qty,case when s.first_business_day>=ms then 0 end),
  coalesce(receipt,0),coalesce(shipment,0),coalesce(move_in,0),coalesce(move_out,0),coalesce(adj_in,0),coalesce(adj_out,0),
  coalesce(pd.closing_qty,m.closing_qty,0)+coalesce(receipt,0)-coalesce(shipment,0)+coalesce(move_in,0)-coalesce(move_out,0)+coalesce(adj_in,0)-coalesce(adj_out,0),
  coalesce(pd.allocated_qty,m.allocated_qty,0)+alloc_delta,coalesce(pd.hold_qty,m.hold_qty,0)+hold_delta,v
 from f join stock_slice s on s.slice_id=f.slice_id
 left join lateral (select x.closing_qty,x.allocated_qty,x.hold_qty from stock_daily x where x.slice_id=f.slice_id and x.business_day>=ms and x.business_day<d order by x.business_day desc limit 1) pd on true
 left join stock_monthly m on m.business_ym=pm and m.slice_id=f.slice_id;
 -- V1.1 section 5 query 1 (single statement: live balance minus later ledger) + independent key-set both ways
 with future as (select l.slice_id,sum(l.on_hand_delta) h,sum(l.commitment_delta) a from work_event e join stock_ledger l using(event_id)
   where e.effective_date>d and l.slice_id is not null group by 1),
 expected as (select s.slice_id,s.on_hand_qty-coalesce(f.h,0) h,s.allocated_qty-coalesce(f.a,0) a from stock_slice s left join future f using(slice_id)
   where s.first_business_day<=d or (s.first_business_day is null and exists(select 1 from stock_monthly m where m.slice_id=s.slice_id and m.business_ym=pm)))
 select count(*) into bad from (select dd.slice_id from stock_daily dd left join expected x using(slice_id) where dd.business_day=d and
   (x.slice_id is null or (dd.closing_qty,dd.allocated_qty) is distinct from (x.h,x.a))) q;
 if bad>0 then raise exception 'TIE_CHECK_FAILED (% rows)',bad; end if;
 select count(*) into bad from (
  (select l.slice_id from work_event e join stock_ledger l using(event_id) where e.effective_date=d and l.slice_id is not null and (l.on_hand_delta<>0 or l.commitment_delta<>0)
   union select h.slice_id from work_event e join stock_hold h on h.hold_id=e.hold_id where e.effective_date=d except select slice_id from stock_daily where business_day=d)
  union all (select slice_id from stock_daily where business_day=d except
   (select l.slice_id from work_event e join stock_ledger l using(event_id) where e.effective_date=d and l.slice_id is not null and (l.on_hand_delta<>0 or l.commitment_delta<>0)
    union select h.slice_id from work_event e join stock_hold h on h.hold_id=e.hold_id where e.effective_date=d))) z;
 if bad>0 then raise exception 'KEYSET_CHECK_FAILED (% keys)',bad; end if;
 select * into n,h from sv07r.h16(format('stock_daily where business_day=%L',d));
 update be_period set status='CLOSED',day_verified_at=now(),day_rows=n,day_digest=h where business_day=d;
 return n;
end $f$;

create function sv07r.close_month(ms date) returns bigint language plpgsql as $f$
declare me date:=(ms+interval '1 month')::date-1; pm date:=(ms-interval '1 month')::date; bad int; n bigint; h bytea; m record; mr bigint;
begin
 select month_rev into mr from be_period where business_day=me for update;     -- month-end gate only
 if mr is null then raise exception 'PERIOD_MISSING'; end if;
 select count(*) into bad from generate_series(ms,me,interval '1 day') g(d) left join be_period p on p.business_day=g.d::date where p.business_day is null or p.status<>'CLOSED' or p.day_verified_at is null;
 if bad>0 then raise exception 'DAYS_NOT_VERIFIED (%)',bad; end if;
 for m in select p.business_day,p.day_rows,p.day_digest,p.day_rev from be_period p where p.business_day between ms and me order by 1 loop
   select * into n,h from sv07r.h16(format('stock_daily where business_day=%L',m.business_day));
   if n<>m.day_rows or h<>m.day_digest then raise exception 'DAY_DIGEST_MISMATCH %',m.business_day; end if;
   if exists(select 1 from stock_daily where business_day=m.business_day and revision<>m.day_rev) then raise exception 'DAY_REVISION_MISMATCH %',m.business_day; end if;
 end loop;
 delete from stock_monthly where business_ym=ms;
 insert into stock_monthly(business_ym,slice_id,opening_qty,receipt_qty,shipment_qty,move_in_qty,move_out_qty,adjust_in_qty,adjust_out_qty,closing_qty,allocated_qty,hold_qty,revision)
 with agg as (select slice_id,sum(receipt_qty) r,sum(shipment_qty) s,sum(move_in_qty) mi,sum(move_out_qty) mo,sum(adjust_in_qty) ai,sum(adjust_out_qty) ao from stock_daily where business_day between ms and me group by 1),
 last as (select distinct on (slice_id) slice_id,closing_qty,allocated_qty,hold_qty from stock_daily where business_day between ms and me order by slice_id,business_day desc)
 select ms,s.slice_id,coalesce(pm_.closing_qty,case when s.first_business_day>=ms then 0 end),coalesce(a.r,0),coalesce(a.s,0),coalesce(a.mi,0),coalesce(a.mo,0),coalesce(a.ai,0),coalesce(a.ao,0),
  coalesce(l.closing_qty,pm_.closing_qty,0),coalesce(l.allocated_qty,pm_.allocated_qty,0),coalesce(l.hold_qty,pm_.hold_qty,0),mr
 from stock_slice s left join stock_monthly pm_ on pm_.business_ym=pm and pm_.slice_id=s.slice_id left join agg a on a.slice_id=s.slice_id left join last l on l.slice_id=s.slice_id
 where s.first_business_day is null or s.first_business_day<=me;
 -- V1.1 section 5 query 2 (both directions) + flow totals daily vs monthly
 select count(*) into bad from ((select slice_id from stock_slice where first_business_day is null or first_business_day<=me except select slice_id from stock_monthly where business_ym=ms)
   union all (select slice_id from stock_monthly where business_ym=ms except select slice_id from stock_slice where first_business_day is null or first_business_day<=me)) z;
 if bad>0 then raise exception 'MONTH_KEYSET_CHECK_FAILED (% keys)',bad; end if;
 select count(*) into bad from (select 1 from (select sum(receipt_qty) r,sum(shipment_qty) s,sum(move_in_qty) mi,sum(move_out_qty) mo,sum(adjust_in_qty) ai,sum(adjust_out_qty) ao from stock_daily where business_day between ms and me) a,
   (select sum(receipt_qty) r,sum(shipment_qty) s,sum(move_in_qty) mi,sum(move_out_qty) mo,sum(adjust_in_qty) ai,sum(adjust_out_qty) ao from stock_monthly where business_ym=ms) b
   where (a.r,a.s,a.mi,a.mo,a.ai,a.ao) is distinct from (b.r,b.s,b.mi,b.mo,b.ai,b.ao)) z;
 if bad>0 then raise exception 'FLOW_TOTAL_MISMATCH'; end if;
 select * into n,h from sv07r.h16(format('stock_monthly where business_ym=%L',ms));
 update be_period set month_verified_at=now(),month_rows=n,month_digest=h where business_day=me;
 return n;
end $f$;
