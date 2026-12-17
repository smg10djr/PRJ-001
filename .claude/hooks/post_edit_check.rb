# PostToolUse hook (Edit/Write/MultiEdit).
# - Under app/prj001: runs the fast harness check (EX-007 + invariants) and the test related to the file.
# - Under a watch prefix of a harness.yml suite (e.g. the P09 Rails app): runs that suite's fast_command.
# On failure it exits 2 so Claude sees the output and fixes the cause. It never edits files or rewrites results/.
# Set PRJ001_HOOK_TESTS=0 to skip (e.g. during a long multi-file refactor; run bin/check.rb at the end).
require "json"
require "open3"
require "rbconfig"
require "yaml"

exit 0 if ENV["PRJ001_HOOK_TESTS"] == "0"
$stdin.set_encoding("UTF-8")
input = JSON.parse($stdin.read) rescue exit(0)
ti = input["tool_input"] || {}
root = (ENV["CLAUDE_PROJECT_DIR"] || input["cwd"] || Dir.pwd).tr("\\", "/").chomp("/")
path = ti["file_path"].to_s.tr("\\", "/")
path = path[(root.size + 1)..] if path.downcase.start_with?(root.downcase + "/")
path = path.sub(%r{\A\./}, "")
exit 0 if path.empty?

ruby = RbConfig.ruby
lang = ENV["LANG"].to_s.empty? ? "C.UTF-8" : ENV["LANG"]
runs = [] # [name, dir, env, argv]

# 1) Engine (app/prj001)
app = File.join(root, "app/prj001")
if (m = path.match(%r{(?:\A|/)app/prj001/((?:lib|test|config|db|bin)/.+\.(?:rb|ya?ml|sql|json))\z}i))
  local = m[1]
  # Edited file -> related test, run in addition to the fast check. Unknown lib/config/db files run a7.
  related_map = {
    "lib/outbound_changes.rb" => "test/outbound_policy_test.rb",
    "lib/receipt_document.rb" => "test/receipt_document_test.rb",
    "lib/restrictions.rb" => "test/restrictions_test.rb",
    "lib/shipping.rb" => "test/shipping_test.rb",
    "lib/task_actions.rb" => "test/picking_test.rb",
    "lib/documents.rb" => "test/documents_test.rb",
    "lib/business_engine.rb" => "test/engine_test.rb",
    "lib/rules.rb" => "test/engine_test.rb",
    "lib/plan.rb" => "test/engine_test.rb"
  }
  related =
    if local =~ %r{\Atest/.+_test\.rb\z} then local
    elsif related_map[local] then related_map[local]
    elsif local =~ %r{\A(?:lib|config|db)/} then "test/a7_test.rb"
    end
  env = { "BUNDLE_GEMFILE" => File.join(app, "Gemfile"), "LANG" => lang }
  runs << ["fast check", app, env, [ruby, "bin/check.rb", "--fast"]]
  if related && File.exist?(File.join(app, related))
    runs << [related, app, env, [ruby, "-Eutf-8:utf-8", "-rbundler/setup", related, "--seed", "1234"]]
  end
end

# 2) harness.yml suites (P09 Rails app and later additions)
harness = File.join(root, "harness.yml")
if File.exist?(harness)
  suites = (YAML.safe_load(File.read(harness, encoding: "UTF-8")) || {})["suites"] || []
  suites.each do |s|
    next unless Array(s["watch"]).any? { |w| path.downcase.start_with?(w.to_s.tr("\\", "/").downcase) }
    dir = File.expand_path(s["dir"].to_s, root)
    argv = Array(s["fast_command"] || s["command"]).map(&:to_s)
    argv[0] = ruby if argv[0] == "ruby"
    env = { "LANG" => lang }
    env["BUNDLE_GEMFILE"] = File.join(dir, "Gemfile") if File.exist?(File.join(dir, "Gemfile"))
    (s["env"] || {}).each { |k, v| env[k.to_s] = v.to_s }
    runs << ["suite #{s['id']}", dir, env, argv]
  end
end
exit 0 if runs.empty?

failed = []
report = runs.map do |name, dir, env, argv|
  begin
    out, st = Open3.capture2e(env, *argv, chdir: dir)
    ok = st.success?
  rescue SystemCallError => e
    out, ok = "cannot run #{argv.first} in #{dir}: #{e.message}\n", false
  end
  last = out.lines.grep(/^(CHECK|\d+ runs,)/).last&.strip || out.lines.last&.strip.to_s
  failed << [name, out] unless ok
  "#{ok ? 'PASS' : 'FAIL'} #{name}: #{last}"
end

if failed.empty?
  puts JSON.generate(hookSpecificOutput: { hookEventName: "PostToolUse",
    additionalContext: "[PRJ-001 check after #{path}] #{report.join(' / ')}" })
  exit 0
end
warn "[PRJ-001 check after #{path}] 검증 실패. 검증 조건을 완화하지 말고 원인을 고치세요."
failed.each do |name, out|
  warn "--- #{name}"
  warn out.lines.reject { |l| l.include?("/gems/") }.last(40).join
end
exit 2
