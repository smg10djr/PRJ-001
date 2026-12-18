# SV-03 measurement (SQL-09 / SQL-12): changed-set round vs full verification at two kinds of growth:
#   (1) more keys / more ledger rows overall   (2) longer history for the SAME 20 changed keys.
# Manual script, not part of check. Uses the SV-01 template() to name statements. Run from app/prj001:
#   SQLite:     ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/measure.rb sqlite
#   PostgreSQL: DATABASE_URL=... BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/measure.rb pg
# Rows read: PostgreSQL = pg_stat_xact_* tuples read by scans inside one transaction (seq_tup_read + idx_tup_fetch).
# SQLite has no such counter: rows read are not measured there; only SQL count, rows returned and time (reference only).
require_relative "sv03_lab"
require_relative "../../prj001/test/sql_measurement"

mode = ARGV[0] || "sqlite"
D1 = "2026-12-14"
D2 = "2026-12-15"
K = 20
NOW = "2026-12-18 09:00:00"

if mode == "pg"
  require_relative "../../prj001/test_pg/pg_support"
  require "timeout"
else
  require_relative "../../prj001/test/full_setup"
  require_relative "../../prj001/test/full_lab"
end

class Meter
  def initialize(db) = (@db = db; @sql = []; @rows_returned = 0)

  def run
    @sql = []
    sub = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, p|
      next if p[:name] == "SCHEMA" || p[:sql] =~ /\A\s*(BEGIN|COMMIT|SAVEPOINT|RELEASE|ROLLBACK|SET |SHOW |SELECT.*pg_stat_xact|SELECT pg_)/i
      @sql << p[:sql]
    end
    pg = @db.adapter_name =~ /postg/i
    t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    scanned = nil
    if pg
      @db.transaction do
        @db.execute("SELECT pg_stat_clear_snapshot()")
        before = tuples
        yield
        scanned = tuples - before
      end
    else
      yield
    end
    ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000
    { sql: @sql.size, ms: ms.round(1), read: scanned }
  ensure
    ActiveSupport::Notifications.unsubscribe(sub) if sub
  end

  def tuples = @db.select_value("SELECT COALESCE(SUM(seq_tup_read + idx_tup_fetch),0) FROM pg_stat_xact_user_tables").to_i
end

# Synthetic data: N slices, 11 history legs each, the first K slices ("hot") with hot_h legs. All on D1, baseline built.
def build(db, n, hot_h)
  db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES (1,'LAB','lab','lab')")
  rec = "WITH RECURSIVE s(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM s WHERE i < #{n})"
  db.execute("#{rec} INSERT INTO location(location_id,warehouse_id,location_type) SELECT 100+i,1,'STORAGE' FROM s")
  db.execute("INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty) " \
             "SELECT 1000+location_id-100,1,1,1,location_id,1,'AVAILABLE',100+(location_id-100)%50 FROM location WHERE location_id>100")
  db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
             "SELECT -slice_id,1,'h'||slice_id,'lab','LAB','#{D1}','2026-12-14 12:00:00' FROM stock_slice WHERE slice_id>1000")
  db.execute("WITH RECURSIVE g(j) AS (SELECT 1 UNION ALL SELECT j+1 FROM g WHERE j < #{[hot_h, 11].max}) " \
             "INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) " \
             "SELECT -s.slice_id,g.j,s.slice_id,CASE WHEN g.j=1 THEN s.on_hand_qty WHEN g.j%2=0 THEN 1 ELSE -1 END " \
             "FROM stock_slice s JOIN g ON g.j <= CASE WHEN s.slice_id <= #{1000 + K} THEN #{hot_h} ELSE 11 END WHERE s.slice_id>1000")
  db.execute("ANALYZE") if db.adapter_name =~ /postg/i
  Sv03.install(db)
  Sv03.build_baseline(db, D1)
  # D2: K hot keys change (+7 receipt), registered like the capture hook does (one command per key).
  (1..K).each do |i|
    sid = 1000 + i
    db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) VALUES (#{-10_000_000 - i},1,'d#{i}','lab','LAB','#{D2}','2026-12-15 12:00:00')")
    db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{-10_000_000 - i},1,#{sid},7)")
    db.execute("UPDATE stock_slice SET on_hand_qty=on_hand_qty+7 WHERE slice_id=#{sid}")
    db.execute("INSERT INTO lab_change(key_type,key_id,command_id,captured_at) VALUES ('SLICE',#{sid},#{900_000 + i},'#{NOW}')")
  end
  db.execute("ANALYZE") if db.adapter_name =~ /postg/i
end

# Full verification statements (independent, whole-table): ledger re-sum, and baseline + all delta vs current.
def full_check(db)
  bad = Sv03.cumulative_errors(db)
  rows = db.select_rows(<<~SQL)
    SELECT c.slice_id FROM stock_slice c
    LEFT JOIN lab_baseline b ON b.key_type='SLICE' AND b.key_id=c.slice_id
    LEFT JOIN (SELECT l.slice_id k, SUM(l.on_hand_delta) d FROM stock_ledger l JOIN work_event e ON e.event_id=l.event_id
               WHERE e.effective_date > '#{D1}' GROUP BY l.slice_id) d ON d.k=c.slice_id
    WHERE b.key_id IS NULL OR ROUND(b.qty+COALESCE(d.d,0)-c.on_hand_qty,3)<>0
  SQL
  [bad, rows.size]
end

# The pattern SQL-04 forbids as a per-call check: for every changed key, re-sum its whole history.
def per_key_resum(db)
  Sv03.pending_keys(db).sum do |_, id|
    t = db.select_value("SELECT SUM(on_hand_delta) FROM stock_ledger WHERE slice_id=#{id}")
    c = db.select_value("SELECT on_hand_qty FROM stock_slice WHERE slice_id=#{id}")
    (Sv03.num(t) - Sv03.num(c)).abs.round(3).zero? ? 0 : 1
  end
end

def scenario(db, n, hot_h)
  build(db, n, hot_h)
  legs = db.select_value("SELECT COUNT(*) FROM stock_ledger").to_i
  m = Meter.new(db)
  w = Sv03::Worker.new(db, "m1", D1, lease_secs: 60)
  claimed = nil
  r_claim = m.run { claimed = w.claim(NOW, limit: 100) }
  res = nil
  r_done = m.run { res = w.complete(claimed, "2026-12-18 09:00:05") }
  raise "round did not finish: #{res.inspect}" unless res[:status] == :done && res[:findings].empty?
  # putting the changes back to pending for a repeat is not needed: round = claim + complete
  r_full = m.run { raise "full found errors" unless full_check(db) == [0, 0] }
  r_loop = m.run { db.execute("UPDATE lab_change SET done_at=NULL, done_by=NULL"); per_key_resum(db) }
  r_set = m.run { Sv03.check_keys(db, D1, "SLICE" => (1..K).map { |i| 1000 + i }) }
  plans = {}
  if db.adapter_name =~ /postg/i
    ids = (1..K).map { |i| 1000 + i }.join(",")
    changed_sql = "SELECT s.slice_id FROM stock_slice s LEFT JOIN lab_baseline b ON b.key_type='SLICE' AND b.key_id=s.slice_id " \
                  "LEFT JOIN (SELECT l.slice_id k, SUM(l.on_hand_delta) d FROM stock_ledger l JOIN work_event e ON e.event_id=l.event_id " \
                  "WHERE l.slice_id IN (#{ids}) AND e.effective_date > '#{D1}' GROUP BY l.slice_id) d ON d.k=s.slice_id WHERE s.slice_id IN (#{ids}) " \
                  "AND ROUND(b.qty+COALESCE(d.d,0)-s.on_hand_qty,3)<>0"
    plans[:changed] = explain(db, changed_sql)
    plans[:full_resum] = explain(db, "SELECT COUNT(*) FROM stock_slice s LEFT JOIN (SELECT slice_id, SUM(on_hand_delta) t FROM stock_ledger WHERE slice_id IS NOT NULL GROUP BY slice_id) h ON h.slice_id=s.slice_id WHERE ROUND(s.on_hand_qty-COALESCE(h.t,0),3)<>0")
  end
  { n: n, hot_h: hot_h, legs: legs, claim: r_claim, complete: r_done, full: r_full, per_key: r_loop, set_check: r_set, plans: plans }
end

def explain(db, sql)
  j = JSON.parse(db.select_value("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) #{sql}"))[0]
  nodes = []
  walk = ->(p) { nodes << p; (p["Plans"] || []).each(&walk) }
  walk.call(j["Plan"])
  scans = nodes.select { |p| p["Node Type"] =~ /Scan/ }
  { exec_ms: j["Execution Time"].round(1), scan_rows: scans.sum { |p| (p["Actual Rows"] * p["Actual Loops"]).to_i },
    rows_removed: scans.sum { |p| ((p["Rows Removed by Filter"] || 0) * p["Actual Loops"]).to_i },
    shared_hit: j["Plan"].then { |_| nodes.map { |p| p["Shared Hit Blocks"].to_i }.first }, shared_read: nodes.map { |p| p["Shared Read Blocks"].to_i }.first,
    scans: scans.map { |p| "#{p["Node Type"]}(#{p["Relation Name"]})" }.uniq }
end

# SQL per business command with and without the capture hook (EX-007, SQLite): cost of candidate (b) on the business path.
def capture_overhead
  allow = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 && s.fetch(:product_id, 1) == 1 }
  out = {}
  [false, true].each do |cap|
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    Object.new.extend(FullSetup).boot_lab
    db = ActiveRecord::Base.connection
    Sv03.install(db)
    lab = FullLab.new
    lab.define_singleton_method(:issue) do |code, input|
      BusinessEngine::Executor.call(code, input, authorize: Sv03::CapturePolicy.new(db, allow, now: -> { NOW }, capture: cap))
    end
    per = {}
    (0..20).each do |n|
      sql = []
      sub = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, p| sql << p[:sql] unless p[:name] == "SCHEMA" || p[:sql] =~ /\A\s*(BEGIN|COMMIT|SAVEPOINT|RELEASE|ROLLBACK)/i }
      lab.results[n] = lab.execute_step(n) if n > 0
      ActiveSupport::Notifications.unsubscribe(sub)
      per[n] = sql.size
    end
    out[cap ? :with_capture : :without] = per
  end
  out
end

if mode == "capture"
  r = capture_overhead
  puts JSON.pretty_generate(r.merge(total_without: r[:without].values.sum, total_with: r[:with_capture].values.sum, extra: r[:with_capture].values.sum - r[:without].values.sum,
    per_step_extra: r[:with_capture].to_h { |k, v| [k, v - r[:without][k]] }))
elsif mode == "sqlite"
  results = []
  [[1_000, 11], [10_000, 11], [10_000, 1_001]].each do |n, h|
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    include FullSetup
    boot_lab
    results << scenario(ActiveRecord::Base.connection, n, h)
  end
  puts JSON.pretty_generate(results)
else
  results = []
  [[10_000, 11], [100_000, 11], [10_000, 10_001]].each do |n, h|
    name = PgSupport.fresh_database
    begin
      results << scenario(ActiveRecord::Base.connection, n, h)
    ensure
      ActiveRecord::Base.connection_pool.disconnect!
      PgSupport.drop(name)
    end
  end
  puts JSON.pretty_generate(results)
end
