# AUTH-04 test helpers: user mode, a TestVerifier with a secret made at test time, users and grants made through
# the real services (never direct INSERTs, so audit rows exist). No secret or token is stored in the repository.
require Rails.root.join("..", "prj001", "test", "full_lab").to_s

module AuthSupport
  Request = Struct.new(:authorization, :request_id)
  ISSUER = "urn:test:idp".freeze
  AUDIENCE = "wms-test".freeze

  def setup_auth!
    @auth_secret = SecureRandom.hex(32)
    @verifier = Wms::Auth::TestVerifier.new(secret: @auth_secret, issuer: ISSUER, audience: AUDIENCE)
    # D17: the bootstrap administrator is also the configured global account authority (stand-in for the server setting).
    configure_wms(auth_mode: "user", verifier: @verifier, account_admins: [[ISSUER, "admin"]])
    result = Wms::Bootstrap.call(issuer: ISSUER, subject: "admin", scopes: [[1, 1], [1, 2]])
    @admin = result.admin_user_id
    @users = { "admin" => @admin }
  end

  def make_user(name, *roles, warehouse_id: 1, owner_id: 1)
    id = Wms::UserAdmin.create_user!(@admin, issuer: ISSUER, subject: name)
    @users[name] = id
    roles.each { |role| Wms::UserAdmin.grant!(@admin, user_id: id, warehouse_id: warehouse_id, owner_id: owner_id, role: role) }
    id
  end

  def principal_for(name) = Wms::Principal.new(user_id: @users.fetch(name), issuer: ISSUER, subject: name, channel: "API", request_id: "t", credential: "API")

  def token_for(name, exp: Time.now.to_i + 600) = @verifier.issue(sub: name, exp: exp)

  def auth_header(name, **kw) = { "Authorization" => "Bearer #{token_for(name, **kw)}" }

  def audit_rows(kind = nil)
    sql = "SELECT * FROM auth_audit#{kind ? ' WHERE kind=?' : ''} ORDER BY audit_id"
    Wms::Sql.all(sql, *[kind].compact)
  end

  def assert_auth_clean
    assert_equal [], Wms::Sql.all("SELECT * FROM v_auth_errors")
  end

  # A second empty database inside one test. build_wms_database stores the current settings as the ones to restore,
  # so keep the originals: otherwise user mode would leak into later tests.
  def rebuild_database!
    saved = @saved_wms_config
    old = wms_db_path
    ActiveRecord::Base.connection_pool.disconnect!
    build_wms_database
    @saved_wms_config = saved
    FileUtils.rm_f(Dir["#{old}*"])
  end

  def request_with(name = nil, token: nil, **kw)
    value = token || (name && token_for(name, **kw))
    Request.new(value ? "Bearer #{value}" : nil, "req-1")
  end

  def other_verifier(secret: SecureRandom.hex(32), issuer: ISSUER, audience: AUDIENCE)
    Wms::Auth::TestVerifier.new(secret: secret, issuer: issuer, audience: audience)
  end

  # --- engine fixtures (lab data through engine Actions, as in app/prj001/test) ----------------------------
  def lab = (@lab ||= FullLab.new)
  def order_id = lab.results[9]["line_ids"].first
  def task_id = lab.results[12]["line_ids"].first
  def allow_all = ->(_c, _s) { true }

  # A PICK_SHORTAGE hold on the picked slice. Returns the hold_id.
  def shortage_fixture!
    lab.run(12)
    lab.step(13, task_line_id: task_id, pick_qty: 70)
    BusinessEngine::Executor.call("PICK_SHORTAGE", { request_key: "S", source_id: "S", effective_date: WmsTestDatabase::BUSINESS_DAY,
      outbound_line_id: order_id, task_line_id: task_id, short_qty: 10 }, authorize: allow_all)["hold_id"]
  end

  # A failed check with fail_qty 5 on a picked claim. Returns the check_id.
  def missing_fixture!
    lab.run(13)
    lab.issue("OUTBOUND_CHECK", { request_key: "qc", warehouse_id: 1, owner_id: 1,
      lines: [{ commitment_id: lab.results[13]["commitment_id"], pass_qty: 45, fail_qty: 5 }] })["line_ids"].first
  end

  def count_input(hold, evidence_id, key: "C#{evidence_id}", qty: 20)
    { request_key: key, source_id: key, effective_date: WmsTestDatabase::BUSINESS_DAY, hold_id: hold,
      evidence_id: evidence_id, counted_qty: qty }
  end

  def missing_input(check, evidence_id, key: "M#{evidence_id}", qty: 5)
    { request_key: key, source_id: key, effective_date: WmsTestDatabase::BUSINESS_DAY, outbound_line_id: order_id,
      check_id: check, evidence_id: evidence_id, disposition: "MISSING", dispose_qty: qty }
  end

  def register_count(name, hold, ref: "R#{SecureRandom.hex(3)}", qty: 20)
    Wms::EvidenceService.register(principal_for(name), purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: ref,
                                  counted_qty: qty, hold_id: hold)
  end

  def evidence_status(id) = Wms::Sql.value("SELECT status FROM count_evidence WHERE evidence_id=?", id)

  def run_as(name, code, input) = Wms::EngineGateway.execute(code, input, principal: principal_for(name))

  def grant_id_of(name, role)
    Wms::Sql.value("SELECT grant_id FROM scope_grant WHERE user_id=? AND role_code=? AND revoked_at IS NULL", @users.fetch(name), role)
  end
end
