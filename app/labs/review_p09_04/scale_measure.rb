# P09-04 review: SQLite scale SIGNALS for the three read query shapes (NOT a PostgreSQL measurement, SQL-10/12 stay with P08).
# Scratch SQLite file under tmp/, engine DDL, foreign keys OFF for bulk insert, business source untouched.
# Run (from app/wms):  ruby ../labs/review_p09_04/scale_measure.rb
ENV["RAILS_ENV"] = "test"
require_relative "../../wms/config/environment"
require "benchmark"

path = Rails.root.join("tmp", "scale_#{Process.pid}.sqlite3")
base = ActiveRecord::Base.configurations.configs_for(env_name: "test", name: "primary").configuration_hash
ActiveRecord::Base.establish_connection(base.merge(database: path.to_s))
Wms::EngineSchema.load!
c = ActiveRecord::Base.connection
c.execute("PRAGMA foreign_keys=OFF")
c.execute("PRAGMA synchronous=OFF")

def bulk(c, sql_rows) = c.transaction { sql_rows.each { |s| c.execute(s) } }

# --- data: pair (1,1) product 1 has SLICES_BIG slices; products 2..N have 1 slice each + many open holds
def seed_slices(c, n, product:, from:)
  c.transaction do
    n.times { |i| c.execute("INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty,allocated_qty) VALUES (#{from + i},1,1,#{product},#{from + i},NULL,'AVAILABLE',10,0)") }
  end
end

def time(label, runs = 5)
  best = (1..runs).map { Benchmark.realtime { yield } }.min
  puts format("  %-58s %8.2f ms", label, best * 1000)
end

def plan(c, sql)
  c.select_rows("EXPLAIN QUERY PLAN #{sql}").map { |r| r.last }.join(" | ")
end

[20_000, 200_000].each do |n|
  c.execute("DELETE FROM stock_slice"); c.execute("DELETE FROM stock_hold"); c.execute("DELETE FROM stock_avail_ctrl")
  c.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id) VALUES (1,1,1)") rescue puts("  avail ctrl insert: #{$!.message[0, 80]}")
  seed_slices(c, n, product: 1, from: 1)
  puts "\n== #{n} slices in one (warehouse, owner, product) =="
  time("slices page (product given, limit 50)") { Wms::StockQuery.slices(warehouse_id: 1, owner_id: 1, product_id: 1, limit: 50) }
  time("slices page (pair only, limit 50)") { Wms::StockQuery.slices(warehouse_id: 1, owner_id: 1, limit: 50) }
  time("availability (v_availability, one product)") { Wms::StockQuery.availability(warehouse_id: 1, owner_id: 1, product_id: 1) }
  puts "  plan slices: " + plan(c, "SELECT slice_id FROM stock_slice WHERE warehouse_id=1 AND owner_id=1 AND product_id=1 ORDER BY slice_id DESC LIMIT 51")
end

# availability cost versus open holds on OTHER products
[0, 50_000, 200_000].each do |h|
  c.execute("DELETE FROM stock_slice"); c.execute("DELETE FROM stock_hold")
  seed_slices(c, 100, product: 1, from: 1)
  seed_slices(c, 1000, product: 2, from: 1_000_001)
  c.transaction { h.times { |i| c.execute("INSERT INTO stock_hold(slice_id,hold_qty,hold_reason) VALUES (#{1_000_001 + (i % 1000)},1,'x')") } }
  puts "\n== availability(product 1) with #{h} open holds on other products =="
  time("availability") { Wms::StockQuery.availability(warehouse_id: 1, owner_id: 1, product_id: 1) }
end

# evidence list: sparse pair among many rows of other pairs
c.execute("DELETE FROM count_evidence")
cols = "issuer,source_ref,purpose_code,warehouse_id,owner_id,product_id,location_id,slice_id,hold_id,ledger_mark,book_milli,counted_milli,counted_by,counted_at,status"
[20_000, 200_000].each do |n|
  c.execute("DELETE FROM count_evidence")
  c.transaction { n.times { |i| c.execute("INSERT INTO count_evidence(#{cols}) VALUES ('i','r#{i}','SHORTAGE_COUNT',2,2,1,1,1,1,1,2000,1000,1,1,'PENDING')") } }
  c.execute("INSERT INTO count_evidence(#{cols}) VALUES ('i','mine','SHORTAGE_COUNT',1,1,1,1,1,1,1,2000,1000,1,1,'PENDING')")
  puts "\n== evidence list, pair (1,1) holds 1 row, other pairs #{n} rows =="
  time("list pair (1,1)") { Wms::EvidenceListQuery.call(warehouse_id: 1, owner_id: 1, limit: 50) }
  puts "  plan: " + plan(c, "SELECT evidence_id FROM count_evidence WHERE warehouse_id=1 AND owner_id=1 ORDER BY evidence_id DESC LIMIT 51")
end

ActiveRecord::Base.connection_pool.disconnect!
FileUtils.rm_f(Dir["#{path}*"])
