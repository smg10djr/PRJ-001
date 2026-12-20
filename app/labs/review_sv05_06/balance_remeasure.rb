# R-03 re-measurement of the SV-06 balance-check alternatives (review SV-05-06-REVIEW-CLAUDE-001). LAB ONLY: throw-away database from the test
# template, dropped afterwards; engine and checks unchanged. Reuses Sv06Balance.build/sql_*/explain_plan. Differences from balance_alt06.rb:
#   * the SAME state is measured in three phases (as built / after VACUUM ANALYZE / after the cover index), so the variants are compared at equal state
#   * variants run round-robin (no order effect), first run and warm runs are reported separately (first run = cold-ish: blocks actually read)
#   cd app/prj001; DATABASE_URL=... BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/review_sv05_06/balance_remeasure.rb --hist 1000000 --warm 15
require "optparse"
require "json"
require_relative "../sql_verification/sv06/balance_alt06"

module R03
  module_function

  def stats(a)
    s = a.sort
    { n: s.size, min: s.first.round(1), median: s[s.size / 2].round(1), p90: s[(s.size * 0.9).floor.clamp(0, s.size - 1)].round(1), max: s.last.round(1) }
  end

  # variants: { name => sql }. Round-robin: first pass = first run of each, then `warm` more passes.
  def phase(db, variants, warm)
    first = {}
    times = Hash.new { |h, k| h[k] = [] }
    last = {}
    (warm + 1).times do |i|
      variants.each do |name, sql|
        m = Sv05::Meter.new(db).call { db.select_value(sql) }
        first[name] = { wall_ms: m[:wall_ms].round(1), blk_read: m[:blk_read], blk_hit: m[:blk_hit], rows: m[:rows] } if i.zero?
        times[name] << m[:wall_ms] unless i.zero?
        last[name] = m
      end
    end
    variants.to_h do |name, sql|
      plan = Sv06Balance.explain_plan(db, sql)
      [name, { first_run: first[name], warm: stats(times[name]), rows_read_warm: last[name][:rows], blk_read_warm: last[name][:blk_read], scans: plan[:scans] }]
    end
  end

  def run
    o = { hist: 1_000_000, warm: 15, close_k: 6 }
    OptionParser.new { |p| p.on("--hist N", Integer) { |v| o[:hist] = v }; p.on("--warm N", Integer) { |v| o[:warm] = v } }.parse!(ARGV)
    require_relative "../../prj001/test_pg/pg_concurrency_support"
    name = PgSupport.fresh_database
    db = ActiveRecord::Base.connection
    out = { opts: o }
    begin
      Sv06Balance.build(db, o[:hist], o[:close_k])
      k = o[:close_k]
      base = { "A" => Sv06Balance.sql_a, "B" => Sv06Balance.sql_b(k), "C" => Sv06Balance.sql_c }
      out[:ledger_rows_of_slice] = db.select_value("SELECT COUNT(*) FROM stock_ledger WHERE slice_id = #{Sv06Balance::SLICE}").to_i
      out[:p0_as_built] = phase(db, base, o[:warm])
      db.execute("VACUUM ANALYZE stock_ledger"); db.execute("VACUUM ANALYZE work_event")
      out[:p1_after_vacuum] = phase(db, base, o[:warm])
      db.execute("CREATE INDEX lab_ix_ledger_cover ON stock_ledger(slice_id, event_id) INCLUDE (on_hand_delta)")
      db.execute("VACUUM ANALYZE stock_ledger")
      out[:p2_with_cover_index] = phase(db, base, o[:warm]) # A and B now run against the cover index (A' and B' of the SV-06 result)
      out[:cover_index_mb] = db.select_value("SELECT pg_relation_size('lab_ix_ledger_cover')").to_i / 1_048_576
    ensure
      ActiveRecord::Base.connection_pool.disconnect!
      PgSupport.drop(name)
    end
    puts JSON.pretty_generate(out)
  end
end

R03.run if $PROGRAM_NAME == __FILE__
