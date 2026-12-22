require "test_helper"

# MVP-S0-08 (ADR-DEV-024): a seeded demo user logs in with the dev login and opens the stock screen.
class Ui::DemoLoginTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze

  setup do
    @saved_admins = Rails.configuration.x.wms.account_admins
    Wms::Demo.seed_users!
    @secret = SecureRandom.hex(16)
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
  end

  teardown { Rails.configuration.x.wms.account_admins = @saved_admins }

  def login_as(name)
    post "/ui/login", params: { subject: name, dev_secret: @secret }, headers: MODERN
  end

  test "S0-08 demo-operator opens the stock screen; demo-viewer is refused the audit screen" do
    login_as "demo-operator"
    assert_redirected_to "/ui"
    get "/ui/stock?warehouse_id=1&owner_id=1", headers: MODERN
    assert_response :ok

    reset!
    login_as "demo-viewer"
    assert_redirected_to "/ui"
    get "/ui/audit-events?warehouse_id=1&owner_id=1", headers: MODERN
    assert_response :forbidden
  end
end
