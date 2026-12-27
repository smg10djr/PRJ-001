require "test_helper"

class PersonalLoginTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase

  test "OPS-03 a password belongs to one active account and rotation expires sessions" do
    Wms::Demo.seed_users!
    secret = SecureRandom.hex(20)
    Tempfile.create("ops-passwords") do |file|
      file.write(JSON.generate("demo-manager" => BCrypt::Password.create(secret, cost: 4).to_s))
      file.flush
      configure_wms(dev_login: false, auth_mode: "user", password_file: file.path)
      Ui::SessionsController::ATTEMPT_STORE.clear
      headers = { "User-Agent" => "Mozilla/5.0 Chrome/130.0.0.0 Safari/537.36" }
      post "/ui/login", params: { subject: "demo-viewer", dev_secret: secret }, headers: headers
      assert_response :unprocessable_entity
      post "/ui/login", params: { subject: "demo-manager", dev_secret: secret }, headers: headers
      assert_redirected_to "/ui"
      get "/ui/business-day", headers: headers
      assert_response :success
      file.rewind
      file.truncate(0)
      file.write("{}")
      file.flush
      get "/ui", headers: headers
      assert_redirected_to "/ui/login"
    end
  ensure
    Rails.configuration.x.wms.password_file = nil
  end
end
