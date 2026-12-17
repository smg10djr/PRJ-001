require "test_helper"

# D10: no triggers; protection is detection (v_auth_errors), a static check of the app code and a backup/restore check.
class Wms::AuthIntegrityTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  AUTH_TABLES = %w[wms_user scope_grant auth_audit].freeze

  setup do
    setup_auth!
    make_user("counter", "COUNTER", "COUNT_EXECUTOR")
    make_user("boss", "SUPERVISOR")
    @hold = shortage_fixture!
  end

  def run_scenario
    id = register_count("counter", @hold)
    Wms::EvidenceService.approve(principal_for("boss"), id)
    run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id))
    run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id)) # replay by the originator
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("boss", "SUPERVISOR"))
    Wms::UserAdmin.disable!(@admin, user_id: @users["boss"])
    id
  end

  test "v_auth_errors is empty after registration, approval, execution, replay, revoke and disable" do
    run_scenario
    assert_auth_clean
    assert_invariants_clean
    assert_equal 0, ActiveRecord::Base.connection.select_value("SELECT count(*) FROM sqlite_master WHERE type='trigger'")
    assert_empty ActiveRecord::Base.connection.select_rows("PRAGMA foreign_key_check")
  end

  test "detection: tampering with the protected tables is visible in v_auth_errors" do
    id = run_scenario
    db = ActiveRecord::Base.connection
    db.execute("DELETE FROM auth_audit WHERE kind='APPROVAL_COMMITTED' AND evidence_id=#{id}")
    db.execute("DELETE FROM auth_audit WHERE kind='REVOKED' AND audit_id=(SELECT min(audit_id) FROM auth_audit WHERE kind='REVOKED')")
    kinds = Wms::Sql.all("SELECT error FROM v_auth_errors").map { |r| r[:error] }
    assert_includes kinds, "APPROVAL_WITHOUT_ORIGIN"
    assert_includes kinds, "REVOKE_WITHOUT_AUDIT"
  end

  test "detection: an open grant of a disabled user is reported" do
    db = ActiveRecord::Base.connection
    db.execute("UPDATE wms_user SET status='DISABLED', disabled_at=created_at WHERE user_id=#{@users['boss']}")
    assert_includes Wms::Sql.all("SELECT error FROM v_auth_errors").map { |r| r[:error] }, "OPEN_GRANT_OF_DISABLED_USER"
  end

  test "static: app code never uses REPLACE or deletes from the three auth tables" do
    roots = [Rails.root.join("app"), Rails.root.join("lib"), Rails.root.join("bin")]
    files = roots.flat_map { |r| Dir[r.join("**", "*")].select { |f| File.file?(f) } }
    refute_empty files
    offenders = files.filter_map do |file|
      text = File.read(file, encoding: "UTF-8")
      hit = text.match?(/\bREPLACE\s+INTO\b|\bOR\s+REPLACE\b/i) ||
            text.match?(/\bDELETE\s+FROM\s+(#{AUTH_TABLES.join('|')})\b/i) ||
            text.match?(/\b(WmsUser|ScopeGrant|AuthAudit)\b.*\b(delete_all|destroy_all|upsert)/)
      file.to_s.sub("#{Rails.root}/", "") if hit
    end
    assert_empty offenders
    assert files.none? { |f| File.read(f, encoding: "UTF-8").match?(/CREATE\s+TRIGGER/i) }
  end

  test "a VACUUM INTO backup opens with the same rows and an empty v_auth_errors" do
    run_scenario
    db = ActiveRecord::Base.connection
    backup = Rails.root.join("tmp", "test_dbs", "backup-#{SecureRandom.hex(4)}.sqlite3").to_s
    db.execute("VACUUM INTO '#{backup}'")
    counts = AUTH_TABLES + %w[count_evidence command_receipt]
    original = counts.to_h { |t| [t, db.select_value("SELECT count(*) FROM #{t}")] }
    copy = SQLite3::Database.new(backup, readonly: true)
    begin
      assert_equal original, counts.to_h { |t| [t, copy.get_first_value("SELECT count(*) FROM #{t}")] }
      assert_equal [], copy.execute("SELECT * FROM v_auth_errors")
      assert_equal [["ok"]], copy.execute("PRAGMA integrity_check")
      assert_equal [], copy.execute("PRAGMA foreign_key_check")
    ensure
      copy.close
      FileUtils.rm_f(backup)
    end
  end
end
