require "test_helper"
require_relative "../../support/outbound_chain"

# P09-05 IN05-38 (ADR-DEV-031): the screen path of the pick task answers like the gateway.
class Ui::PickTaskExposureScreenTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include OutboundChain

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze

  setup do
    @saved_admins = Rails.configuration.x.wms.account_admins
    add_masters!
    Wms::Demo.seed_users!
    secret = SecureRandom.hex(16)
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    @x = chain!("x")
    @y = chain!("y", owner: 2)
    post "/ui/login", params: { subject: "demo-operator", dev_secret: secret }, headers: MODERN
  end

  teardown { Rails.configuration.x.wms.account_admins = @saved_admins }

  def pick_task(key, task_no, commitment)
    post "/ui/outbound/pick-task", headers: MODERN, params: { request_key: key, warehouse_id: "1", owner_id: "1", task_no: task_no,
      assigned_user_id: "1", commitment_id: commitment.to_s, from_slice_id: @x[:slice].to_s, to_location_id: "3", request_qty: "1" }
    [response.status, css_select("#outbound_pick_task_error .badge").first&.text]
  end

  test "IN05-38 a used task number: another owner's commitment answers like a missing one, own 409 and resend stay" do
    assert_equal [303, nil], pick_task("K1", "USED", @x[:commitment])
    lines = -> { Wms::Sql.value("SELECT count(*) FROM warehouse_task_line").to_i }
    before = lines.()
    missing = pick_task("K2", "USED", 999_999)
    assert_equal [404, "NOT_FOUND"], missing
    assert_equal missing, pick_task("K3", "USED", @y[:commitment])
    assert_equal [409, "DOCUMENT_CONFLICT"], pick_task("K4", "USED", @x[:commitment])
    assert_equal [303, nil], pick_task("K1", "USED", @x[:commitment])
    assert_equal before, lines.()
  end
end
