require_relative "application_system_test_case"

# UAT-01 U-02, U-04~U-07: names instead of numbers and codes, short messages, a confirmation before the day is closed.
class ScreenWordsBrowserTest < ApplicationSystemTestCase
  include WmsTestDatabase

  setup do
    @saved_admins = Rails.configuration.x.wms.account_admins
    @secret = SecureRandom.hex(16)
    Wms::Demo.seed_users!
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    @lab = FullLab.new
  end

  teardown { Rails.configuration.x.wms.account_admins = @saved_admins }

  test "U-02 U-05 U-06 plan, arrival and hold by choosing names" do
    @lab.run(15)
    login_as "demo-operator"
    visit "/ui/inbound?new=1"
    fill_in "inbound_plan_doc_no", with: "PO-9"
    select "공급업체 (V1)", from: "inbound_plan_source_party_id"
    fill_in "inbound_plan_plan_base_qty", with: "12.5"
    assert_selector "#inbound_plan_product_id option[selected]", text: "노트북 (NB01)", visible: :all # the only product
    assert_sheet_fits "u02-plan"
    within("#inbound_plan") { click_button "등록" }
    assert_selector "#inbound_notice", text: "1. 반입예정 등록 완료 · PO-9 · 예정 수량 12.5"
    fill_in "inbound_arrival_doc_no", with: "AR-9"
    select "LOT001", from: "inbound_arrival_lot_id"
    assert_sheet_fits "u02-arrival"
    within("#inbound_arrival") { click_button "도착 등록" }
    assert_selector "#inbound_notice", text: "2. 상품도착 등록 완료 · AR-9 · 도착 수량 12.5"
    assert_no_text "사건"

    visit "/ui/holds?new=1"
    fill_in "holds_hold_source_id", with: "HD-9"
    fill_in "holds_hold_hold_qty", with: "999"
    select "파손 확인", from: "holds_hold_hold_reason"
    within("#holds_hold") { find("button[type=submit]").click }
    assert_selector "#holds_hold [role=alert]", text: "빈 수량이 부족합니다"
    assert_sheet_fits "u06-refused"
    fill_in "holds_hold_hold_qty", with: "5"
    within("#holds_hold") { find("button[type=submit]").click }
    assert_selector ".ag-row", text: "파손 확인"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "U-04 U-07 the audit and count screens speak Korean, and closing the day asks first" do
    @lab.run(5)
    login_as "demo-manager"
    visit "/ui/audit-events"
    select "역할 부여", from: "f_kind"
    click_button "조회"
    assert_selector "table tbody tr", text: "역할 부여"
    assert_no_selector "table", text: /GRANTED|VIEWER/
    assert_sheet_fits "u04-audit"
    visit "/ui/count-evidences"
    select "승인 대기", from: "f_status"
    click_button "조회"
    assert_selector "[data-screen-state=empty]"

    visit "/ui/business-day"
    day = find("[data-role=current-day]").text
    check "confirm_open_work" # the stock of the lab is still at the dock
    message = dismiss_confirm { within("#day_close") { click_button "마감" } }
    assert_includes message, "다시 열 수 없습니다"
    assert_equal day, find("[data-role=current-day]").text
    accept_confirm { within("#day_close") { click_button "마감" } }
    assert_selector "#day_notice", text: "#{day} 업무일을 마감했습니다"
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end
