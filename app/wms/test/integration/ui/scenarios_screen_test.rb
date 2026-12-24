require "test_helper"
require_relative "../../support/read_api_support"

# SCN-01: scenario screens (/ui/scenarios, /ui/scenarios/:code). Read only and free of business data.
class Ui::ScenariosScreenTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include ReadApi

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze

  setup do
    setup_read_world!
    @dev_secret = SecureRandom.hex(16)
    configure_wms(dev_login: true, dev_login_secret: @dev_secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    { "spicker" => %w[PICKER], "snobody" => [] }.each do |name, roles|
      id = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: name)
      roles.each { |role| Wms::UserAdmin.grant!(@admin, user_id: id, warehouse_id: 1, owner_id: 1, role: role) }
    end
    @audit_start = audit_rows.size
  end

  teardown { teardown_evidence_world! }

  def login_as(name)
    reset!
    post "/ui/login", params: { subject: name, dev_secret: @dev_secret }, headers: MODERN
    assert_redirected_to "/ui"
  end

  def screen(path) = get(path, headers: MODERN)

  test "SCN-01 list: every scenario by business part, the main flow and the link in the menu, for any signed-in user" do
    login_as "snobody"
    screen("/ui/scenarios")
    assert_response :ok
    assert_select "nav a[href='/ui/scenarios']", "시나리오"
    assert_equal %w[반입 적치 출고 보류 예외\ 처리], css_select("caption").map { |c| c.children.first.text.strip }
    assert_select "tbody tr", 27
    assert_select "ol.steps li", 13
    row = css_select("#scenario_STOCK_RESERVE").first
    assert_equal ["1. 예약 조건 확인", "2. 업무 사건 기록", "3. 예약 수량 확보"], row.css("li").map { |li| li.text.strip }
    assert_equal "/ui/outbound", row.css("td:last-child a").first["href"]
    assert_equal "/ui/exceptions", css_select("#scenario_STOCK_UNRESERVE td:last-child a").first["href"]
    assert_empty audit_rows.drop(@audit_start)
  end

  test "SCN-01 detail: every scenario opens and shows its steps" do
    login_as "snobody"
    Wms::ScenarioCatalog.all.each do |item|
      screen("/ui/scenarios/#{item.code}")
      assert_response :ok, item.code
      assert_select "h1", item.name
      assert_equal item.steps.map(&:action), css_select("[data-action-code]").map { |li| li["data-action-code"] }, item.code
    end
  end

  test "SCN-01 detail: my permission, the screen link and the scenarios that share a step" do
    { "spicker" => "있음", "snobody" => "없음" }.each do |name, expected|
      login_as name
      screen("/ui/scenarios/PICK_EXECUTE")
      assert_select "#scenario_permission", expected
      assert_select "a[href='/ui/outbound']", "출고"
      assert_select "[data-action-code=ADVANCE_TASK] a[href='/ui/scenarios/PUTAWAY_EXECUTE']", "적치 실행"
      assert_select "pre", /code: PICK_EXECUTE/
    end
    screen("/ui/scenarios/STOCK_UNRESERVE") # OUTBOUND only
    assert_select "#scenario_permission", "없음"
  end

  test "SCN-01 an unknown code is 404 and is not echoed" do
    login_as "snobody"
    screen("/ui/scenarios/NO_SUCH_CODE")
    assert_response :not_found
    refute_includes response.body, "NO_SUCH_CODE"
  end

  test "SCN-01 an unapproved definition shows the reason and no steps" do
    login_as "snobody"
    broken = Wms::ScenarioCatalog.find("PICK_EXECUTE").with(steps: [], inputs: [], results: [], source: nil, version: nil, error: "UNAPPROVED")
    original = Wms::ScenarioCatalog.method(:find)
    Wms::ScenarioCatalog.define_singleton_method(:find) { |code| code == "PICK_EXECUTE" ? broken : original.call(code) }
    screen("/ui/scenarios/PICK_EXECUTE")
    assert_response :ok
    assert_select "[role=alert] .badge", "UNAPPROVED"
    assert_select "[data-action-code]", 0
    screen("/ui/scenarios")
    assert_select "#scenario_PICK_EXECUTE .badge-error", /UNAPPROVED/
  ensure
    Wms::ScenarioCatalog.define_singleton_method(:find, original) if original
  end

  test "SCN-01 login is required and the dev login switch closes the screens" do
    %w[/ui/scenarios /ui/scenarios/PICK_EXECUTE].each do |path|
      reset!
      screen(path)
      assert_redirected_to "/ui/login"
    end
    configure_wms(dev_login: false)
    screen("/ui/scenarios")
    assert_response :not_found
  end
end
