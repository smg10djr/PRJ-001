-- usage: -v day=2026-12-15 -v mode=wide|hot -v base=0 ; 1.0M physical legs + 200k allocation legs
\timing on
insert into command_receipt(command_id,source_system,request_key,payload_hash) select :base+g,'T','r'||(:base+g),'h' from generate_series(1,1050000) g;
insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date)
 select :base+g,:base+g,'e'||(:base+g),'h',
  case when g<=600000 then 'RECEIPT' when g<=700000 then 'ADJUST_OUT' when g<=850000 then 'PUTAWAY' else 'ALLOCATE' end, date :'day'
 from generate_series(1,1050000) g;
create or replace function pg_temp.sl(n bigint, m text) returns bigint language sql immutable as
 $$ select case when m='wide' then ((n*7919) % 5000000)+1 else (n % 10000)+1 end $$;
insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta)
 select :base+g,1,pg_temp.sl(g,:'mode'),case when g<=600000 then 1 else -1 end from generate_series(1,850000) g;
insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta)
 select :base+g,2,pg_temp.sl(g+1000000,:'mode'),1 from generate_series(700001,850000) g;
insert into stock_ledger(event_id,leg_no,slice_id,commitment_id,on_hand_delta,commitment_delta,reason_code,commitment_recorded_at)
 select :base+g,1,(g-850000)*25,(g-850000)*25,0,1,'A',now() from generate_series(850001,1050000) g;
analyze command_receipt; analyze work_event; analyze stock_ledger;
select count(*) ledger_rows, count(*) filter (where on_hand_delta<>0) physical_legs, count(*) filter (where commitment_delta<>0) alloc_legs, count(distinct slice_id) slices from stock_ledger l join work_event e using(event_id) where e.effective_date=date :'day';
