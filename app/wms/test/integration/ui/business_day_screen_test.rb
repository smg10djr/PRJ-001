require "test_helper"
require_relative "../../support/read_api_support"

# DAY-01 (ADR-DEV-026): 업무일 화면 (/ui/business-day). 정책, 감사 행, 폼을 확인한다. 규칙 자체는 app/prj001 의 business_days_test 에 있다.
class Ui::BusinessDayScreenTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include ReadApi

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze

  setup do
    setup_read_world!
    @dev_secret = SecureRandom.hex(16)
    configure_wms(dev_login: true, dev_login_secret: @dev_secret, business_day_provider: @saved_wms_config.fetch(:business_day_provider))
    Ui::SessionsController::ATTEMPT_STORE.clear
    @manager = dev_user("dayboss", %w[DAY_MANAGER])
    @worker = dev_user("dayworker", %w[INBOUND VIEWER])
    @audit_start = audit_rows.size
  end

  teardown { teardown_evidence_world! }

  def dev_user(name, roles)
    id = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: name)
    roles.each { |role| Wms::UserAdmin.grant!(@admin, user_id: id, warehouse_id: 1, owner_id: 1, role: role) }
    id
  end

  def login_as(name)
    reset!
    post "/ui/login", params: { subject: name, dev_secret: @dev_secret }, headers: MODERN
    assert_redirected_to "/ui"
    get "/ui/business-day", headers: MODERN
    assert_response :ok
  end

  def submit(path, params) = post("/ui/business-day/#{path}", params: params, headers: MODERN)
  def form(id) = css_select("##{id} input[type=hidden]").to_h { |i| [i["name"], i["value"]] }.slice("request_key", "expected_day")
  def current = css_select("[data-role=current-day]").text
  def new_audit = audit_rows.drop(@audit_start)
  def days = Wms::Sql.all("SELECT business_day, status FROM be_period ORDER BY business_day").map { |r| [r[:business_day].to_s, r[:status]] }

  def close!(extra = {})
    fields = form("day_close").merge(extra)
    submit("close", fields)
    fields
  end

  test "DAY-01 the manager closes the day once, also when the form is sent twice" do
    login_as "dayboss"
    work = css_select("[data-role=open-work]").any?
    fields = close!(work ? { confirm_open_work: "1" } : {})
    assert_redirected_to "/ui/business-day"
    submit("close", fields)
    assert_redirected_to "/ui/business-day"
    get "/ui/business-day", headers: MODERN
    assert_equal "2026-12-16", current
    assert_equal [%w[2026-12-15 CLOSED], %w[2026-12-16 OPEN]], days
    assert_equal [["COMMAND_COMMITTED", "DAY_CLOSE", "UI", @manager], ["REPLAY_ALLOWED", "DAY_CLOSE", "UI", @manager]],
                 new_audit.map { |r| r.values_at(:kind, :action_code, :channel, :actor_id) }
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM v_auth_errors")
  end

  test "DAY-01 open work is shown and needs the check box" do
    hold! # 피킹까지 진행한 출고가 남아 있다
    login_as "dayboss"
    assert_select "[data-role=open-work]", /예약 뒤 출고 확정이 남은 출고 줄 1건/
    assert_select "input[name=confirm_open_work][required]"
    fields = close!
    assert_response :unprocessable_entity
    assert_select "#day_error .badge", text: "OPEN_WORK"
    assert_equal fields["request_key"], form("day_close")["request_key"], "the refused form keeps its key"
    assert_equal [%w[2026-12-15 OPEN]], days
    close!(confirm_open_work: "1")
    assert_redirected_to "/ui/business-day"
    assert_equal %w[2026-12-15 CLOSED], days.first
  end

  test "DAY-01 a user without the role sees only the current day and is refused with one DENIED row" do
    login_as "dayworker"
    assert_equal "2026-12-15", current
    assert_select "#day_close, #day_open, [data-role=open-work], table", 0
    submit("close", { request_key: "K1", expected_day: "2026-12-15" })
    assert_response :forbidden
    submit("open", { request_key: "K2", open_until: "2026-12-16" })
    assert_response :forbidden
    assert_equal [%w[DENIED DAY_CLOSE NO_GRANT], %w[DENIED DAY_OPEN NO_GRANT]], new_audit.map { |r| r.values_at(:kind, :action_code, :reason_code) }
    assert_equal [%w[2026-12-15 OPEN]], days
  end

  test "DAY-01 the role on one owner is not enough when another owner has stock" do
    ActiveRecord::Base.connection.execute("INSERT INTO stock_avail_ctrl VALUES(1,2,1,0)")
    login_as "dayboss"
    assert_select "#day_close", 0
    submit("close", { request_key: "K1", expected_day: "2026-12-15", confirm_open_work: "1" })
    assert_response :forbidden
    assert_equal [%w[2026-12-15 OPEN]], days
    Wms::UserAdmin.grant!(@admin, user_id: @manager, warehouse_id: 1, owner_id: 2, role: "DAY_MANAGER")
    submit("close", { request_key: "K2", expected_day: "2026-12-15", confirm_open_work: "1" })
    assert_redirected_to "/ui/business-day"
    submit("close", { request_key: "K2", expected_day: "2026-12-15", confirm_open_work: "1" }) # 쌍이 둘이어도 재전송은 같은 결과
    assert_redirected_to "/ui/business-day"
  end

  test "DAY-01 opening ahead lets a future plan in, and a stale close form is refused" do
    login_as "dayboss"
    stale = form("day_close")
    submit("open", { request_key: "K1", open_until: "2026-12-17" })
    assert_redirected_to "/ui/business-day"
    assert_equal %w[2026-12-15 2026-12-16 2026-12-17], days.map(&:first)
    get "/ui/business-day", headers: MODERN
    assert_equal "2026-12-15", current
    submit("open", { request_key: "K2", open_until: "2026-12-17" })
    assert_response :unprocessable_entity
    assert_select "#day_error .badge", text: "DAY_ORDER"
    submit("close", stale.merge(confirm_open_work: "1"))
    submit("close", stale.merge(request_key: "K3", confirm_open_work: "1"))
    assert_response :conflict
    assert_select "#day_error .badge", text: "DAY_CHANGED"
    assert_equal "2026-12-16", current
  end

  test "DAY-01 the screen warns when the business day is not today" do
    login_as "dayboss"
    travel_to(Time.utc(2026, 12, 15, 16)) do # 서울은 2026-12-16
      login_as "dayboss"
      assert_select "[data-role=day-differs]", 1
    end
    travel_to(Time.utc(2026, 12, 15, 3)) do
      login_as "dayboss"
      assert_select "[data-role=day-differs]", 0
    end
  end
end
