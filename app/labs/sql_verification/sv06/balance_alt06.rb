# SV-06 C lab: alternatives to the per-slice ledger sum behind STAGE_DRIFT / BALANCE / COUNT_DRIFT (shipping.rb:119, business_engine.rb:572,
# outbound_changes.rb:356, restrictions.rb:202), measured on one hot slice whose history grows. LAB ONLY: nothing here changes the engine, the checks
# stay as they are. Index experiments run in a throw-away database created from the test template and dropped afterwards.
#   A   current check          SELECT SUM(on_hand_delta) FROM stock_ledger WHERE slice_id = ?
#   A'  A with a covering index (lab database only): stock_ledger(slice_id, event_id) INCLUDE (on_hand_delta)
#   B   verified opening + later changes, later = events dated after the verified day (join to work_event, current indexes)
#   B'  B with the lab index of A'
#   C   verified opening + rows after a per-slice event mark stored with the opening (feasibility only; late-commit risk, see the design note)
#   cd app/prj001; DATABASE_URL=... BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv06/balance_alt06.rb --hist 1000,100000,1000000
require "optparse"
require "json"
require_relative "../sv05/pg_support05"
require_relative "recon06"
require_relative "gen06"

module Sv06Balance
  D0 = Date.new(2026, 12, 15)
  SLICE = Sv06::Gen::FIRST
  module_function

  def day(k) = (D0 + k).to_s
  def log(msg) = $stderr.puts("[balance06 #{Time.now.strftime('%H:%M:%S')}] #{msg}")

  # Hot slice: `hist` net-zero legs spread over days 1..7 (4 legs per event), closed through `close_k`.
  def build(db, hist, close_k)
    Sv06.install(db)
    m = 100_000
    Sv06::Gen.static!(db, m)
    Sv06::Gen.load_day0!(db, m, day(0))
    Sv06::Gen.command!(db)
    # background: 2,000,000 legs of other slices on day 3 (inside the closed span), so the hot slice is a small part of the table
    Sv06::Gen.load_day!(db, m, 1, day(3), 500_000, :spread)
    events = hist / 4
    # hot slice history: event ids ASCEND with the effective date (as they do in real use); `days` 1..7, `events / 7` events per day
    per = [events / 7, 1].max
    db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
               "SELECT 100000000 + e, -1, 'sv06-hot-' || e, 'lab', 'LAB', DATE '#{day(1)}' + LEAST(((e - 1) / #{per})::int, 6), TIMESTAMP '#{day(1)} 12:00:00' FROM generate_series(1, #{events}) e")
    db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) SELECT 100000000 + e, leg, #{SLICE}, CASE WHEN leg % 2 = 1 THEN 1 ELSE -1 END " \
               "FROM generate_series(1, #{events}) e, generate_series(1, 4) leg")
    db.execute("ANALYZE stock_ledger")
    db.execute("ANALYZE work_event")
    Sv06::Gen.close_bulk!(db, day(close_k)) # opening of every key with history up to the closed day
    db.execute("CREATE TABLE lab_sv06_mark AS SELECT l.slice_id, MAX(l.event_id) AS mark FROM stock_ledger l JOIN work_event e ON e.event_id = l.event_id " \
               "WHERE e.effective_date <= DATE '#{day(close_k)}' AND l.slice_id = #{SLICE} GROUP BY l.slice_id")
    db.execute("ALTER TABLE lab_sv06_mark ADD PRIMARY KEY (slice_id)")
  end

  def sql_a = "SELECT SUM(on_hand_delta) FROM stock_ledger WHERE slice_id = #{SLICE}"

  def sql_b(k)
    d = "DATE '#{day(k)}'"
    <<~SQL
      SELECT COALESCE((SELECT c.qty FROM lab_sv06_close c WHERE c.kind = 'S' AND c.k1 = #{SLICE} AND c.k2 = 0 AND c.k3 = 0 AND c.close_day <= #{d} ORDER BY c.close_day DESC LIMIT 1), 0)
           + COALESCE((SELECT SUM(l.on_hand_delta) FROM stock_ledger l JOIN work_event e ON e.event_id = l.event_id
                        WHERE l.slice_id = #{SLICE} AND e.effective_date > #{d}), 0)
    SQL
  end

  def sql_c
    <<~SQL
      SELECT COALESCE((SELECT c.qty FROM lab_sv06_close c WHERE c.kind = 'S' AND c.k1 = #{SLICE} AND c.k2 = 0 AND c.k3 = 0 ORDER BY c.close_day DESC LIMIT 1), 0)
           + COALESCE((SELECT SUM(l.on_hand_delta) FROM stock_ledger l WHERE l.slice_id = #{SLICE}
                        AND l.event_id > COALESCE((SELECT mark FROM lab_sv06_mark WHERE slice_id = #{SLICE}), -9223372036854775807)), 0)
    SQL
  end

  def explain_plan(db, sql)
    j = JSON.parse(db.select_value("EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) #{sql}"))[0]
    nodes = []
    walk = ->(p) { nodes << p; (p["Plans"] || []).each(&walk) }
    walk.call(j["Plan"])
    scans = nodes.select { |p| p["Node Type"] =~ /Scan/ && p["Relation Name"] }
    { exec_ms: j["Execution Time"].round(2), hit: j["Plan"]["Shared Hit Blocks"].to_i, read: j["Plan"]["Shared Read Blocks"].to_i,
      scans: scans.map { |p| "#{p["Node Type"]} #{p["Relation Name"]}#{p["Index Name"] ? " using " + p["Index Name"] : ""} rows=#{(p["Actual Rows"] * p["Actual Loops"]).to_i}" }.uniq }
  end

  def measure(db, sql, repeat: 5)
    out = db.select_value(sql)
    times = []
    meter = nil
    repeat.times do
      m = Sv05::Meter.new(db).call { db.select_value(sql) }
      times << m[:wall_ms]
      meter = m
    end
    { value: out.to_s, wall_ms_min: times.min, wall_ms_median: times.sort[times.size / 2], rows_read: meter[:rows], blk_hit: meter[:blk_hit], blk_read: meter[:blk_read], plan: explain_plan(db, sql) }
  end

  # Detection of tampering by each variant, on a small history (same SQL, compared with the current stock_slice value).
  def detection(db)
    cur = -> { db.select_value("SELECT on_hand_qty FROM stock_slice WHERE slice_id = #{SLICE}").to_d }
    variants = { "A" => sql_a, "B" => sql_b(6), "C" => sql_c }
    cases = {
      "history edit BEFORE the verified day" => "UPDATE stock_ledger SET on_hand_delta = on_hand_delta + 1 WHERE (event_id, leg_no) = (SELECT event_id, leg_no FROM stock_ledger l WHERE l.slice_id = #{SLICE} AND l.event_id = -1000 ORDER BY leg_no LIMIT 1)",
      "history edit AFTER the verified day" => "UPDATE stock_ledger SET on_hand_delta = on_hand_delta + 1 WHERE (event_id, leg_no) = (SELECT l.event_id, l.leg_no FROM stock_ledger l JOIN work_event e ON e.event_id = l.event_id WHERE l.slice_id = #{SLICE} AND e.effective_date > DATE '#{day(6)}' AND l.on_hand_delta = 1 LIMIT 1)",
      "current value +1 (direct)" => "UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = #{SLICE}",
      "late event dated BEFORE the verified day, id above the mark" => "INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) VALUES (200000000,-1,'late','lab','LAB',DATE '#{day(2)}',now()); INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (200000000,1,#{SLICE},3); UPDATE stock_slice SET on_hand_qty = on_hand_qty + 3 WHERE slice_id = #{SLICE}"
    }
    cases.map do |name, sql|
      res = nil
      db.transaction(requires_new: true) do
        sql.split(";").each { |s| db.execute(s) }
        res = variants.to_h { |v, q| [v, db.select_value(q).to_d == cur.call ? "agrees (not detected)" : "DIFFERS (detected)"] }
        raise ActiveRecord::Rollback
      end
      [name, res]
    end.to_h
  end

  def run
    o = { hist: [1000, 100_000, 1_000_000], close_k: 6 }
    OptionParser.new do |p|
      p.on("--hist LIST") { |v| o[:hist] = v.split(",").map { |x| Integer(x) } }
      p.on("--close K", Integer) { |v| o[:close_k] = v }
    end.parse!(ARGV)
    require_relative "../../../prj001/test_pg/pg_concurrency_support"
    out = { opts: o, runs: [] }
    o[:hist].each do |hist|
      name = PgSupport.fresh_database
      db = ActiveRecord::Base.connection
      begin
        t = Time.now
        build(db, hist, o[:close_k])
        log "hist=#{hist} built in #{(Time.now - t).round(1)} s"
        later = db.select_value("SELECT COUNT(*) FROM stock_ledger l JOIN work_event e ON e.event_id = l.event_id WHERE l.slice_id = #{SLICE} AND e.effective_date > DATE '#{day(o[:close_k])}'").to_i
        run = { hist: hist, ledger_rows_of_slice: db.select_value("SELECT COUNT(*) FROM stock_ledger WHERE slice_id = #{SLICE}").to_i, rows_after_verified_day: later,
                A: measure(db, sql_a), B: measure(db, sql_b(o[:close_k])), C: measure(db, sql_c) }
        run[:agree] = [run[:A][:value], run[:B][:value], run[:C][:value]].uniq.size == 1
        # lab-only covering index
        db.execute("CREATE INDEX lab_ix_ledger_cover ON stock_ledger(slice_id, event_id) INCLUDE (on_hand_delta)")
        db.execute("VACUUM ANALYZE stock_ledger")
        run[:A_cover] = measure(db, sql_a)
        run[:B_cover] = measure(db, sql_b(o[:close_k]))
        run[:cover_index_mb] = db.select_value("SELECT pg_relation_size('lab_ix_ledger_cover')").to_i / 1_048_576
        run[:detection] = detection(db) if hist <= 100_000
        out[:runs] << run
        log "hist=#{hist}: A #{run[:A][:wall_ms_median]} ms, B #{run[:B][:wall_ms_median]} ms, C #{run[:C][:wall_ms_median]} ms, A' #{run[:A_cover][:wall_ms_median]} ms, B' #{run[:B_cover][:wall_ms_median]} ms"
      ensure
        ActiveRecord::Base.connection_pool.disconnect!
        PgSupport.drop(name)
      end
    end
    puts JSON.pretty_generate(out)
  end
end

Sv06Balance.run if $PROGRAM_NAME == __FILE__
