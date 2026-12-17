# SQLite only. Per-step SQL statements and cost growth with history on hub slices/commitments.
require "bundler/setup"
require "minitest"
$LOAD_PATH.unshift "/tmp/r2/app/test"
require "/tmp/r2/app/lib/business_engine"
require "full_setup"
include FullSetup
$eng=[0,0.0]
module CountCalls
  def call(*a,**k)
    n=0; sub=ActiveSupport::Notifications.subscribe("sql.active_record"){|*,p| n+=1 unless p[:name]=="SCHEMA"}
    t=Process.clock_gettime(Process::CLOCK_MONOTONIC)
    super
  ensure
    $eng[0]+=n; $eng[1]+=(Process.clock_gettime(Process::CLOCK_MONOTONIC)-t)*1000
    ActiveSupport::Notifications.unsubscribe(sub)
  end
end
BusinessEngine::Executor.singleton_class.prepend(CountCalls)
def count_sql
  n=0; sub=ActiveSupport::Notifications.subscribe("sql.active_record"){|*,p| n+=1 unless p[:name]=="SCHEMA"}
  t=Process.clock_gettime(Process::CLOCK_MONOTONIC); yield
  ms=(Process.clock_gettime(Process::CLOCK_MONOTONIC)-t)*1000
  ActiveSupport::Notifications.unsubscribe(sub); [n,ms.round(1)]
end
mode=ARGV[0]
boot_lab
if mode=="steps"
  (1..20).each { |s| $eng=[0,0.0]; @lab.run(s); puts "STEP %02d engine_sql=%d engine_ms=%.1f" % [s,$eng[0],$eng[1]] }
  exit
end
hist=Integer(ARGV[1])
@lab.run(18)  # before 2nd ship (19) and before release
db=ActiveRecord::Base.connection
stage=BusinessEngine::StockCommitment.find_by!(commitment_stage:"PICKED").slice_id
if hist>0
  db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES(900000001,'WMS','hist','h')")
  db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) VALUES(900000001,900000001,'WMS:hist','h','MOVE','2026-12-01')")
  db.execute("WITH RECURSIVE r(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM r WHERE i<#{hist}) INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta,commitment_delta) SELECT 900000001,i,#{stage},CASE WHEN i%2=0 THEN 1 ELSE -1 END,0 FROM r")
  # closed (zero) PICKED commitments of past orders on the same staging slice
  ol=BusinessEngine::OutboundLine.first
  db.execute("WITH RECURSIVE r(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM r WHERE i<#{hist/10}) INSERT INTO outbound_line(outbound_line_id,outbound_id,line_no,warehouse_id,owner_id,product_id,request_qty) SELECT 800000000+i,#{ol.outbound_id},1000+i,1,1,1,1 FROM r")
  db.execute("WITH RECURSIVE r(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM r WHERE i<#{hist/10}) INSERT INTO stock_commitment(commitment_id,outbound_line_id,warehouse_id,owner_id,product_id,slice_id,commitment_stage,open_qty) SELECT 700000000+i,800000000+i,1,1,1,#{stage},'PICKED',0 FROM r")
end
$eng=[0,0.0]; @lab.run(19); n,ms=$eng[0],$eng[1].round(1)
puts "history_ledger_rows_on_staging=#{hist} closed_commitments=#{hist/10} STEP19(ship 50) sql=#{n} ms=#{ms}"
