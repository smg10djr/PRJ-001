require "test_helper"
require_relative "../../support/proposal_support"

# LLM-01 confirm and cancel from the browser session: LLM-T02, T03, T04, T06 and one CSRF case of T16.
class Ui::ProposalConfirmTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }

  def code = css_select("#proposal_error .badge").first&.text

  test "T06 propose, confirm, press again: one arrival, one origin row tied to the proposal, one replay row" do
    log = StringIO.new
    capture_logs(log) do
      id = post_proposal["proposal_id"]
      row = Wms::Sql.one("SELECT * FROM llm_proposal WHERE proposal_id=?", id)
      confirm_twice(row)
      # the capture works: the request line of the controller is there, its secrets and the proposed content are not
      assert_match(/"submission_id" *=> *"sub-001"/, log.string)
      [row[:request_key], @tokens["demo-operator"], @secret, "ARR-001", "30.000"].each { |hidden| refute_includes log.string, hidden }
    end
  end

  # At info, the level of a server with proposals on.
  def capture_logs(io)
    owners = [Rails, ActionController::Base, ActionController::API, ActiveRecord::Base]
    saved = owners.map(&:logger)
    logger = ActiveSupport::Logger.new(io, level: Logger::INFO)
    owners.each { |owner| owner.logger = logger }
    yield
  ensure
    owners.zip(saved) { |owner, old| owner.logger = old }
  end

  def confirm_twice(row)
    login_as "demo-operator"
    press("confirm", row[:proposal_id])
    assert_response :see_other
    assert_redirected_to "/ui/proposals/#{row[:proposal_id]}"
    follow_redirect!(headers: MODERN.dup)
    assert_select "#proposal_notice", /도착 등록이 완료됐습니다/
    press("confirm", row[:proposal_id])
    assert_response :see_other

    done = proposal(row)
    origin = audits("COMMAND_COMMITTED")
    assert_equal ["CONFIRMED", @users["demo-operator"]], done.values_at(:status, :processed_by)
    assert_equal [[done[:doc_request_id], @users["demo-operator"], "UI", nil]], origin.map { |r| r.values_at(:doc_request_id, :actor_id, :channel, :agent_id) }
    assert_equal [done[:doc_request_id]], audits("REPLAY_ALLOWED").map { |r| r[:doc_request_id] }
    assert_equal 30, arrived
    assert_equal 0, Wms::Sql.value("SELECT COALESCE(SUM(on_hand_qty),0) FROM stock_slice"), "an arrival adds no stock"
    assert_equal 0, table_count("stock_ledger")
    [row[:request_key], @tokens["demo-operator"]].each do |secret|
      refute_includes audits("COMMAND_COMMITTED").to_s + audits("REPLAY_ALLOWED").to_s, secret
    end
    assert_invariants_clean
  end

  test "T02 a bearer token never confirms or cancels, alone or next to a session" do
    row = propose
    %w[confirm cancel].each do |action|
      reset!
      press(action, row[:proposal_id], headers: bearer("demo-operator"))
      assert_response :forbidden
      login_as "demo-operator"
      press(action, row[:proposal_id], headers: bearer("demo-operator"))
      assert_response :forbidden
      reset!
      press(action, row[:proposal_id])
      assert_redirected_to "/ui/login"
    end
    assert_equal ["PENDING", nil], state(row)
    assert_equal 0, arrived
  end

  test "T03 extra form fields cannot replace what was stored, and a changed id is not found" do
    row = propose
    login_as "demo-operator"
    press("confirm", row[:proposal_id].next)
    assert_equal [404, "NOT_FOUND"], [response.status, code]
    press("confirm", row[:proposal_id], params: { doc_no: "EVIL", arrived_base_qty: "99", request_key: "K", business_day: "2026-12-16",
                                                  lines: [{ arrived_base_qty: "99" }], input_json: "{}" })
    assert_response :see_other
    assert_equal [30, "ARR-001"], [arrived.to_i, Wms::Sql.value("SELECT doc_no FROM arrival")]
  end

  test "T04 another login, and the proposer after a revoke" do
    row = propose
    login_as "demo-manager"
    %w[confirm cancel].each do |action|
      press(action, row[:proposal_id])
      assert_equal [404, "NOT_FOUND"], [response.status, code]
    end
    login_as "demo-operator"
    press("confirm", row[:proposal_id])
    assert_response :see_other
    done = snapshot("auth_audit", "scope_grant")
    revoke!("demo-operator", "INBOUND")
    %w[confirm cancel].each do |action| # a finished proposal shows nothing after the revoke either
      press(action, row[:proposal_id])
      assert_equal [403, "DENIED"], [response.status, code]
    end
    assert_equal done, snapshot("auth_audit", "scope_grant")
    assert_equal 2, audits("DENIED").size
  end

  test "cancel ends the proposal, and the messages of finished proposals" do
    row = propose
    login_as "demo-operator"
    2.times do # the second press reports the same end
      press("cancel", row[:proposal_id])
      assert_response :see_other
    end
    assert_equal ["CANCELLED", "USER_CANCEL", @users["demo-operator"]], proposal(row).values_at(:status, :reason_code, :processed_by)
    press("confirm", row[:proposal_id])
    assert_equal [409, "PROPOSAL_CANCELLED"], [response.status, code]
    assert_equal 0, arrived

    done = propose("002")
    press("confirm", done[:proposal_id])
    press("cancel", done[:proposal_id])
    assert_equal [409, "PROPOSAL_CONFIRMED"], [response.status, code]

    late = propose("003")
    at_ms(late[:expires_at]) do
      login_as "demo-operator" # a session as old as the proposal would have ended with it
      press("confirm", late[:proposal_id])
      assert_equal [410, "PROPOSAL_EXPIRED"], [response.status, code]
    end
    assert_equal 30, arrived
  end

  test "T16 (one case) with CSRF on, a POST without the form token is refused and one with it works" do
    row = propose
    login_as "demo-operator"
    ActionController::Base.allow_forgery_protection = true
    press("confirm", row[:proposal_id])
    assert_equal 422, response.status
    assert_equal 0, arrived
    get "/ui/inbound", headers: MODERN
    token = css_select("meta[name=csrf-token]").first["content"]
    press("confirm", row[:proposal_id], params: { authenticity_token: token })
    assert_response :see_other
    assert_equal 30, arrived
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test "GET on the confirm path does nothing" do
    row = propose
    login_as "demo-operator"
    get "/ui/proposals/#{row[:proposal_id]}/confirm", headers: MODERN
    assert_response :not_found
    assert_equal ["PENDING", nil], state(row)
  end
end
