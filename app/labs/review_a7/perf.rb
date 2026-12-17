require "bundler/setup"
require "minitest"
require "/tmp/review/be/lib/business_engine"
include BusinessEngine
CASES = YAML.safe_load_file("/tmp/review/be/test/ex007.yml")
def load_sql(db, file)
  src = File.read("/tmp/review/be/db/#{file}.sql").gsub(/--.*$/, "")
  src.gsub!(/CREATE SEQUENCE.*?;/i,"CREATE TABLE lab_seq (id INTEGER PRIMARY KEY AUTOINCREMENT); INSERT INTO lab_seq VALUES(999);")
  src.gsub!(/NUMBER\(18,3\)/i, "decimal(18,3)"); src.gsub!(/NUMBER\(\d+\)/i,"integer")
  src.gsub!(/VARCHAR2\(\d+( CHAR)?\)/i,"text"); src.gsub!(/TIMESTAMP\(6\)/i,"datetime")
  src.gsub!(/SYSTIMESTAMP/i,"CURRENT_TIMESTAMP"); src.gsub!(/DATE '/,"'")
  src.gsub!(/\b[A-Z][A-Z_0-9]*\b(?!')/) { |w| w.downcase }
  db.raw_connection.execute_batch(src)
end
[0, 200_000, 1_000_000].each do |n|
  ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
  db = ActiveRecord::Base.connection
  %w[01_schema 02_lab 03_seed].each { |f| load_sql(db, f) }
  if n > 0
    db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES(1,'WMS','hist','h')")
    db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) VALUES(1,1,'WMS:hist','h','MOVE','2026-12-01')")
    db.execute("WITH RECURSIVE r(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM r WHERE i<#{n}) INSERT INTO stock_ledger(event_id,leg_no,slice_id,qty_delta) SELECT 1,i,1,CASE WHEN i%2=0 THEN 1 ELSE -1 END FROM r")
  end
  count = 0
  sub = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, p| count += 1 unless p[:name] == "SCHEMA" }
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  Executor.call("RECEIPT_CONFIRM", CASES[4]["input"], authorize: ->(*) { true })
  ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1000
  ActiveSupport::Notifications.unsubscribe(sub)
  puts "history_rows_on_slice=#{n} receipt_ms=#{ms.round(1)} sql_statements=#{count}"
end
