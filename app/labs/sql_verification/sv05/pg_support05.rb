# SV-05 shared PostgreSQL helpers (lab only: no change to lib/, db/*.sql, db_pg/*.sql, harness or existing tests).
# Needs DATABASE_URL (superuser, creates and drops prj001_t_* databases) and the postgresql bundle:
#   BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql ruby -Eutf-8:utf-8 -rbundler/setup <script>
require "json"
require "bigdecimal"
require_relative "../../../prj001/test_pg/pg_support"
require_relative "../../../prj001/test/full_lab"

module Sv05
  EVENT_BASE = -50_000_000 # synthetic lab events use negative ids: they never meet the engine's positive ids
  OWNER = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 }

  module_function

  def pg(db) = db.adapter_name =~ /postg/i

  # --- EX-007 state, built with the test lab exactly as the existing suites do (execute_step only, no compare) ---
  def lab_to(step)
    lab = FullLab.new
    (1..step).each { |i| lab.results[i] = lab.execute_step(i) }
    lab
  end

  def lab_steps(list)
    lab = FullLab.new
    list.each { |i| lab.results[i] = lab.execute_step(i) }
    lab
  end

  # --- synthetic history (all inside lab_* rows named with negative ids; stock tables get consistent rows only) ---
  def ensure_lab_command(db)
    return if db.select_value("SELECT 1 FROM command_receipt WHERE command_id = -1")
    db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES (-1,'LAB','sv05-lab','lab')")
  end

  # Net-zero history on ONE slice: +1/-1 legs of a single synthetic event. The slice's ledger sum is unchanged, so every
  # engine check (STAGE_DRIFT, v_invariant_errors) keeps passing while the per-slice history grows to `legs` rows.
  def hot_history(db, slice_id, legs, event_id: EVENT_BASE)
    raise "legs must be even" if legs.odd?
    ensure_lab_command(db)
    db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
               "VALUES (#{event_id},-1,'sv05-hot-#{slice_id}','lab','LAB','2026-12-14','2026-12-14 12:00:00')")
    db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) " \
               "SELECT #{event_id}, g, #{Integer(slice_id)}, CASE WHEN g % 2 = 1 THEN 1 ELSE -1 END FROM generate_series(1, #{legs}) g")
  end

  # `slices` extra slices with `per` legs each (first leg opens the balance, the rest alternate +1/-1).
  # products: :same = every slice belongs to product 1 (many slices of one product), :own = one product per slice.
  # Locations are one per slice (the unique key of stock_slice needs it). Product rows and K rows exist where needed.
  def spread_history(db, slices, per, products: :own, first_id: 1_000_000)
    ensure_lab_command(db)
    last = first_id + slices - 1
    db.execute("INSERT INTO product(product_id) SELECT g FROM generate_series(#{first_id}, #{last}) g") if products == :own
    db.execute("INSERT INTO lot(lot_id,product_id) SELECT g, g FROM generate_series(#{first_id}, #{last}) g") if products == :own
    db.execute("INSERT INTO location(location_id,warehouse_id,location_type) SELECT g, 1, 'STORAGE' FROM generate_series(#{first_id}, #{last}) g")
    prod = products == :own ? "g" : "1"
    lot = products == :own ? "g" : "1"
    db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id) SELECT 1,1,g FROM generate_series(#{first_id}, #{last}) g") if products == :own
    db.execute("INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty) " \
               "SELECT g,1,1,#{prod},g,#{lot},'AVAILABLE',100 + g % 50 FROM generate_series(#{first_id}, #{last}) g")
    # one synthetic event per 1000 slices keeps work_event small and legs of one slice inside one event
    db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
               "SELECT #{EVENT_BASE - 1} - b, -1, 'sv05-spread-' || b, 'lab', 'LAB', '2026-12-14', '2026-12-14 12:00:00' " \
               "FROM generate_series(0, #{(slices - 1) / 1000}) b")
    db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) " \
               "SELECT #{EVENT_BASE - 1} - ((s.sid - #{first_id}) / 1000), (s.sid - #{first_id}) % 1000 * #{per} + j, s.sid, " \
               "CASE WHEN j = 1 THEN 100 + s.sid % 50 WHEN j % 2 = 0 THEN 1 ELSE -1 END " \
               "FROM generate_series(#{first_id}, #{last}) s(sid), generate_series(1, #{per}) j")
  end

  # --- measurement of one engine call on PostgreSQL ---
  # Reads come from the cumulative per-table statistics (pg_stat_force_next_flush needs PostgreSQL 15+), because the
  # engine opens its own transaction and must not be wrapped in another one (E2).
  class Meter
    PHASES = %w[PRE TX POST].freeze

    def initialize(db) = @db = db

    def stats
      @db.execute("SELECT pg_stat_force_next_flush()")
      t = @db.select_rows("SELECT COALESCE(SUM(seq_tup_read + idx_tup_fetch),0), COALESCE(SUM(seq_scan),0) FROM pg_stat_user_tables").first
      b = @db.select_rows("SELECT COALESCE(SUM(heap_blks_hit + COALESCE(idx_blks_hit,0)),0), COALESCE(SUM(heap_blks_read + COALESCE(idx_blks_read,0)),0) FROM pg_statio_user_tables").first
      [t[0].to_i, t[1].to_i, b[0].to_i, b[1].to_i]
    end

    # Returns { sql:, tx_sql:, ms:, ms_tx_statements:, ms_pre:, lock_ms:, rows:, seq_scans:, blk_hit:, blk_read:, templates: [[sql, ms]], binds: {sql=>binds} }
    def call
      ev = []
      sub = ActiveSupport::Notifications.subscribe("sql.active_record") do |_, s, f, _, p|
        next if p[:name] == "SCHEMA" || p[:sql] =~ /\A\s*(SHOW|SELECT pg_stat_force_next_flush|SELECT COALESCE\(SUM)/i
        ev << { sql: p[:sql], ms: (f - s) * 1000, binds: p[:binds], failed: !!p[:exception] }
      end
      before = stats
      t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      out = yield
      wall = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0) * 1000
      after = stats
      phase = "PRE"
      ev.each do |e|
        phase = "TX" if phase == "PRE" && e[:sql] =~ /\A\s*BEGIN/i
        e[:phase] = phase
        phase = "POST" if phase == "TX" && e[:sql] =~ /\A\s*(COMMIT|ROLLBACK)/i
      end
      tx = ev.select { |e| e[:phase] == "TX" }
      r = { out: out, wall_ms: wall.round(2), sql: ev.size, tx_sql: tx.size, pre_sql: ev.count { |e| e[:phase] == "PRE" },
            ms_stmt: ev.sum { |e| e[:ms] }.round(2), ms_pre: ev.select { |e| e[:phase] == "PRE" }.sum { |e| e[:ms] }.round(2),
            ms_tx: tx.sum { |e| e[:ms] }.round(2), lock_ms: tx.select { |e| e[:sql] =~ /FOR (UPDATE|SHARE)/i }.sum { |e| e[:ms] }.round(2),
            lock_stmts: tx.count { |e| e[:sql] =~ /FOR (UPDATE|SHARE)/i },
            rows: after[0] - before[0], seq_scans: after[1] - before[1], blk_hit: after[2] - before[2], blk_read: after[3] - before[3], events: ev }
      r
    ensure
      ActiveSupport::Notifications.unsubscribe(sub) if sub
    end
  end

  def pct(sorted, p) = sorted.empty? ? nil : sorted[[(sorted.size * p).ceil - 1, 0].max]
  def summarize(vals)
    s = vals.sort
    { n: s.size, p50: pct(s, 0.5), p95: pct(s, 0.95), p99: pct(s, 0.99), max: s.last, min: s.first }
  end

  # EXPLAIN (ANALYZE, BUFFERS) of one captured SELECT with its original binds. Only SELECTs; the statement runs, so only used on lab DBs.
  def explain(db, sql, binds)
    return nil unless sql =~ /\A\s*SELECT/i
    j = JSON.parse(db.exec_query("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) #{sql}", "sv05", binds).rows.first.first)[0]
    nodes = []
    walk = ->(p) { nodes << p; (p["Plans"] || []).each(&walk) }
    walk.call(j["Plan"])
    scans = nodes.select { |p| p["Node Type"] =~ /Scan/ }
    { exec_ms: j["Execution Time"].round(2), scan_rows: scans.sum { |p| (p["Actual Rows"] * p["Actual Loops"]).to_i },
      removed: scans.sum { |p| ((p["Rows Removed by Filter"] || 0) * p["Actual Loops"]).to_i },
      hit: j["Plan"]["Shared Hit Blocks"].to_i, read: j["Plan"]["Shared Read Blocks"].to_i,
      scans: scans.map { |p| "#{p["Node Type"]}(#{p["Relation Name"]}#{p["Index Name"] ? ":" + p["Index Name"] : ""})" }.uniq }
  end

  def with_fresh_db
    name = PgSupport.fresh_database
    yield ActiveRecord::Base.connection, name
  ensure
    ActiveRecord::Base.connection_pool.disconnect!
    PgSupport.drop(name) if name
  end

  def db_size_mb(db) = db.select_value("SELECT pg_database_size(current_database())").to_i / 1_048_576
end
