require "test_helper"

# AT01, AT02, AT03 (docs/40-tasks/PRJ-001-AUTH-03-tests.md) at the authenticator level.
class Wms::Auth::AuthenticatorTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  setup do
    setup_auth!
    make_user("alice", "RECEIVER")
  end

  test "AT01 valid token maps to the principal and carries no token" do
    p = Wms::Authenticator.call(request_with("alice"))
    assert_equal [@users["alice"], ISSUER, "alice", "API", "req-1", "API"], p.to_h.values # the last one is the credential kind (ADR-DEV-025 A3)
    assert_not_includes p.to_h.keys, :token
    assert p.frozen?
  end

  test "AT01 missing, expired, forged, wrong issuer and wrong audience are Invalid" do
    bad = {
      "missing" => request_with,
      "expired" => request_with("alice", exp: Time.now.to_i - 1),
      "forged" => request_with(token: other_verifier.issue(sub: "alice", exp: Time.now.to_i + 600)),
      "garbage" => request_with(token: "not-a-token"),
      "issuer" => request_with(token: @verifier.issue(sub: "alice", exp: Time.now.to_i + 600, iss: "urn:test:other")),
      "audience (an ID token for another client)" => request_with(token: @verifier.issue(sub: "alice", exp: Time.now.to_i + 600, aud: "other-client"))
    }
    bad.each do |label, request|
      assert_raises(Wms::Auth::Invalid, label) { Wms::Authenticator.call(request) }
    end
  end

  test "AT02 no verifier or an unavailable verifier is Unavailable, never another credential" do
    configure_wms(verifier: nil)
    e = assert_raises(Wms::Auth::Unavailable) { Wms::Authenticator.call(request_with(token: "x" * 40)) }
    assert_equal "AUTH_NOT_CONFIGURED", e.message
    broken = Object.new
    def broken.verify(_) = raise(Wms::Auth::Unavailable, "KEYS")
    configure_wms(verifier: broken)
    assert_raises(Wms::Auth::Unavailable) { Wms::Authenticator.call(request_with(token: "x" * 40)) }
  end

  test "AT03 unmapped and disabled users are Forbidden and nothing is created" do
    before = Wms::Sql.value("SELECT count(*) FROM wms_user")
    ghost = @verifier.issue(sub: "ghost", exp: Time.now.to_i + 600)
    assert_raises(Wms::Auth::Forbidden) { Wms::Authenticator.call(request_with(token: ghost)) }
    assert_equal before, Wms::Sql.value("SELECT count(*) FROM wms_user")
    Wms::UserAdmin.disable!(@admin, user_id: @users["alice"])
    assert_raises(Wms::Auth::Forbidden) { Wms::Authenticator.call(request_with("alice")) }
  end

  test "TestVerifier refuses to exist outside the test environment" do
    Rails.stub(:env, ActiveSupport::EnvironmentInquirer.new("production")) do
      assert_raises(RuntimeError) { Wms::Auth::TestVerifier.new(secret: SecureRandom.hex(16), issuer: "i", audience: "a") }
    end
  end
end
