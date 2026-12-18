require "test_helper"

# D11 (disable revokes), D12 (server time only), D15 (bootstrap once), AT20.
class Wms::UserAdminTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  setup do
    setup_auth!
    make_user("counter", "COUNTER", "COUNT_EXECUTOR")
    make_user("boss", "SUPERVISOR", "CANCELLER")
    @hold = shortage_fixture!
  end

  test "bootstrap made a DISABLED system account, one admin, USER_ADMIN grants and one BOOTSTRAP row" do
    system = Wms::Sql.one("SELECT * FROM wms_user WHERE issuer='urn:wms:bootstrap'")
    assert_equal "DISABLED", system[:status]
    assert_equal system[:created_at], system[:disabled_at]
    assert_equal [@admin], Wms::Sql.all("SELECT user_id FROM wms_user WHERE issuer=?", ISSUER).map { |r| r[:user_id] }.first(1)
    assert_equal %w[USER_ADMIN USER_ADMIN], Wms::Sql.all("SELECT role_code FROM scope_grant WHERE user_id=?", @admin).map { |r| r[:role_code] }
    assert_equal 1, audit_rows("BOOTSTRAP").size
    assert_equal "OPS", audit_rows("BOOTSTRAP").first[:channel]
    assert_auth_clean
  end

  test "D15 bootstrap runs once: not on a used database and not twice" do
    assert_equal "NOT_EMPTY", assert_raises(Wms::ServiceError) { Wms::Bootstrap.call(issuer: "i", subject: "s", scopes: [[1, 1]]) }.message
    # even with the table emptied by hand, the unique BOOTSTRAP index stops a second run
    db = ActiveRecord::Base.connection
    db.execute("PRAGMA foreign_keys=OFF")
    %w[scope_grant wms_user].each { |t| db.execute("DELETE FROM #{t}") }
    db.execute("PRAGMA foreign_keys=ON")
    assert_equal "ALREADY_BOOTSTRAPPED", assert_raises(Wms::ServiceError) { Wms::Bootstrap.call(issuer: "i", subject: "s", scopes: [[1, 1]]) }.message
  end

  test "D15 bootstrap input is validated and the reserved issuer is refused" do
    rebuild_database! # a fresh database for this case
    assert_equal "SCOPE", assert_raises(Wms::ServiceError) { Wms::Bootstrap.call(issuer: "i", subject: "s", scopes: []) }.message
    assert_equal "RESERVED", assert_raises(Wms::ServiceError) { Wms::Bootstrap.call(issuer: "urn:wms:bootstrap", subject: "s", scopes: [[1, 1]]) }.message
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM wms_user")
  end

  test "R-09 a scope that does not exist is a ServiceError, not a raw database error" do
    rebuild_database!
    assert_equal "SCOPE", assert_raises(Wms::ServiceError) { Wms::Bootstrap.call(issuer: "i", subject: "s", scopes: [[99, 99]]) }.message
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM wms_user")
  end

  test "only an ACTIVE USER_ADMIN may administer; self grant and self disable are refused" do
    assert_equal "DENIED", assert_raises(Wms::ServiceError) { Wms::UserAdmin.create_user!(@users["boss"], issuer: ISSUER, subject: "x") }.message
    assert_equal "DENIED", assert_raises(Wms::ServiceError) { Wms::UserAdmin.grant!(@users["boss"], user_id: @users["counter"], warehouse_id: 1, owner_id: 1, role: "VIEWER") }.message
    assert_equal "SELF_ADMIN", assert_raises(Wms::ServiceError) { Wms::UserAdmin.grant!(@admin, user_id: @admin, warehouse_id: 1, owner_id: 1, role: "VIEWER") }.message
    assert_equal "SELF_ADMIN", assert_raises(Wms::ServiceError) { Wms::UserAdmin.disable!(@admin, user_id: @admin) }.message
    assert_equal "ROLE", assert_raises(Wms::ServiceError) { Wms::UserAdmin.grant!(@admin, user_id: @users["boss"], warehouse_id: 1, owner_id: 1, role: "ROOT") }.message
    assert_equal "GRANT_EXISTS", assert_raises(Wms::ServiceError) { Wms::UserAdmin.grant!(@admin, user_id: @users["boss"], warehouse_id: 1, owner_id: 1, role: "CANCELLER") }.message
  end

  test "an administrator of one pair cannot grant on another pair" do
    admin2 = make_user("admin2")
    Wms::UserAdmin.grant!(@admin, user_id: admin2, warehouse_id: 1, owner_id: 1, role: "USER_ADMIN")
    assert_equal "DENIED", assert_raises(Wms::ServiceError) { Wms::UserAdmin.grant!(admin2, user_id: @users["boss"], warehouse_id: 1, owner_id: 2, role: "VIEWER") }.message
  end

  test "new user numbers never reuse a number held by legacy evidence" do
    db = ActiveRecord::Base.connection
    id = register_count("counter", @hold)
    db.execute("UPDATE count_evidence SET counted_by=5000 WHERE evidence_id=#{id}")
    assert_operator Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: "later"), :>, 5000
  end

  # P07-C review L-1 (ADR-DEV-018 Q18) on SQLite: unique violations are not all USER_EXISTS.
  test "Q18 the same issuer+subject twice is USER_EXISTS with no second row or USER_CREATED" do
    Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: "frank")
    created = audit_rows("USER_CREATED").size
    assert_equal "USER_EXISTS", assert_raises(Wms::ServiceError) { Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: "frank") }.message
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM wms_user WHERE issuer=? AND subject='frank'", ISSUER)
    assert_equal created, audit_rows("USER_CREATED").size
  end

  test "Q18 a number taken by another account is retried with a new number, not answered USER_EXISTS" do
    real = Wms::UserAdmin.method(:next_user_id)
    taken = [@admin] # the first attempt computes a number that already exists (as a concurrent creation would)
    id = Wms::UserAdmin.stub(:next_user_id, -> { taken.shift || real.call }) do
      Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: "gina")
    end
    assert_empty taken
    refute_equal @admin, id
    assert_equal "gina", Wms::Sql.value("SELECT subject FROM wms_user WHERE user_id=?", id)
    assert_equal 1, audit_rows("USER_CREATED").count { |r| r[:checked_user_id] == id }
  end

  test "Q18 a number that keeps colliding stops after 3 attempts with the unique violation, not USER_EXISTS" do
    calls = 0
    err = Wms::UserAdmin.stub(:next_user_id, -> { calls += 1; @admin }) do
      assert_raises(ActiveRecord::RecordNotUnique) { Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: "hank") }
    end
    assert_equal Wms::UserAdmin::USER_ID_ATTEMPTS, calls
    assert_equal [500, "DB_ERROR"], Wms::ErrorMapper.call(err).to_a.first(2)
    assert_nil Wms::Sql.value("SELECT 1 FROM wms_user WHERE subject='hank'")
  end

  test "D11 disable revokes every open grant in one step with one REVOKED row each, then USER_DISABLED" do
    ids = Wms::Sql.all("SELECT grant_id FROM scope_grant WHERE user_id=? ORDER BY grant_id", @users["boss"]).map { |r| r[:grant_id] }
    before = audit_rows.size
    Wms::UserAdmin.disable!(@admin, user_id: @users["boss"])
    assert_equal [ids.size, ids.size], [Wms::Sql.value("SELECT count(*) FROM scope_grant WHERE user_id=? AND revoked_at IS NOT NULL AND revoked_by=?", @users["boss"], @admin)] * 2
    new_rows = audit_rows.drop(before)
    assert_equal ["REVOKED"] * ids.size + ["USER_DISABLED"], new_rows.map { |r| r[:kind] }
    assert_equal ids.sort, new_rows.first(ids.size).map { |r| r[:grant_id] }.sort
    assert_equal "DISABLED", Wms::Sql.value("SELECT status FROM wms_user WHERE user_id=?", @users["boss"])
    assert_auth_clean
  end

  test "D11 a failure during disable leaves the user ACTIVE and every grant open" do
    failing = ->(**kw) { kw[:kind] == "USER_DISABLED" ? raise("audit down") : Wms::Sql.insert("auth_audit", kw.merge(attempt_id: "x", decision: "ALLOW", reason_code: "OK", policy_version: "v", channel: "API", occurred_at: 1)) }
    assert_raises(RuntimeError) { Wms::Audit.stub(:write!, failing) { Wms::UserAdmin.disable!(@admin, user_id: @users["boss"]) } }
    assert_equal "ACTIVE", Wms::Sql.value("SELECT status FROM wms_user WHERE user_id=?", @users["boss"])
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM scope_grant WHERE user_id=? AND revoked_at IS NOT NULL", @users["boss"])
  end

  # AT20
  test "AT20 after disable and enable the old grants are dead: approval and consumption stay impossible" do
    id = register_count("counter", @hold)
    Wms::EvidenceService.approve(principal_for("boss"), id)
    Wms::UserAdmin.disable!(@admin, user_id: @users["boss"])
    assert_raises(BusinessEngine::Error) { Wms::EvidenceService.cancel(principal_for("boss"), id, reason: "NO_NEED") }
    Wms::UserAdmin.enable!(@admin, user_id: @users["boss"])
    assert_equal "ACTIVE", Wms::Sql.value("SELECT status FROM wms_user WHERE user_id=?", @users["boss"])
    assert_nil Wms::Sql.value("SELECT grant_id FROM scope_grant WHERE user_id=? AND revoked_at IS NULL", @users["boss"])
    before = table_snapshot.slice("stock_slice", "stock_ledger", "work_event", "command_receipt")
    assert_equal "MANAGER_REQUIRED", assert_raises(BusinessEngine::Error) { run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id)) }.message
    assert_equal before, table_snapshot.slice("stock_slice", "stock_ledger", "work_event", "command_receipt")
    other = register_count("counter", @hold, ref: "again")
    assert_raises(BusinessEngine::Error) { Wms::EvidenceService.approve(principal_for("boss"), other) } # no SUPERVISOR grant now
    Wms::UserAdmin.grant!(@admin, user_id: @users["boss"], warehouse_id: 1, owner_id: 1, role: "SUPERVISOR")
    Wms::EvidenceService.approve(principal_for("boss"), other)
    assert_equal "APPROVED", evidence_status(other)
  end

  test "enable refuses the bootstrap system account and an account that is already ACTIVE" do
    system = Wms::Sql.value("SELECT user_id FROM wms_user WHERE issuer='urn:wms:bootstrap'")
    assert_equal "RESERVED", assert_raises(Wms::ServiceError) { Wms::UserAdmin.enable!(@admin, user_id: system) }.message
    assert_equal "USER_STATE", assert_raises(Wms::ServiceError) { Wms::UserAdmin.enable!(@admin, user_id: @users["boss"]) }.message
  end

  test "D12 times are the server's: revoked_at and disabled_at come from the clock, not from any argument" do
    Wms::Clock.stub(:now_ms, 1_900_000_000_000) do
      Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("boss", "CANCELLER"))
      Wms::UserAdmin.disable!(@admin, user_id: @users["counter"])
    end
    assert_equal 1_900_000_000_000, Wms::Sql.value("SELECT max(revoked_at) FROM scope_grant WHERE user_id=?", @users["boss"])
    assert_equal 1_900_000_000_000, Wms::Sql.value("SELECT disabled_at FROM wms_user WHERE user_id=?", @users["counter"])
    assert_equal [], Wms::UserAdmin.method(:revoke!).parameters.select { |_t, n| %i[at time now revoked_at].include?(n) }
    assert_equal [], Wms::UserAdmin.method(:disable!).parameters.select { |_t, n| %i[at time now disabled_at].include?(n) }
  end

  test "revoke is a conditional update: a second revoke of the same grant is refused" do
    g = grant_id_of("boss", "CANCELLER")
    Wms::UserAdmin.revoke!(@admin, grant_id: g)
    assert_equal "GRANT_STATE", assert_raises(Wms::ServiceError) { Wms::UserAdmin.revoke!(@admin, grant_id: g) }.message
    assert_equal 1, audit_rows("REVOKED").count { |r| r[:grant_id] == g }
  end
end
