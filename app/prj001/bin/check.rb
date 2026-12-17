# PRJ-001 harness: one command that runs every SQLite verification and exits non-zero on failure.
# Writes no file (bin/a7.rb and bin/crosswalk.rb, which rewrite results/, are deliberately excluded).
#
#   ruby bin/check.rb              # full: engine tests 151 + EX-007 + invariants (about 20 s) + harness.yml suites
#   ruby bin/check.rb --fast       # EX-007 + invariants (about 3 s) + suites marked fast
#   ruby bin/check.rb --only a7,invariants
#   ruby bin/check.rb --list
#
# Extra suites (for example the P09 Rails app) are declared in the repository's harness.yml.
# Windows: check.cmd, or `ruby bin\check.rb` from app\prj001. Bundler is loaded automatically.
require "rbconfig"
require "open3"
require "yaml"

ROOT = File.expand_path("..", __dir__)
REPO = File.expand_path("../..", ROOT)
LABS = File.expand_path("../labs", ROOT)
RUBY = RbConfig.ruby

# argv runs with chdir: dir. A Gemfile in dir is exported as BUNDLE_GEMFILE.
Step = Struct.new(:id, :label, :dir, :argv, :fast, :env, keyword_init: true)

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
             fast: s["fast"] == true, env: (s["env"] || {}).to_h { |k, v| [k.to_s, v.to_s] })
  end
end

steps_all = ENGINE_STEPS + harness_suites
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
  env = { "LANG" => lang }
  gemfile = File.join(s.dir, "Gemfile")
  env["BUNDLE_GEMFILE"] = gemfile if File.exist?(gemfile)
  env.merge!(s.env)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  begin
    out, status = Open3.capture2e(env, *s.argv, chdir: s.dir)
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

failed = results.reject(&:last).map { |s, _| s.id }
puts "-" * 60
if failed.empty?
  puts "CHECK PASS (#{results.size} steps#{fast ? ', fast' : ''}). SQLite only: PostgreSQL locking/concurrency is not verified."
else
  puts "CHECK FAIL: #{failed.join(', ')}"
  exit 1
end
