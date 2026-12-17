# P05 review: cost of OutboundChanges#check_totals versus ledger history length.
# Net-zero synthetic legs (+1/-1) are added to one storage slice (S) or one allocated
# commitment (C) so every invariant stays true. SQLite memory DB, single process.
# Run: cd app/prj001 && LANG=C.UTF-8 ruby ../labs/review_p05/bench_history.rb
require_relative "../../prj001/test/full_setup"
include FullSetup
include BusinessEngine
ALLOW=->(_,s){s=={warehouse_id:1,owner_id:1,product_id:1}}

def build(n,kind)
  boot_lab
  @lab.run(11)                                   # reserve 80, allocate 80 on slice 2
  claim=@lab.results[11]["commitment_id"]
  if n>0
    @db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES(900000,'BENCH','H','h','{}')")
    @db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) VALUES(900000,900000,'BENCH:H','h','PUTAWAY','2026-12-15')")
    cols=kind==:slice ? "2,NULL,CASE WHEN x%2=1 THEN 1 ELSE -1 END,0" : "2,#{claim},0,CASE WHEN x%2=1 THEN 1 ELSE -1 END"
    @db.execute("WITH RECURSIVE s(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM s WHERE x<#{n}) "\
      "INSERT INTO stock_ledger(event_id,leg_no,slice_id,commitment_id,on_hand_delta,commitment_delta,commitment_recorded_at) SELECT 900000,x,#{cols},#{kind==:slice ? 'NULL' : 'CURRENT_TIMESTAMP'} FROM s")
  end
  raise "dirty" unless @db.select_value("SELECT COUNT(*) FROM v_invariant_errors").to_i.zero?
  claim
end

def time_ms
  t=Process.clock_gettime(Process::CLOCK_MONOTONIC); yield
  (Process.clock_gettime(Process::CLOCK_MONOTONIC)-t)*1000
end

puts "|history|kind|STOCK_DEALLOCATE 10 (median of 5, ms)|SQL statements per command|"
puts "|---:|---|---:|---:|"
[0,100_000,1_000_000].each do |n|
  [:slice,:claim].each do |kind|
    next if n.zero? && kind==:claim
    claim=build(n,kind)
    sqls=0
    counter=->(*a){ sqls+=1 unless a.last[:name]=="SCHEMA" }
    times=(1..5).map do |i|
      sqls=0
      ActiveSupport::Notifications.subscribed(counter,"sql.active_record") do
        time_ms do
          Executor.call("STOCK_DEALLOCATE",{request_key:"D#{i}",source_id:"D#{i}",effective_date:"2026-12-15",
            outbound_line_id:@lab.results[9]["line_ids"].first,commitment_id:claim,release_qty:10},authorize:ALLOW)
        end
      end
    end
    puts "|#{n}|#{n.zero? ? '-' : kind}|#{format('%.1f',times.sort[2])}|#{sqls}|"
  end
end
