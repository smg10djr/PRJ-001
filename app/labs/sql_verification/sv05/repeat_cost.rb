# SV-05 C2/C3 (ADR-DEV-021 follow-up 2 and 3): cost of the repeated reads inside the business transaction, per path, on PostgreSQL.
# Reuses the SV-02 idea (same SQL + same binds inside BEGIN..COMMIT; a repeat with a write in between is a re-read after a change,
# not a duplicate) but is a new file: app/labs/sv02/dup_scan.rb runs on load and stays untouched. No reduction code is written.
#   cd app/prj001; DATABASE_URL=... BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/repeat_cost.rb [--hot 1000000]
# With --hot N the staging slice (3) gets N net-zero history legs before STEP 15 (shipment), so the share can be read at scale.
require "digest"
require_relative "pg_support05"
require_relative "../../../prj001/test/sql_measurement"

HOT = (i = ARGV.index("--hot")) ? ARGV[i + 1].to_i : 0
GROUP_B = /restrictions\.rb:(71|80|109)\b/ # hold/release check duplicates (ADR-DEV-021 group B); every other pure repeat is group A (STALE_SCOPE re-read)

class Repeat < MeasuredFullLab
  attr_reader :tx
  def initialize(hot, db)
    super()
    @hot = hot
    @db = db
    @tx = Hash.new { |h, k| h[k] = [] }
  end

  def execute_step(n)
    Sv05.hot_history(@db, 3, @hot) if @hot.positive? && n == 15 # slice 3 exists since STEP 13
    super
  end

  def compare_tables = @hot.positive? ? {} : super # the 28-table row count is an EX-007 fixed fact; synthetic legs would change it

  def record(payload, ms)
    before = events.size
    super
    return if events.size == before
    ev = events.last
    return unless ev[:phase] == "TX"
    raw = payload[:sql].gsub(/\s+/, " ").strip
    binds = Array(payload[:type_casted_binds].respond_to?(:call) ? payload[:type_casted_binds].call : payload[:type_casted_binds])
    @tx[@step] << { kind: ev[:kind], sql: ev[:sql], key: Digest::SHA1.hexdigest(raw + binds.inspect)[0, 10], ms: ms,
                    from: caller_locations.map(&:to_s).find { |l| l.include?("/prj001/lib/") }.to_s.sub(/.*\/lib\//, "")[/\w+\.rb:\d+/].to_s,
                    lock: raw.match?(/FOR (UPDATE|SHARE)/i), write: %w[INSERT UPDATE DELETE].include?(ev[:kind]) }
  end
end

out = nil
Sv05.with_fresh_db do |db, _|
  lab = Repeat.new(HOT, db)
  lab.run
  rows = []
  lab.tx.each do |step, list|
    pure_extra = []
    list.each_with_index.group_by { |e, _| [e[:sql], e[:key]] }.each do |(sql, _), occ|
      next if occ.size < 2 || !sql.start_with?("SELECT") || sql.match?(/nextval/)
      idx = occ.map(&:last)
      idx.each_cons(2) do |x, y|
        next if list[x..y].any? { |e| e[:write] } # re-read after a write: not a duplicate
        pure_extra << list[y].merge(sql: sql)
      end
    end
    a, b = pure_extra.partition { |e| e[:from] !~ GROUP_B }
    rows << { step: step, tx_sql: list.size, tx_ms: list.sum { |e| e[:ms] }.round(2), lock_stmts: list.count { |e| e[:lock] },
              a_extra: a.size, a_ms: a.sum { |e| e[:ms] }.round(3), b_extra: b.size, b_ms: b.sum { |e| e[:ms] }.round(3),
              a_from: a.map { |e| e[:from] }.tally, b_from: b.map { |e| e[:from] }.tally }
  end
  out = { hot_history: HOT, rows: rows,
          total: { tx_sql: rows.sum { |r| r[:tx_sql] }, tx_ms: rows.sum { |r| r[:tx_ms] }.round(2), a_extra: rows.sum { |r| r[:a_extra] }, a_ms: rows.sum { |r| r[:a_ms] }.round(3),
                   b_extra: rows.sum { |r| r[:b_extra] }, b_ms: rows.sum { |r| r[:b_ms] }.round(3) } }
end
puts JSON.pretty_generate(out)
