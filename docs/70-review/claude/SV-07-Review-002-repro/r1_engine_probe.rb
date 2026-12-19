# R1 real-engine probe: unchanged engine (app/prj001/lib) on PostgreSQL 19 with SV-07 V1.1 DDL applied. No engine/DDL file is modified.
require "minitest"
require_relative "../app/prj001/test_pg/pg_support"
require_relative "../app/prj001/test/full_lab"
include BusinessEngine
name = PgSupport.fresh_database
db = ActiveRecord::Base.connection
db.raw_connection.exec(File.read(File.join(__dir__, "ddl_v11.sql"), encoding: "UTF-8"))
PgSupport.reset_models!
lab = FullLab.new
(1..20).each { |n| lab.results[n] = lab.execute_step(n) }
puts "EX-007 20 steps on PG19 with V1.1 DDL: events=#{WorkEvent.count} ledger=#{StockLedger.count}"
rows = db.select_rows("SELECT slice_id, location_id, stock_status, first_business_day FROM stock_slice ORDER BY 1")
puts "slices (id, loc, status, first_business_day): #{rows.inspect}"
puts "slices with NULL first_business_day created by unchanged engine: #{rows.count { |r| r[3].nil? }} of #{rows.size}"
puts "event dates: #{db.select_values('SELECT DISTINCT effective_date FROM work_event').inspect}  be_period: #{db.select_rows('SELECT business_day,status FROM be_period').inspect}"
puts "invariant views empty: #{PgSupport::INVARIANT_VIEWS.reject{|v| v=='v_auth_errors'}.all?{|v| db.select_rows("SELECT * FROM #{v}").empty?}}"
puts "row-lock sites seen: #{PgSupport::LOCKS.map(&:last).compact.uniq.sort.inspect}"
# Engine creation path (business_engine.rb:339): StockSlice.create!(**attrs, slice_id: uid, on_hand_qty: 0, allocated_qty: 0)
attrs = {warehouse_id: 1, owner_id: 1, product_id: 1, location_id: 1, lot_id: nil, stock_status: "DAMAGED"}
s1 = StockSlice.create!(**attrs, slice_id: BusinessEngine.next_id(db), on_hand_qty: 0, allocated_qty: 0)
puts "engine-style StockSlice.create! under V1.1 DDL -> first_business_day=#{s1.reload.first_business_day.inspect} (accepted silently; D-8 requires explicit business day)"
mx = db.select_value("SELECT max(slice_id) FROM stock_slice WHERE slice_id < #{s1.slice_id}").to_i
db.execute("ALTER TABLE stock_slice ADD CONSTRAINT ck_slice_first_day CHECK (first_business_day IS NOT NULL OR slice_id <= #{mx}) NOT VALID")
begin
  StockSlice.create!(**attrs.merge(stock_status: "QUARANTINE"), slice_id: BusinessEngine.next_id(db), on_hand_qty: 0, allocated_qty: 0)
  puts "with CHECK(first_business_day IS NOT NULL OR slice_id <= migration_max): accepted (unexpected)"
rescue ActiveRecord::StatementInvalid => e
  puts "with CHECK(first_business_day IS NOT NULL OR slice_id <= migration_max) engine create -> #{e.cause.class} #{e.cause.result.error_field(PG::PG_DIAG_SQLSTATE)}"
end
ActiveRecord::Base.connection_pool.disconnect!
PgSupport.drop(name)
