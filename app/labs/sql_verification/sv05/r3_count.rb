# SV-05 C3 (ADR-DEV-021 follow-up 3): per path, which SQL statements the STALE_SCOPE re-check (step 6 in the ADR table, the second
# `scope` call inside the transaction) issues, and which of them read a row that the same transaction already locked with FOR UPDATE
# (those could be replaced by comparing the locked row, alternative R3). The engine is NOT changed: the counting module is prepended
# to the Executor inside this script only. Result is a count from the real SQL log, the saving itself is an estimate.
#   cd app/prj001; DATABASE_URL=... BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/r3_count.rb
require_relative "pg_support05"

SEEN = Hash.new { |h, k| h[k] = [] } # step => [{sql:, in_tx:, locks_before: [...]}] for each `scope` call made inside a transaction
CUR = { step: nil, log: nil }

module ScopeTrace
  private

  def scope
    return super unless ActiveRecord::Base.connection.transaction_open?
    before = []
    sub = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, p| before << p[:sql] if p[:name] != "SCHEMA" }
    out = super
    ActiveSupport::Notifications.unsubscribe(sub)
    SEEN[CUR[:step]] << { stmts: before, locks_before: CUR[:log].dup }
    out
  end
end

class TraceLab < FullLab
  def execute_step(n)
    CUR[:step] = n
    CUR[:log] = []
    sub = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, p|
      CUR[:log] << p[:sql] if p[:sql] =~ /FOR (UPDATE|SHARE)/i && CUR[:step] == n
    end
    super
  ensure
    ActiveSupport::Notifications.unsubscribe(sub) if sub
  end
end

def tables_of(sql) = sql.scan(/\bFROM "?([a-z_]+)"?/i).flatten.uniq

BusinessEngine::Executor.prepend(ScopeTrace)
rows = []
Sv05.with_fresh_db do |_db, _|
  lab = TraceLab.new
  (1..20).each { |i| lab.results[i] = lab.execute_step(i) }
  SEEN.each do |step, calls|
    calls.each do |c|
      locked = c[:locks_before].flat_map { |s| tables_of(s) }.uniq
      reread = c[:stmts].select { |s| s =~ /\A\s*SELECT/i }
      removable = reread.select { |s| (tables_of(s) - locked).empty? }
      rows << { step: step, lock_sqls: (ENV["V"] ? c[:locks_before].map{|x| x[0,110]} : nil), rescope_sql: reread.size, tables: reread.flat_map { |s| tables_of(s) }, locked_before: locked,
                removable_by_r3: removable.size, remaining: reread.size - removable.size }
    end
  end
end
puts JSON.pretty_generate(rows)
