# SV-05 A (SV-T08): shipment path on PostgreSQL. 50 partial SHIP_CONFIRM calls (1 unit each) from the EX-007 STEP 14 state,
# with synthetic net-zero history added before the first call. Same seed (EX-007), same warm-up (5 calls discarded), single session.
#   cd app/prj001; DATABASE_URL=postgres://postgres@localhost:5433/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/ship_measure.rb [--max 1000000] [--only hot,spread_own,spread_same] [--calls 50]
require_relative "pg_support05"

MAX = (i = ARGV.index("--max")) ? ARGV[i + 1].to_i : 1_000_000
KINDS = ((i = ARGV.index("--only")) ? ARGV[i + 1] : "hot,spread_own,spread_same").split(",")
CALLS = (i = ARGV.index("--calls")) ? ARGV[i + 1].to_i : 50
WARM = 5
PER = (i = ARGV.index("--per")) ? ARGV[i + 1].to_i : 11 # legs per extra slice (1 = opening leg only: as many slices as legs)
SCALES = [0, 1_000, 100_000, 1_000_000].select { |s| s <= MAX }
STAGE = 3 # STEP 13 moves the pick into slice 3 (staging); SHIP decrements it
FULL_CHECK = <<~SQL # test-only whole-table comparison (SQL-09: kept apart from the business call)
  SELECT COUNT(*) FROM stock_slice s LEFT JOIN (SELECT slice_id, SUM(on_hand_delta) t FROM stock_ledger WHERE slice_id IS NOT NULL GROUP BY slice_id) h
    ON h.slice_id = s.slice_id WHERE ROUND(s.on_hand_qty - COALESCE(h.t,0), 3) <> 0
SQL

def run_case(kind, total)
  Sv05.with_fresh_db do |db, name|
    lab = Sv05.lab_steps([*1..14, 17, 18]) # 80 units picked and checked: enough for warm-up plus 50 one-unit shipments
    ol = lab.results[9]["line_ids"].first
    cid = lab.results[13]["commitment_id"]
    t_load = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    if total.positive?
      case kind
      when "hot" then Sv05.hot_history(db, STAGE, total)
      when "spread_own" then Sv05.spread_history(db, total / PER, PER, products: :own)
      when "spread_same" then Sv05.spread_history(db, total / PER, PER, products: :same)
      end
    end
    db.execute("ANALYZE")
    load_s = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t_load).round(1)
    meter = Sv05::Meter.new(db)
    calls = []
    (WARM + CALLS).times do |n|
      key = "SV05-#{n}"
      r = meter.call { lab.step("15_ship", outbound_line_id: ol, commitment_id: cid, request_key: key, source_id: key, ship_qty: 1) }
      raise "ship failed: #{r[:out].inspect}" unless r[:out].is_a?(Hash) && r[:out]["shipment_id"]
      calls << r if n >= WARM
    end
    # test-only: the whole-table check and the error views, timed apart from the business calls
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    raise "full check found errors" unless db.select_value(FULL_CHECK).to_i.zero?
    full_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1000).round(1)
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    views = Sv05::PG_VIEWS_OK.call(db)
    view_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1000).round(1)
    # EXPLAIN (ANALYZE, BUFFERS) of the statements that cost most in one call (templates by summed ms over all measured calls)
    sample = calls.last[:events].select { |e| e[:phase] == "TX" }
    top = calls.flat_map { |c| c[:events].select { |e| e[:phase] == "TX" } }.group_by { |e| e[:sql] }
               .map { |sql, es| [sql, es.sum { |e| e[:ms] }, es.size] }.sort_by { |_, ms, _| -ms }.first(4)
    plans = top.map do |sql, ms, n|
      ev = sample.find { |e| e[:sql] == sql }
      { sql: sql[0, 150], total_ms: ms.round(1), calls: n, plan: ev && Sv05.explain(db, sql, ev[:binds]) }
    end
    { kind: kind, total_history_legs: total, ledger_rows: db.select_value("SELECT COUNT(*) FROM stock_ledger").to_i,
      slices: db.select_value("SELECT COUNT(*) FROM stock_slice").to_i, db_mb: Sv05.db_size_mb(db), load_s: load_s,
      sql_per_call: Sv05.summarize(calls.map { |c| c[:sql] }), tx_sql: Sv05.summarize(calls.map { |c| c[:tx_sql] }),
      wall_ms: Sv05.summarize(calls.map { |c| c[:wall_ms] }), tx_ms: Sv05.summarize(calls.map { |c| c[:ms_tx] }),
      pre_ms: Sv05.summarize(calls.map { |c| c[:ms_pre] }), lock_ms: Sv05.summarize(calls.map { |c| c[:lock_ms] }),
      lock_stmts: calls.first[:lock_stmts], rows_read: Sv05.summarize(calls.map { |c| c[:rows] }), seq_scans: Sv05.summarize(calls.map { |c| c[:seq_scans] }),
      blocks_hit: Sv05.summarize(calls.map { |c| c[:blk_hit] }), blocks_read: Sv05.summarize(calls.map { |c| c[:blk_read] }),
      test_only_full_check_ms: full_ms, error_views_ms: view_ms, error_views_rows: views, top_statements: plans }
  end
end

module Sv05
  PG_VIEWS_OK = lambda do |db|
    PgSupport::INVARIANT_VIEWS.sum { |v| db.select_rows("SELECT * FROM #{v}").size }
  end
end

results = []
KINDS.each do |kind|
  SCALES.each do |s|
    next if s.zero? && kind != KINDS.first # the baseline (no synthetic history) is the same for every kind
    $stderr.puts "case #{kind} #{s}"
    results << run_case(s.zero? ? "base" : kind, s)
    puts JSON.generate(results.last)
    $stdout.flush
  end
end
