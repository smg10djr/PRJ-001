# PRJ-001 harness: one command that runs every SQLite verification and exits non-zero on failure.
# Writes no file (bin/a7.rb and bin/crosswalk.rb, which rewrite results/, are deliberately excluded).
#
#   ruby bin/check.rb              # full: tests 151 + EX-007 + invariants (about 20 s)
#   ruby bin/check.rb --fast       # EX-007 + invariants only (about 3 s), used by the edit hook
#   ruby bin/check.rb --only a7,invariants
#   ruby bin/check.rb --list
#
# Windows: check.cmd, or `ruby bin\check.rb` from app\prj001. Bundler is loaded automatically.
require "rbconfig"
require "open3"

ROOT = File.expand_path("..", __dir__)
LABS = File.expand_path("../labs", ROOT)

Step = Struct.new(:id, :label, :file, :args, :fast)
STEPS = [
  Step.new("ex007", "EX-007 SQLite 28 tables/78 rows, FK, integrity", "test/sqlite_check.rb", [], true),
  Step.new("invariants", "Ledger/balance invariants after every EX-007 step", "test/invariant_check.rb", [], true),
  Step.new("a7", "Regression suite incl. EX-008 (EX8-01~05) and P04/P05", "test/a7_test.rb", %w[--seed 1234], false),
  Step.new("precision", "ADR-DEV-005 3-decimal quantities", "test/precision_test.rb", %w[--seed 1234], false),
  Step.new("reservation", "BE-007 reservation (labs/be007)", File.join(LABS, "be007/reservation_test.rb"), %w[--seed 1234], false),
  Step.new("daily", "P03-04 daily reconciliation (labs/p03_04)", File.join(LABS, "p03_04/integrity_test.rb"), %w[--seed 1234], false),
  Step.new("recheck", "P05 policy regression (labs/review_p05_chatgpt)", File.join(LABS, "review_p05_chatgpt/recheck.rb"), %w[--seed 1234], false),
  Step.new("p06", "P06 integrated scenarios, contention, rollback, daily reconciliation", "test/p06_test.rb", %w[--seed 1234], false)
].freeze

def usage
  puts File.read(__FILE__).lines.drop(1).take_while { |l| l.start_with?("#") }.map { |l| l.sub(/^# ?/, "") }
  STEPS.each { |s| puts format("  %-12s %s%s", s.id, s.label, s.fast ? "  [fast]" : "") }
end

args = ARGV.dup
if args.delete("--list") || args.delete("-h") || args.delete("--help")
  usage
  exit 0
end
fast = args.delete("--fast")
only = (i = args.index("--only")) ? args.slice!(i, 2).last.to_s.split(",") : nil
verbose = args.delete("-v") || args.delete("--verbose")
abort "unknown arguments: #{args.join(' ')} (see --list)" unless args.empty?

steps = STEPS.select { |s| only ? only.include?(s.id) : (!fast || s.fast) }
abort "no step matches --only #{only.join(',')} (see --list)" if steps.empty?

env = {
  "BUNDLE_GEMFILE" => File.join(ROOT, "Gemfile"),
  "LANG" => ENV["LANG"].to_s.empty? ? "C.UTF-8" : ENV["LANG"] # sqlite3 gem rejects Korean SQL comments under LANG=C
}
ruby = RbConfig.ruby
results = steps.map do |s|
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  out, status = Open3.capture2e(env, ruby, "-Eutf-8:utf-8", "-rbundler/setup", s.file, *s.args, chdir: ROOT)
  secs = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  summary = out.lines.grep(/^(PASS|\d+ runs,)/).last&.strip || out.lines.last&.strip.to_s
  ok = status.success?
  puts format("%-4s %-12s %5.1fs  %s", ok ? "PASS" : "FAIL", s.id, secs, summary)
  if !ok || verbose
    tail = out.lines.reject { |l| l.include?("/gems/") }.last(40)
    puts tail.map { |l| "     | #{l}" }.join
  end
  [s, ok]
end

failed = results.reject(&:last).map { |s, _| s.id }
puts "-" * 60
if failed.empty?
  puts "CHECK PASS (#{results.size} steps#{fast ? ', fast' : ''}). SQLite only: PostgreSQL locking/concurrency is not verified."
else
  puts "CHECK FAIL: #{failed.join(', ')}"
  exit 1
end
