# SV-06 A-3 (SV-T13): cost of the direct history reconciliation by unclosed span. PostgreSQL lab database, synthetic history (gen06.rb).
#   cd app/prj001
#   DATABASE_URL=postgres://postgres@localhost:5433/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv06/cost06.rb --dist spread --slices 100000 --events 25000 --days 7 [--keep] [--cold]
# Prints a Markdown block per run. Not a test: numbers depend on this PC (ms), reads (rows/blocks) and statement counts are the portable values.
require "optparse"
require "json"
require_relative "../sv05/pg_support05"
require_relative "recon06"
require_relative "close06"
require_relative "gen06"

module Sv06Cost
  D0 = Date.new(2026, 12, 15)
  PROBE_DAY = "2026-12-31"
  module_function

  def day(k) = (D0 + k).to_s

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  def ms(t0) = ((now - t0) * 1000).round(1)

  def opts
    o = { dist: :spread, slices: 100_000, events: 25_000, days: 7, keep: false, cold: false, probes: 25, name: nil, skip_load: false, rpc: nil, onepass: true }
    OptionParser.new do |p|
      p.on("--dist D") { |v| o[:dist] = v.to_sym }
      p.on("--slices N", Integer) { |v| o[:slices] = v }
      p.on("--events N", Integer) { |v| o[:events] = v }
      p.on("--days N", Integer) { |v| o[:days] = v }
      p.on("--probes N", Integer) { |v| o[:probes] = v }
      p.on("--keep") { o[:keep] = true }
      p.on("--cold") { o[:cold] = true }
      p.on("--rpc X", Float) { |v| o[:rpc] = v } # session-level random_page_cost for the measured statements (planner sensitivity)
      p.on("--no-onepass") { o[:onepass] = false }
    end.parse!(ARGV)
    o
  end

  def build(db, o)
    t = now
    lab = FullLab.new
    (1..14).each { |i| lab.results[i] = lab.execute_step(i) }
    Sv06.install(db)
    Sv06::Gen.static!(db, o[:slices])
    Sv06::Gen.load_day0!(db, o[:slices], day(0))
    log "static+day0 #{ms(t)} ms"
    (1..o[:days]).each do |k|
      t1 = now
      Sv06::Gen.load_day!(db, o[:slices], k, day(k), o[:events], o[:dist])
      log "day #{k} (#{o[:events] * 4} legs) #{ms(t1)} ms, db #{Sv05.db_size_mb(db)} MB"
    end
    db.execute("INSERT INTO be_period(business_day,status) VALUES (DATE '#{PROBE_DAY}','OPEN')")
    t1 = now
    n = Sv06::Gen.close_bulk!(db, day(0)) # first close at D0 (EX-007 included: its events are dated D0)
    log "close D0 rows=#{n} #{ms(t1)} ms"
    (1..o[:days]).each do |k|
      t1 = now
      rows = close_sparse!(db, day(k - 1), day(k))
      log "sparse close #{day(k)} rows=#{rows} #{ms(t1)} ms"
    end
    t1 = now
    %w[work_event stock_ledger stock_slice stock_commitment stock_hold lab_sv06_close].each { |tb| db.execute("ANALYZE #{tb}") }
    log "analyze #{ms(t1)} ms"
    lab
  end

  def close_sparse!(db, prev, day)
    db.execute(<<~SQL)
      WITH d AS MATERIALIZED (#{Sv06.delta_sql("DATE '#{prev}'", "DATE '#{day}'")}),
      g AS (SELECT kind, k1, k2, k3, SUM(delta) AS q FROM d GROUP BY kind, k1, k2, k3),
      e AS (SELECT g.kind, g.k1, g.k2, g.k3, g.q + COALESCE(o.qty, 0) AS qty, o.qty AS open_qty FROM g LEFT JOIN LATERAL (SELECT c.qty FROM lab_sv06_close c
            WHERE c.kind = g.kind AND c.k1 = g.k1 AND c.k2 = g.k2 AND c.k3 = g.k3 AND c.close_day <= DATE '#{prev}' ORDER BY c.close_day DESC LIMIT 1) o ON true)
      INSERT INTO lab_sv06_close(close_day,kind,k1,k2,k3,qty) SELECT DATE '#{day}', kind, k1, k2, k3, qty FROM e WHERE open_qty IS NULL OR open_qty <> qty
    SQL
    n = db.select_value("SELECT COUNT(*) FROM lab_sv06_close WHERE close_day = DATE '#{day}'").to_i
    db.execute("INSERT INTO lab_sv06_close_head(close_day,prev_day,row_count,fingerprint) VALUES (DATE '#{day}', DATE '#{prev}', #{n}, 'bulk')")
    n
  end

  def log(msg) = $stderr.puts("[cost06 #{Time.now.strftime('%H:%M:%S')}] #{msg}")

  # One measured run of the reconciliation statement: statements, rows and blocks (statistics deltas and EXPLAIN), wall time.
  def measure(db, base, scope: :keys, explain: true, onepass: false)
    sql = onepass ? Sv06.recon_sql(base, scope: scope, onepass: true) : Sv06.recon_sql(base, scope: scope)
    m = Sv05::Meter.new(db).call { db.select_rows(sql) }
    plan = explain ? explain_plan(db, sql) : nil
    { base: base, scope: scope, onepass: onepass, found: m[:out].size, sql: m[:sql], wall_ms: m[:wall_ms], rows: m[:rows], blk_hit: m[:blk_hit], blk_read: m[:blk_read], seq_scans: m[:seq_scans], plan: plan }
  end

  # EXPLAIN (ANALYZE, BUFFERS) of the statement (it runs, so lab databases only). Per scan node: relation, index, rows x loops, buffers.
  def explain_plan(db, sql)
    j = JSON.parse(db.select_value("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) #{sql}"))[0]
    nodes = []
    walk = ->(p) { nodes << p; (p["Plans"] || []).each(&walk) }
    walk.call(j["Plan"])
    scans = nodes.select { |p| p["Node Type"] =~ /Scan/ }
    { exec_ms: j["Execution Time"].round(1), plan_ms: j["Planning Time"].round(1), hit: j["Plan"]["Shared Hit Blocks"].to_i, read: j["Plan"]["Shared Read Blocks"].to_i,
      temp_written: j["Plan"]["Temp Written Blocks"].to_i,
      scans: scans.map { |p| "#{p["Node Type"]} #{p["Relation Name"]}#{p["Index Name"] ? " using " + p["Index Name"] : ""} rows=#{(p["Actual Rows"] * p["Actual Loops"]).to_i} loops=#{p["Actual Loops"]}" }.tally.map { |k, v| v > 1 ? "#{k} x#{v}" : k } }
  end

  def span_counts(db, base)
    legs = db.select_value("SELECT COUNT(*) FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id WHERE e.effective_date > DATE '#{base}'").to_i
    events = db.select_value("SELECT COUNT(*) FROM work_event WHERE effective_date > DATE '#{base}'").to_i
    keys = db.select_value("SELECT COUNT(*) FROM (SELECT DISTINCT kind, k1, k2, k3 FROM (#{Sv06.delta_sql("DATE '#{base}'")}) x) y").to_i
    [events, legs, keys]
  end

  def probe_call(i)
    allow = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 && s.fetch(:product_id, 1) == 1 }
    pol = PgConcurrency::GatePolicy.new(allow: allow, gate: false)
    c = PickLab::DATA_SET.fetch("15_ship")
    t = now
    BusinessEngine::Executor.call(c["code"], c["input"].merge({ outbound_line_id: @ol, commitment_id: @cid, ship_qty: 1, effective_date: PROBE_DAY,
                                  request_key: "SV06-PROBE-#{@tag}-#{i}", source_id: "SV06-PROBE-#{@tag}-#{i}" }.stringify_keys), authorize: pol, business_day: PROBE_DAY)
    ms(t)
  end

  def probes(db, n, lab, tag)
    @ol = lab.results[9]["line_ids"].first
    @cid = lab.results[13]["commitment_id"]
    @tag = tag
    (1..n).map { |i| probe_call(i) }
  end

  def run
    o = opts
    require_relative "../../../prj001/test_pg/pg_concurrency_support"
    require_relative "../../../prj001/test/full_lab"
    name = PgSupport.fresh_database
    db = ActiveRecord::Base.connection
    out = { opts: o, host: "PostgreSQL #{db.select_value('SHOW server_version')}", shared_buffers: db.select_value("SHOW shared_buffers"), runs: [] }
    begin
      lab = build(db, o)
      out[:db_mb] = Sv05.db_size_mb(db)
      out[:ledger_rows] = db.select_value("SELECT COUNT(*) FROM stock_ledger").to_i
      out[:events] = db.select_value("SELECT COUNT(*) FROM work_event").to_i
      out[:close_rows] = db.select_value("SELECT COUNT(*) FROM lab_sv06_close").to_i
      # correctness: nothing is found over the whole history and from D0, and one injected change is found
      t = now
      out[:check_from_beginning] = Sv06.reconcile(db, nil).size
      out[:check_from_beginning_ms] = ms(t)
      out[:check_from_d0] = Sv06.reconcile(db, day(0)).size
      db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = #{Sv06::Gen::FIRST + 7}")
      found = Sv06.reconcile(db, day(0))
      out[:injected_found_keys_scope] = found.map { |r| r.first(2) }
      out[:injected_found_full_scope] = Sv06.reconcile(db, day(o[:days]), scope: :full).map { |r| r.first(2) }
      db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty - 1 WHERE slice_id = #{Sv06::Gen::FIRST + 7}")
      db.execute("SET random_page_cost = #{o[:rpc]}") if o[:rpc]
      out[:random_page_cost] = db.select_value("SHOW random_page_cost")
      [[o[:days], "first run after the close (0 days unclosed)"], [o[:days] - 1, "last day unclosed (1 day)"],
       [[o[:days] - 3, 0].max, "3 days unclosed"], [0, "#{o[:days]} days unclosed"]].each do |k, label|
        events, legs, keys = span_counts(db, day(k))
        runs = (1..3).map { |i| measure(db, day(k), explain: i == 3) }
        one = o[:onepass] ? (1..3).map { |i| measure(db, day(k), explain: i == 3, onepass: true) } : []
        out[:runs] << { label: label, base: day(k), events: events, legs: legs, keys: keys, runs: runs, onepass_runs: one }
        log "  onepass: wall=#{one.map { |r| r[:wall_ms] }.inspect} found=#{one.last&.[](:found)}" if o[:onepass]
        log "#{label}: legs=#{legs} keys=#{keys} wall=#{runs.map { |r| r[:wall_ms] }.inspect}"
      end
      full = measure(db, day(o[:days]), scope: :full)
      out[:full_scope] = full
      log "full scope: #{full[:wall_ms]} ms rows=#{full[:rows]}"
      # same statement on one-day base, REPEATABLE READ per kind variant (cost of the read-point candidate)
      t = now
      Sv06.reconcile_rr(db, day(o[:days] - 1))
      out[:rr_one_day_ms] = ms(t)
      # business call latency, idle and while the 1-day reconciliation loops on another connection
      idle = probes(db, o[:probes], lab, "idle")
      stop = false
      loops = 0
      th = Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do |c|
          until stop
            c.select_rows(Sv06.recon_sql(day(o[:days] - 1)))
            loops += 1
          end
        end
      end
      sleep 0.5
      busy = probes(db, o[:probes], lab, "busy")
      stop = true
      th.join
      out[:probe] = { idle: Sv05.summarize(idle), busy: Sv05.summarize(busy), recon_loops_during_probes: loops }
      log "probes idle=#{out[:probe][:idle]} busy=#{out[:probe][:busy]} loops=#{loops}"
    ensure
      ActiveRecord::Base.connection_pool.disconnect!
      PgSupport.drop(name) unless o[:keep]
    end
    puts JSON.pretty_generate(out)
  end
end

Sv06Cost.run if $PROGRAM_NAME == __FILE__
