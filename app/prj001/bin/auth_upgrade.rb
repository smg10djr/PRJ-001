# AUTH-04 stage D (task doc section 5). Upgrades an EXISTING SQLite file to the 16_auth.sql schema.
#   ruby -rbundler/setup bin/auth_upgrade.rb --check DBFILE   read-only report, writes nothing
#   ruby -rbundler/setup bin/auth_upgrade.rb --apply DBFILE   backup (VACUUM INTO), rebuild count_evidence, load 16
# Test databases are built fresh from db/*.sql and do not need this. Past numeric actors (counted_by, approved_by)
# are never linked to users: APPROVED evidence keeps approved_grant_id NULL, so user mode will not consume it
# (cancel it and observe/approve again). The original file is never deleted; a failed apply rolls back.
require "sqlite3"
require "fileutils"
require "time"

module AuthUpgrade
  DB_DIR = File.expand_path("../db", __dir__)
  class Failed < StandardError; end

  module_function

  def read_sql(name) = File.read(File.join(DB_DIR, "#{name}.sql"), encoding: "UTF-8")

  def tables(db) = db.execute("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'").flatten

  def columns(db, table) = db.execute("PRAGMA table_info(#{table})").map { |r| r[1] }

  def applied?(db) = tables(db).include?("scope_grant") && columns(db, "count_evidence").include?("approved_grant_id")

  # Read-only report. Opens the file with readonly: true.
  def check(path)
    raise Failed, "no such file" unless File.file?(path)

    db = SQLite3::Database.new(path, readonly: true)
    report = { applied: false, evidence_table: false, open_evidence: [], counted_by: [], approved_by: [],
               integrity: db.execute("PRAGMA integrity_check").flatten,
               foreign_key_violations: db.execute("PRAGMA foreign_key_check").size }
    report[:applied] = applied?(db) if tables(db).include?("count_evidence")
    if tables(db).include?("count_evidence")
      report[:evidence_table] = true
      report[:open_evidence] = db.execute("SELECT evidence_id,status,purpose_code FROM count_evidence WHERE status IN ('PENDING','APPROVED') ORDER BY evidence_id")
      report[:counted_by] = db.execute("SELECT DISTINCT counted_by FROM count_evidence ORDER BY 1").flatten
      report[:approved_by] = db.execute("SELECT DISTINCT approved_by FROM count_evidence WHERE approved_by IS NOT NULL ORDER BY 1").flatten
    end
    report
  ensure
    db&.close
  end

  def apply(path, out: $stdout)
    raise Failed, "no such file" unless File.file?(path)

    db = SQLite3::Database.new(path)
    if tables(db).include?("count_evidence") && applied?(db)
      out.puts "already applied: nothing to do"
      return :already
    end
    backup = backup!(db, path, out)
    db.execute("PRAGMA foreign_keys=OFF")
    begin
      db.transaction(:immediate) do
        before = rebuild!(db)
        verify!(db, before)
      end
    rescue StandardError => e
      out.puts "FAILED: #{e.class}: #{e.message}"
      out.puts "rolled back. original file untouched; backup: #{backup}"
      raise
    ensure
      db.execute("PRAGMA foreign_keys=ON")
    end
    out.puts "applied. backup: #{backup}"
    out.puts "APPROVED/PENDING evidence keeps approved_grant_id NULL: cancel it, then observe and approve again in user mode."
    :applied
  ensure
    db&.close
  end

  def backup!(db, path, out)
    backup = "#{path}.auth04-backup-#{Time.now.utc.strftime('%Y%m%dT%H%M%S%6NZ')}"
    raise Failed, "backup file exists" if File.exist?(backup)

    db.execute("VACUUM INTO '#{backup.gsub("'", "''")}'")
    copy = SQLite3::Database.new(backup, readonly: true)
    begin
      raise Failed, "backup integrity" unless copy.execute("PRAGMA integrity_check").flatten == ["ok"]
      raise Failed, "backup table list" unless tables(copy).sort == tables(db).sort
      tables(db).each do |t|
        raise Failed, "backup row count: #{t}" unless copy.get_first_value("SELECT count(*) FROM #{t}") == db.get_first_value("SELECT count(*) FROM #{t}")
      end
    ensure
      copy.close
    end
    out.puts "backup verified: #{backup}"
    backup
  end

  # Returns the row counts taken before the change.
  def rebuild!(db)
    counts = tables(db).to_h { |t| [t, db.get_first_value("SELECT count(*) FROM #{t}").to_i] }
    if counts.key?("count_evidence")
      scratch = SQLite3::Database.new(":memory:")
      scratch.execute_batch(read_sql("15_count_evidence"))
      create = scratch.get_first_value("SELECT sql FROM sqlite_master WHERE type='table' AND name='count_evidence'")
      extra = scratch.execute("SELECT sql FROM sqlite_master WHERE type='index' AND tbl_name='count_evidence' AND sql IS NOT NULL").flatten
      scratch.close
      raise Failed, "unexpected objects reference count_evidence" if db.execute(
        "SELECT name FROM sqlite_master WHERE sql LIKE '%count_evidence%' AND name<>'count_evidence'").any?

      old_cols = columns(db, "count_evidence")
      db.execute_batch(create.sub("CREATE TABLE count_evidence", "CREATE TABLE count_evidence_new"))
      new_cols = columns(db, "count_evidence_new")
      raise Failed, "old column missing in new table" unless (old_cols - new_cols).empty?

      list = old_cols.join(",")
      db.execute("INSERT INTO count_evidence_new(#{list}) SELECT #{list} FROM count_evidence")
      db.execute("DROP TABLE count_evidence")
      db.execute("ALTER TABLE count_evidence_new RENAME TO count_evidence")
      extra.each { |sql| db.execute(sql) }
      db.execute_batch(read_sql("16_auth"))
    else
      db.execute_batch(read_sql("15_count_evidence"))
      db.execute_batch(read_sql("16_auth"))
    end
    counts
  end

  def verify!(db, before)
    raise Failed, "foreign_key_check" unless db.execute("PRAGMA foreign_key_check").empty?
    raise Failed, "integrity_check" unless db.execute("PRAGMA integrity_check").flatten == ["ok"]
    before.each do |table, n|
      raise Failed, "row count changed: #{table}" unless db.get_first_value("SELECT count(*) FROM #{table}").to_i == n
    end
    raise Failed, "v_auth_errors not empty" unless db.execute("SELECT * FROM v_auth_errors").empty?
    raise Failed, "trigger found" unless db.get_first_value("SELECT count(*) FROM sqlite_master WHERE type='trigger'").to_i.zero?
  end
end

if $PROGRAM_NAME == __FILE__
  mode, file = ARGV
  abort "usage: auth_upgrade.rb --check|--apply DBFILE" unless %w[--check --apply].include?(mode) && file
  begin
    if mode == "--check"
      r = AuthUpgrade.check(file)
      r.each { |k, v| puts "#{k}: #{v.inspect}" }
    else
      AuthUpgrade.apply(file)
    end
  rescue AuthUpgrade::Failed => e
    abort "auth_upgrade: #{e.message}"
  end
end
