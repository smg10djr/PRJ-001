# AUTH-04 test helpers: user mode, a TestVerifier with a secret made at test time, users and grants made through
# the real services (never direct INSERTs, so audit rows exist). No secret or token is stored in the repository.
module AuthSupport
  ISSUER = "urn:test:idp".freeze
  AUDIENCE = "wms-test".freeze

  def setup_auth!
    @auth_secret = SecureRandom.hex(32)
    @verifier = Wms::Auth::TestVerifier.new(secret: @auth_secret, issuer: ISSUER, audience: AUDIENCE)
    configure_wms(auth_mode: "user", verifier: @verifier)
    result = Wms::Bootstrap.call(issuer: ISSUER, subject: "admin", scopes: [[1, 1]])
    @admin = result.admin_user_id
    @users = { "admin" => @admin }
  end

  def make_user(name, *roles, warehouse_id: 1, owner_id: 1)
    id = Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: name)
    @users[name] = id
    roles.each { |role| Wms::UserAdmin.grant!(@admin, user_id: id, warehouse_id: warehouse_id, owner_id: owner_id, role: role) }
    id
  end

  def principal_for(name) = Wms::Principal.new(user_id: @users.fetch(name), issuer: ISSUER, subject: name, channel: "API", request_id: "t")

  def token_for(name, exp: Time.now.to_i + 600) = @verifier.issue(sub: name, exp: exp)

  def auth_header(name, **kw) = { "Authorization" => "Bearer #{token_for(name, **kw)}" }

  def audit_rows(kind = nil)
    sql = "SELECT * FROM auth_audit#{kind ? ' WHERE kind=?' : ''} ORDER BY audit_id"
    Wms::Sql.all(sql, *[kind].compact)
  end

  def assert_auth_clean
    assert_equal [], Wms::Sql.all("SELECT * FROM v_auth_errors")
  end
end
