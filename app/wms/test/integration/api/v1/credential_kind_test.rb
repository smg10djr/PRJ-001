require "test_helper"
require_relative "../../../support/proposal_support"

# LLM-T12: a credential of one kind opens only the paths of that kind (ADR-DEV-025 A3, A4).
class Api::V1::CredentialKindTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }

  # Read from the routes, so a path added later is covered without editing this list.
  def api_routes
    Rails.application.routes.routes.filter_map do |r|
      path = r.path.spec.to_s.delete_suffix("(.:format)")
      [r.verb.downcase.to_sym, path.gsub(":id", "1")] if path.start_with?("/api/") && !path.start_with?("/api/v1/mcp/")
    end
  end

  test "T12 an MCP token is refused on every other API path, writes and reads" do
    assert_operator api_routes.size, :>=, 12
    before = snapshot
    api_routes.each do |verb, path|
      public_send(verb, path, params: verb == :post ? "{}" : {}, headers: bearer("demo-manager").merge("Content-Type" => "application/json"))
      assert_equal [403, "FORBIDDEN"], [response.status, error_code], "#{verb} #{path}"
    end
    assert_equal before, snapshot
  end

  test "T12 an API token is refused on the MCP paths and keeps working on its own" do
    verifier = Wms::Auth::TestVerifier.new(secret: SecureRandom.hex(16), issuer: Wms::DevLogin::ISSUER, audience: "wms-test")
    configure_wms(verifier: verifier)
    token = ->(**kw) { { "Authorization" => "Bearer #{verifier.issue(sub: 'demo-operator', exp: Time.now.to_i + 60, **kw)}" } }
    post_proposal(headers: token.call)
    assert_equal [403, "FORBIDDEN"], [response.status, error_code]
    get "/api/v1/stock-slices?warehouse_id=1&owner_id=1", headers: token.call
    assert_response :ok
    post_proposal(headers: token.call(credential: "MCP"))
    assert_response :created
    [nil, "SESSION", "mcp", "ADMIN"].each do |bad| # missing, forged session, unknown
      post_proposal(headers: token.call(credential: bad))
      assert_equal [401, "UNAUTHORIZED"], [response.status, error_code], bad.inspect
    end
  end

  test "T12 a principal cannot be made without a credential kind" do
    assert_raises(ArgumentError) { Wms::Principal.new(user_id: 1, issuer: "i", subject: "s", channel: "API", request_id: "r") }
    assert_raises(ArgumentError) { principal("demo-operator", credential: "ADMIN") }
  end

  test "T12 the gateway itself refuses an MCP principal" do
    input = arrival_input.merge("request_key" => "K1")
    assert_code("DENIED") { Wms::EngineGateway.arrival_register(input, principal: mcp) }
    assert_equal 0, arrived
  end

  test "T12 a wrong, empty or missing token" do
    [{ "Authorization" => "Bearer wrong" }, { "Authorization" => "Bearer " }, {}].each do |headers|
      post_proposal(headers: headers)
      assert_equal [401, "UNAUTHORIZED"], [response.status, error_code]
    end
    Wms::UserAdmin.disable!(@admin, user_id: @users["demo-operator"])
    post_proposal
    assert_equal [403, "FORBIDDEN"], [response.status, error_code]
  end
end
