# PRJ-001 harness: one command that runs every SQLite verification and exits non-zero on failure.
# Writes no file (bin/a7.rb and bin/crosswalk.rb, which rewrite results/, are deliberately excluded).
#
#   ruby bin/check.rb              # full: engine tests 151 + EX-007 + invariants (about 20 s) + harness.yml suites
#   ruby bin/check.rb --fast       # EX-007 + invariants (about 3 s) + suites marked fast
#   ruby bin/check.rb --only a7,invariants
#   ruby bin/check.rb --list
#
# Extra suites (for example the P09 Rails app) are declared in the repository's harness.yml.
# P07 (ADR-DEV-018 Q14): a suite with `requires_env: DATABASE_URL` (the PostgreSQL suites) runs only when that variable
# is set, and is reported as SKIP otherwise, so a PC without PostgreSQL still passes. Every other step runs with
# DATABASE_URL removed from its environment, so the SQLite steps can never switch to PostgreSQL.
# Windows: check.cmd, or `ruby bin\check.rb` from app\prj001. Bundler is loaded automatically.
require "rbconfig"
require "open3"
require "yaml"

ROOT = File.expand_path("..", __dir__)
REPO = File.expand_path("../..", ROOT)
LABS = File.expand_path("../labs", ROOT)
RUBY = RbConfig.ruby

# argv runs with chdir: dir. A Gemfile in dir is exported as BUNDLE_GEMFILE.
Step = Struct.new(:id, :label, :dir, :argv, :fast, :env, :requires_env, keyword_init: true)

def engine(id, label, file, fast: false, seed: true)
  argv = [RUBY, "-Eutf-8:utf-8", "-rbundler/setup", file, *(seed ? %w[--seed 1234] : [])]
  Step.new(id: id, label: label, dir: ROOT, argv: argv, fast: fast, env: {})
end

ENGINE_STEPS = [
  engine("ex007", "EX-007 SQLite 28 tables/78 rows, FK, integrity", "test/sqlite_check.rb", fast: true, seed: false),
  engine("invariants", "Ledger/balance invariants after every EX-007 step", "test/invariant_check.rb", fast: true, seed: false),
  engine("a7", "Regression suite incl. EX-008 (EX8-01~05) and P04/P05", "test/a7_test.rb"),
  engine("precision", "ADR-DEV-005 3-decimal quantities", "test/precision_test.rb"),
  engine("reservation", "BE-007 reservation (labs/be007)", File.join(LABS, "be007/reservation_test.rb")),
  engine("daily", "P03-04 daily reconciliation (labs/p03_04)", File.join(LABS, "p03_04/integrity_test.rb")),
  engine("recheck", "P05 policy regression (labs/review_p05_chatgpt)", File.join(LABS, "review_p05_chatgpt/recheck.rb")),
  engine("p06", "P06 integrated scenarios, contention, rollback, daily reconciliation", "test/p06_test.rb")
].freeze

def harness_suites(path = ENV["PRJ001_HARNESS"] || File.join(REPO, "harness.yml"))
  return [] unless File.exist?(path)
  doc = YAML.safe_load(File.read(path, encoding: "UTF-8")) || {}
  (doc["suites"] || []).map do |s|
    %w[id dir command].each { |k| abort "harness.yml: suite #{s.inspect} needs #{k}" unless s[k] }
    argv = Array(s["command"]).map(&:to_s)
    argv[0] = RUBY if argv[0] == "ruby" # same interpreter as this script, independent of Windows PATH
    Step.new(id: s["id"].to_s, label: s["label"].to_s, dir: File.expand_path(s["dir"], REPO), argv: argv,
             fast: s["fast"] == true, env: (s["env"] || {}).to_h { |k, v| [k.to_s, v.to_s] },
             requires_env: s["requires_env"]&.to_s)
  end
end

# AUTO-13-01: run each generated test in a fresh process. Explicit suites
# (including the pinned pilot01 regression) already cover their own file.
steps_all = ENGINE_STEPS + harness_suites
Dir.glob("test/auto_cases/*_test.rb", base: ROOT).sort.each do |file|
  next if steps_all.any? { |s| s.dir == ROOT && s.argv == [RUBY, file] && !s.requires_env }
  name = File.basename(file, ".rb")
  abort "invalid auto case name" unless /\A[a-z0-9_]+\z/.match?(name)
  steps_all << Step.new(id: "auto_#{name}", label: file, dir: ROOT, argv: [RUBY, file], fast: false, env: {})
end
dup = steps_all.map(&:id).tally.select { |_, n| n > 1 }.keys
abort "duplicate step id: #{dup.join(', ')}" unless dup.empty?

args = ARGV.dup
if args.delete("--list") || args.delete("-h") || args.delete("--help")
  puts File.read(__FILE__).lines.drop(1).take_while { |l| l.start_with?("#") }.map { |l| l.sub(/^# ?/, "") }
  steps_all.each { |s| puts format("  %-12s %s%s", s.id, s.label, s.fast ? "  [fast]" : "") }
  exit 0
end
fast = args.delete("--fast")
only = (i = args.index("--only")) ? args.slice!(i, 2).last.to_s.split(",") : nil
verbose = args.delete("-v") || args.delete("--verbose")
abort "unknown arguments: #{args.join(' ')} (see --list)" unless args.empty?

steps = steps_all.select { |s| only ? only.include?(s.id) : (!fast || s.fast) }
abort "no step matches --only #{only.join(',')} (see --list)" if steps.empty?

lang = ENV["LANG"].to_s.empty? ? "C.UTF-8" : ENV["LANG"] # sqlite3 gem rejects Korean SQL comments under LANG=C
results = steps.map do |s|
  if s.requires_env && ENV[s.requires_env].to_s.empty?
    # A suite named with --only must run: CI's PostgreSQL job fails here instead of passing on a skip (P07-B, L2).
    if only
      puts format("%-4s %-12s %5s  %s", "FAIL", s.id, "-", "#{s.requires_env} not set but --only asked for #{s.id}")
      next [s, false]
    end
    puts format("%-4s %-12s %5s  %s", "SKIP", s.id, "-", "#{s.requires_env} not set: #{s.label} NOT run")
    next [s, :skip]
  end
  env = { "LANG" => lang }
  env["DATABASE_URL"] = nil unless s.requires_env # SQLite steps never see a PostgreSQL URL
  gemfile = File.join(s.dir, "Gemfile")
  env["BUNDLE_GEMFILE"] = gemfile if File.exist?(gemfile)
  env.merge!(s.env)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  begin
    out, status = Open3.capture2e(env, *s.argv, chdir: s.dir)
    out = out.dup.force_encoding(Encoding::UTF_8).scrub # suites may print UTF-8 under a non-UTF-8 locale
    ok = status.success?
  rescue SystemCallError => e
    out, ok = "cannot run #{s.argv.first} in #{s.dir}: #{e.message}\n", false
  end
  secs = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  summary = out.lines.grep(/^(PASS|\d+ runs,)/).last&.strip || out.lines.last&.strip.to_s
  puts format("%-4s %-12s %5.1fs  %s", ok ? "PASS" : "FAIL", s.id, secs, summary)
  if !ok || verbose
    puts out.lines.reject { |l| l.include?("/gems/") }.last(40).map { |l| "     | #{l}" }.join
  end
  [s, ok]
end

failed = results.select { |_, ok| ok == false }.map { |s, _| s.id }
skipped = results.select { |_, ok| ok == :skip }.map { |s, _| s.id }
pg_ran = results.select { |s, ok| s.requires_env && ok == true }.map { |s, _| s.id }
sqlite_ran = results.select { |s, ok| !s.requires_env && ok == true }.map { |s, _| s.id }
puts "-" * 60
if failed.empty?
  ran = results.size - skipped.size
  # P07-A review L1: name only what actually ran (with --only the SQLite steps may not have run).
  parts = []
  parts << "SQLite steps (#{sqlite_ran.join(', ')}) passed" unless sqlite_ran.empty?
  parts << "PostgreSQL suites (#{pg_ran.join(', ')}) passed" unless pg_ran.empty?
  note = parts.join("; ") + ". " +
         (pg_ran.empty? ? "PostgreSQL not run: PostgreSQL locking/concurrency is not verified." :
                          "PostgreSQL throughput, period-close starvation (P08) and server crash recovery are not verified.")
  note += " SQLite steps did not run." if sqlite_ran.empty?
  puts "CHECK PASS (#{ran} steps#{fast ? ', fast' : ''}#{skipped.empty? ? '' : ", skipped: #{skipped.join(', ')}"}). #{note}"
else
  puts "CHECK FAIL: #{failed.join(', ')}"
  exit 1
end
