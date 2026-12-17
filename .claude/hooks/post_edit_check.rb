# PostToolUse hook (Edit/Write/MultiEdit): after a change under app/prj001, runs the fast harness
# check (EX-007 + invariants) and the test file related to the edited file. On failure it exits 2 so
# Claude sees the output and fixes the cause. It never edits files or rewrites results/.
# Set PRJ001_HOOK_TESTS=0 to skip (e.g. during a long multi-file refactor; run bin/check.rb at the end).
require "json"
require "open3"
require "rbconfig"

exit 0 if ENV["PRJ001_HOOK_TESTS"] == "0"
$stdin.set_encoding("UTF-8")
input = JSON.parse($stdin.read) rescue exit(0)
ti = input["tool_input"] || {}
root = (ENV["CLAUDE_PROJECT_DIR"] || input["cwd"] || Dir.pwd).tr("\\", "/").chomp("/")
path = ti["file_path"].to_s.tr("\\", "/")
path = path[(root.size + 1)..] if path.downcase.start_with?(root.downcase + "/")
path = path.sub(%r{\A\./}, "")
m = path.match(%r{(?:\A|/)app/prj001/((?:lib|test|config|db|bin)/.+)\z}i) or exit 0
local = m[1]
exit 0 unless local =~ /\.(rb|ya?ml|sql|json)\z/i

# Edited file -> related test (run in addition to the fast check). Unknown lib/config/db files run a7.
RELATED = {
  "lib/outbound_changes.rb" => "test/outbound_policy_test.rb",
  "lib/receipt_document.rb" => "test/receipt_document_test.rb",
  "lib/restrictions.rb" => "test/restrictions_test.rb",
  "lib/shipping.rb" => "test/shipping_test.rb",
  "lib/task_actions.rb" => "test/picking_test.rb",
  "lib/documents.rb" => "test/documents_test.rb",
  "lib/business_engine.rb" => "test/engine_test.rb",
  "lib/rules.rb" => "test/engine_test.rb",
  "lib/plan.rb" => "test/engine_test.rb"
}.freeze
related =
  if local =~ %r{\Atest/.+_test\.rb\z} then local
  elsif RELATED[local] then RELATED[local]
  elsif local =~ %r{\A(?:lib|config|db)/} then "test/a7_test.rb"
  end

app = File.join(root, "app/prj001")
env = { "BUNDLE_GEMFILE" => File.join(app, "Gemfile"), "LANG" => ENV["LANG"].to_s.empty? ? "C.UTF-8" : ENV["LANG"] }
ruby = RbConfig.ruby
runs = [["fast check", [ruby, "bin/check.rb", "--fast"]]]
runs << [related, [ruby, "-Eutf-8:utf-8", "-rbundler/setup", related, "--seed", "1234"]] if related && File.exist?(File.join(app, related))

failed = []
report = runs.map do |name, cmd|
  out, st = Open3.capture2e(env, *cmd, chdir: app)
  last = out.lines.grep(/^(CHECK|\d+ runs,)/).last&.strip || out.lines.last&.strip.to_s
  failed << [name, out] unless st.success?
  "#{st.success? ? 'PASS' : 'FAIL'} #{name}: #{last}"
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
