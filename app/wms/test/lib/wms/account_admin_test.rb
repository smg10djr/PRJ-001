require "test_helper"

# AUTH-04 F2 (D17): global account authority versus a scoped USER_ADMIN. F03~F08.
# G = global administrator (configured identity, no scoped grant needed: g2 has none), L = scoped administrator of
# X only, U = ordinary user, V = another user. Scopes: X=(1,1) "Incheon A", Y=(1,2) "Incheon B", Z=(2,1) "Daejeon A".
class Wms::AccountAdminTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  X = [1, 1].freeze
  Y = [1, 2].freeze
  Z = [2, 1].freeze

  setup do
    setup_auth!
    Wms::Sql.run("INSERT OR IGNORE INTO warehouse (warehouse_id) VALUES (2)")
    Wms::Sql.run("INSERT OR IGNORE INTO party (party_id) VALUES (2)")
    configure_wms(account_admins: [[ISSUER, "admin"], [ISSUER, "g2"]])
    @g = @admin
    @g2 = Wms::UserAdmin.create_user!(@g, issuer: ISSUER, subject: "g2") # global with NO scoped grant
    @users["g2"] = @g2
    @l = make_user("L")
    grant(@g, @l, X, "USER_ADMIN")
    @u = make_user("U")
    @v = make_user("V")
  end

  def grant(actor, user, pair, role) = Wms::UserAdmin.grant!(actor, user_id: user, warehouse_id: pair[0], owner_id: pair[1], role: role)

  def refused(code, &block) = assert_equal(code, assert_raises(Wms::ServiceError, &block).message)

  def open_grants(user) = Wms::Sql.all("SELECT * FROM scope_grant WHERE user_id=? AND revoked_at IS NULL ORDER BY grant_id", user)

  def snapshot = %w[wms_user scope_grant auth_audit].to_h { |t| [t, Wms::Sql.all("SELECT * FROM #{t} ORDER BY 1")] }

  test "F03 a scoped administrator grants and revokes general roles on its own pair only" do
    gid = grant(@l, @u, X, "VIEWER")
    assert_equal ["VIEWER"], open_grants(@u).map { |r| r[:role_code] }
    Wms::UserAdmin.revoke!(@l, grant_id: gid)
    assert_equal [], open_grants(@u)
    gy = grant(@g, @u, Y, "VIEWER")
    gz = grant(@g, @u, Z, "VIEWER")
    before = snapshot
    refused("DENIED") { grant(@l, @v, Y, "VIEWER") }
    refused("DENIED") { grant(@l, @v, Z, "VIEWER") }
    refused("DENIED") { Wms::UserAdmin.revoke!(@l, grant_id: gy) }
    refused("DENIED") { Wms::UserAdmin.revoke!(@l, grant_id: gz) }
    assert_equal before, snapshot
    assert_auth_clean
  end

  test "F04 a scoped administrator cannot create, disable or enable users" do
    before = snapshot
    refused("DENIED") { Wms::UserAdmin.create_user!(@l, issuer: ISSUER, subject: "new") }
    refused("DENIED") { Wms::UserAdmin.disable!(@l, user_id: @u) }
    Wms::UserAdmin.disable!(@g, user_id: @v)
    mid = snapshot
    refused("DENIED") { Wms::UserAdmin.enable!(@l, user_id: @v) }
    assert_equal mid, snapshot
    assert_equal "DISABLED", Wms::Grants.user(@v)[:status]
    assert_equal "ACTIVE", Wms::Grants.user(@u)[:status]
    assert_equal 2, Wms::Sql.value("SELECT count(*) FROM wms_user WHERE status='ACTIVE' AND user_id IN (?,?)", @l, @u)
    assert_equal before["scope_grant"], Wms::Sql.all("SELECT * FROM scope_grant ORDER BY 1") # nothing granted or revoked by the refusals
  end

  test "F05 delegation, self administration and a stored ACCOUNT_ADMIN are refused for everyone" do
    gv = grant(@g, @v, X, "USER_ADMIN")
    refused("DENIED") { grant(@l, @u, X, "USER_ADMIN") }
    refused("DENIED") { Wms::UserAdmin.revoke!(@l, grant_id: gv) } # a scoped admin cannot revoke USER_ADMIN either
    refused("SELF_ADMIN") { grant(@l, @l, X, "VIEWER") }
    refused("SELF_ADMIN") { grant(@g, @g, X, "VIEWER") }
    refused("SELF_ADMIN") { Wms::UserAdmin.disable!(@g, user_id: @g) }
    refused("SELF_ADMIN") { Wms::UserAdmin.enable!(@g, user_id: @g) }
    refused("SELF_ADMIN") { Wms::UserAdmin.revoke!(@g, grant_id: open_grants(@g).first[:grant_id]) }
    refused("RESERVED_ROLE") { grant(@g, @u, X, "ACCOUNT_ADMIN") }
    refused("RESERVED_ROLE") { grant(@l, @u, X, "ACCOUNT_ADMIN") }
    # holding a USER_ADMIN grant (even on every pair) is not global authority
    [@l, @v].each { |who| refused("DENIED") { Wms::UserAdmin.create_user!(who, issuer: ISSUER, subject: "x#{who}") } }
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM scope_grant WHERE role_code='ACCOUNT_ADMIN'")
    refute Wms::Roles::MAP.key?("ACCOUNT_ADMIN")
    assert_auth_clean
  end

  test "F06 a global administrator creates users, manages USER_ADMIN, and disables then re-enables across pairs" do
    n = Wms::UserAdmin.create_user!(@g2, issuer: ISSUER, subject: "made-by-g2") # no scoped grant needed
    assert_kind_of Integer, n
    ga = grant(@g2, n, Z, "USER_ADMIN")
    Wms::UserAdmin.revoke!(@g2, grant_id: ga)
    grant(@g, @u, X, "VIEWER")
    grant(@g, @u, Y, "AUDITOR")
    before = audit_rows.size
    Wms::UserAdmin.disable!(@g, user_id: @u)
    kinds = audit_rows.drop(before).map { |r| r[:kind] }
    assert_equal %w[REVOKED REVOKED USER_DISABLED], kinds
    assert_equal [], open_grants(@u)
    Wms::UserAdmin.enable!(@g, user_id: @u)
    assert_equal "ACTIVE", Wms::Grants.user(@u)[:status]
    assert_equal [], open_grants(@u) # re-enable restores nothing
    assert_auth_clean
  end

  test "F07 an audit failure during revoke or disable rolls everything back" do
    gid = grant(@g, @u, X, "VIEWER")
    grant(@g, @u, Y, "AUDITOR")
    real = Wms::Audit.method(:write!)
    fail_on = ->(kind) { ->(**kw) { kw[:kind] == kind ? raise("audit down") : real.call(**kw) } }
    before = snapshot
    assert_raises(RuntimeError) { Wms::Audit.stub(:write!, fail_on.("REVOKED")) { Wms::UserAdmin.revoke!(@l, grant_id: gid) } }
    assert_equal before, snapshot
    assert_raises(RuntimeError) { Wms::Audit.stub(:write!, fail_on.("USER_DISABLED")) { Wms::UserAdmin.disable!(@g, user_id: @u) } }
    assert_equal before, snapshot
    assert_equal "ACTIVE", Wms::Grants.user(@u)[:status]
    assert_equal 2, open_grants(@u).size
  end

  test "L1 a user id that is not an Integer is refused as ID before the self-administration check, and changes nothing" do
    before = snapshot
    [@g.to_s, @u.to_s, "5", 5.0, nil, [@u]].each do |bad|
      refused("ID") { grant(@g, bad, X, "VIEWER") }
      refused("ID") { Wms::UserAdmin.disable!(@g, user_id: bad) }
      refused("ID") { Wms::UserAdmin.enable!(@g, user_id: bad) }
    end
    assert_equal before, snapshot
    # a refusal for lack of authority still comes first: the id check does not tell an outsider anything
    refused("DENIED") { grant(@u, "5", X, "VIEWER") }
    refused("DENIED") { Wms::UserAdmin.disable!(@u, user_id: "5") }
    assert_auth_clean
  end

  test "F08 one malformed entry voids the whole setting: even the valid account is refused and nothing changes" do
    log = StringIO.new
    saved = Rails.logger
    Rails.logger = Logger.new(log)
    ops = {
      create: -> { Wms::UserAdmin.create_user!(@g, issuer: ISSUER, subject: "never") },
      disable: -> { Wms::UserAdmin.disable!(@g, user_id: @u) },
      grant_admin: -> { grant(@g, @u, X, "USER_ADMIN") }
    }
    mixed = [[[ISSUER, "admin"], ["only-one"]], [[ISSUER, "admin"], [ISSUER, ""]], [[ISSUER, "admin"], nil],
             [[ISSUER, "admin"], ["urn:wms:bootstrap", "x"]], [[ISSUER, "admin"], [ISSUER, "a", "extra"]], [[ISSUER, "admin"], [ISSUER, 7]]]
    mixed.each do |setting|
      configure_wms(account_admins: setting)
      before = snapshot
      ops.each_value { |call| refused("DENIED", &call) }
      assert_equal before, snapshot, "a refused global operation must change nothing: #{setting.inspect}"
    end
    assert_includes log.string, "account_admins setting refused"
    refute_includes log.string, ISSUER # counts only: no issuer or subject in the log
    refute_includes log.string, "admin\""
    configure_wms(account_admins: [[ISSUER, "admin"]]) # the same account works once the setting is clean
    assert_kind_of Integer, ops[:create].call
  ensure
    Rails.logger = saved
  end

  test "F08 global authority needs trusted configuration and an ACTIVE matching user; nothing else confers it" do
    ok = -> { Wms::UserAdmin.create_user!(@g, issuer: ISSUER, subject: "probe#{SecureRandom.hex(2)}") }
    [[], nil, "text", [["only-one"]], [[ISSUER, ""]], [[ISSUER, "other"]], [["wrong-issuer", "admin"]],
     [["urn:wms:bootstrap", "admin"]], -> { raise "broken" }].each do |bad|
      configure_wms(account_admins: bad)
      refused("DENIED", &ok)
    end
    configure_wms(account_admins: ->{ [[ISSUER, "admin"]] }) # a stand-in answering call works
    assert_kind_of Integer, ok.call
    # BOOTSTRAP history and USER_ADMIN grants on every pair alone are no authority
    configure_wms(account_admins: [])
    assert_equal 1, audit_rows("BOOTSTRAP").size
    refused("DENIED", &ok)
    # a configured identity that is DISABLED holds nothing
    configure_wms(account_admins: [[ISSUER, "admin"], [ISSUER, "g2"]])
    Wms::UserAdmin.disable!(@g, user_id: @g2)
    refused("DENIED") { Wms::UserAdmin.create_user!(@g2, issuer: ISSUER, subject: "late") }
    assert_equal({ configured: 2, active: 1 }, Wms::GlobalAuthority.status)
    # last administrator: nobody else can disable G, and G cannot disable itself
    refused("DENIED") { Wms::UserAdmin.disable!(@l, user_id: @g) }
    refused("SELF_ADMIN") { Wms::UserAdmin.disable!(@g, user_id: @g) }
    assert_equal [@g], Wms::GlobalAuthority.active_admin_ids
    # a successor must be ACTIVE before it counts; a pair with no user counts as configured only
    configure_wms(account_admins: [[ISSUER, "admin"], [ISSUER, "successor"]])
    assert_equal({ configured: 2, active: 1 }, Wms::GlobalAuthority.status)
    # global authority is account management only: a global administrator without a business grant is refused there
    configure_wms(account_admins: [[ISSUER, "admin"], [ISSUER, "g2"]])
    Wms::UserAdmin.enable!(@g, user_id: @g2)
    assert_empty open_grants(@g2)
    body = receipt_body("G2-1", [prepare_receipt_basis("g2", arrived_qty: 40).merge(confirmed_qty: 5)])
    assert_equal "DENIED", assert_raises(BusinessEngine::Error) { Wms::EngineGateway.receipt_confirm(body, principal: principal_for("g2")) }.message
    assert_equal ["NO_GRANT"], audit_rows("DENIED").map { |r| r[:reason_code] }
    assert_auth_clean
  end
end
