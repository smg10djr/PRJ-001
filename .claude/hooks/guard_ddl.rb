# PreToolUse hook (Edit/Write/MultiEdit/NotebookEdit/Bash).
# Asks the user before a DDL file changes, a trigger is written, or a permanent table/column/index
# statement is added outside the isolated labs. It never blocks silently: it returns "ask" with a reason.
# Rules: CLAUDE.md "개발 하네스", ADR-DEV-004 (triggers rejected), user rule "permanent table/index
# changes need separate approval". Pure Ruby, no gems: works in Git Bash, PowerShell and Linux.
require "json"

$stdin.set_encoding("UTF-8")
input = JSON.parse($stdin.read) rescue exit(0)
tool = input["tool_name"].to_s
ti = input["tool_input"] || {}
root = (ENV["CLAUDE_PROJECT_DIR"] || input["cwd"] || Dir.pwd).tr("\\", "/").chomp("/")

DDL_PATHS = %r{(?:\A|/)(app/prj001/db/|app/prj001/db003/|db00\d/|BusinessEngine/be/db/)}i
# Rails (P09 and later): migrations and schema dumps are permanent schema changes.
RAILS_SCHEMA = %r{(?:\A|/)db/(?:migrate/|schema\.rb\z|structure\.sql\z|[a-z_]*schema\.rb\z)}i
LABS = %r{(?:\A|/)app/labs/}i
TRIGGER = /\bcreate\s+(?:temp(?:orary)?\s+)?trigger\b/i
SCHEMA = /\b(?:create\s+(?:unique\s+)?(?:table|index|view)|alter\s+table|drop\s+(?:table|index|view|trigger)|add\s+column|add_column|create_table|add_index|remove_column|remove_index)\b/i
WRITE_CMD = /(?:\bsed\s+-i|>>?|\btee\b|\bmv\b|\brm\b|\bcp\b|\btruncate\b|Set-Content|Add-Content|Out-File|Remove-Item|Move-Item|Copy-Item|\bgit\s+(?:checkout|restore)\b)/i

def rel(path, root)
  p = path.to_s.tr("\\", "/")
  p = p[(root.size + 1)..] if p.downcase.start_with?(root.downcase + "/")
  p.sub(%r{\A\./}, "")
end

def ask(reason)
  puts JSON.generate(hookSpecificOutput: {
    hookEventName: "PreToolUse", permissionDecision: "ask",
    permissionDecisionReason: "[PRJ-001 guard] #{reason}"
  })
  exit 0
end

if tool == "Bash"
  cmd = ti["command"].to_s
  ask("트리거 생성 명령입니다. 트리거는 ADR-DEV-004에서 기각되어 사용자 승인이 필요합니다.") if cmd =~ TRIGGER
  if cmd =~ /\b(?:rails|rake)\s+(?:db:migrate|db:rollback|db:schema:load|db:drop|db:reset|generate\s+migration|g\s+migration)\b/i
    ask("Rails DB 스키마를 바꾸는 명령입니다. 영구 스키마 변경은 ADR과 사용자 승인 후 실행합니다.")
  end
  if cmd =~ SCHEMA && cmd =~ /\b(?:sqlite3|psql|execute|exec)\b/i && cmd !~ %r{app/labs/}i
    ask("영구 테이블·컬럼·인덱스를 바꾸는 DDL 명령입니다. 사용자 승인 후 실행합니다.")
  end
  if cmd =~ WRITE_CMD && cmd =~ %r{(?:app/prj001/db/|app/prj001/db003/|(?:^|[\s"'/])db00\d/|BusinessEngine/be/db/)}i
    ask("DDL 폴더(app/prj001/db 등)를 바꾸는 명령입니다. 승인된 물리 설계와 사용자 확인이 필요합니다.")
  end
  exit 0
end

path = rel(ti["file_path"] || ti["notebook_path"], root)
exit 0 if path.empty?
text = [ti["content"], ti["new_string"], ti["new_source"], *(ti["edits"] || []).map { |e| e["new_string"] }].compact.join("\n")

ask("DDL 파일 #{path} 수정입니다. 승인된 물리 설계·ADR과 사용자 확인이 필요합니다.") if path =~ DDL_PATHS
ask("Rails 마이그레이션·스키마 파일 #{path} 수정입니다. 영구 스키마 변경은 ADR과 사용자 승인 후 진행합니다.") if path =~ RAILS_SCHEMA && path !~ LABS
ask("#{path}에 CREATE TRIGGER가 들어갑니다. 트리거는 ADR-DEV-004에서 기각되었습니다.") if text =~ TRIGGER && path !~ /\.md\z/i
if path !~ LABS && path =~ %r{(?:\A|/)app/prj001/(?:lib|config|bin)/}i && text =~ SCHEMA
  ask("#{path}에 테이블·컬럼·인덱스 변경 구문이 들어갑니다. 영구 스키마 변경은 사용자 승인 후 진행합니다.")
end
exit 0
