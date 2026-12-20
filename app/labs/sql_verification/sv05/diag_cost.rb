# SV-05 D1: execution cost of the "offsetting legs in one event" diagnostics (Sv03Diag, SV-03) on PostgreSQL at data scale.
# Events with two legs on different slices (a transfer shape), so the diagnostic returns nothing and the cost is the pure scan/join cost.
#   cd app/prj001; DATABASE_URL=... BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/diag_cost.rb
require_relative "pg_support05"
require_relative "../leg_diagnostics"

def plan(db, sql)
  j = JSON.parse(db.select_value("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) #{sql}"))[0]
  nodes = []
  walk = ->(p) { nodes << p; (p["Plans"] || []).each(&walk) }
  walk.call(j["Plan"])
  scans = nodes.select { |p| p["Node Type"] =~ /Scan/ }
  { exec_ms: j["Execution Time"].round(1), scan_rows: scans.sum { |p| (p["Actual Rows"] * p["Actual Loops"]).to_i },
    hit: nodes.sum { |p| p["Shared Hit Blocks"].to_i } - (nodes.size > 1 ? nodes.drop(1).sum { |p| p["Shared Hit Blocks"].to_i } : 0),
    read: j["Plan"]["Shared Read Blocks"].to_i, join: nodes.map { |p| p["Node Type"] }.grep(/Join|Aggregate|Sort/).uniq.join("+") }
end

out = []
[10_000, 50_000, 500_000].each do |events|
  Sv05.with_fresh_db do |db, _|
    Sv05.spread_history(db, 2000, 11, products: :same)
    db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
               "SELECT -2000000 - g, -1, 'dc' || g, 'lab', 'LAB', '2026-12-14', '2026-12-14 12:00:00' FROM generate_series(1, #{events}) g")
    db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) " \
               "SELECT -2000000 - g, 1, 1000000 + g % 2000, -1 FROM generate_series(1, #{events}) g " \
               "UNION ALL SELECT -2000000 - g, 2, 1000000 + (g + 7) % 2000, 1 FROM generate_series(1, #{events}) g")
    db.execute("ANALYZE")
    legs = db.select_value("SELECT COUNT(*) FROM stock_ledger").to_i
    found1 = db.select_rows(Sv03Diag::OPPOSITE_LEGS).size
    found2 = db.select_rows(Sv03Diag::LEG_CONTRACT).size
    out << { events: events, ledger_legs: legs, found_opposite: found1, found_contract: found2,
             diag1: plan(db, Sv03Diag::OPPOSITE_LEGS), diag2: plan(db, Sv03Diag::LEG_CONTRACT.sub(/ORDER BY e.event_id\s*\z/, "")) }
    $stderr.puts "diag #{events}"
  end
end
puts JSON.pretty_generate(out)
