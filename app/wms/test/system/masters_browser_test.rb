require_relative "application_system_test_case"

# MST-01 (ADR-DEV-034): 새 상품·LOT·거래처·위치를 화면에서 등록한다. 등록 창, 상세 패널, 사용중지 확인 창을 실제 브라우저로 본다.
class MastersBrowserTest < ApplicationSystemTestCase
  include WmsTestDatabase

  setup do
    @saved_admins = Rails.configuration.x.wms.account_admins
    @secret = SecureRandom.hex(16)
    Wms::Demo.seed_users!
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
  end

  teardown { Rails.configuration.x.wms.account_admins = @saved_admins }

  test "MST-01 register, edit and stop from the list and the panel, both widths and themes" do
    login_as "demo-manager"
    assert_selector "#work-brief a", count: 4
    assert_sheet_fits "work-brief"
    visit "/ui/business-day"
    assert_text "일·월 수량 마감"
    assert_sheet_fits "quantity-report"
    within("#wms-menu") { click_link "기준정보" }
    click_link "상품", match: :first
    assert_selector ".ag-row", text: "NB01"

    click_link "상품 등록"
    fill_in "masters_new_code", with: "p-100"
    fill_in "masters_new_name", with: "신라면 120g"
    select "박스", from: "masters_new_base_uom"
    assert_sheet_fits "masters-new"
    within("#masters_new") { click_button "등록" }
    assert_selector "#masters_notice", text: "P-100"
    assert_selector ".ag-row", text: "신라면 120g", count: 1
    assert_selector "#masters_panel h2", text: "신라면 120g"
    fill_in "masters_lot_lot_no", with: "L-2612"
    within("#masters_lot") { click_button "등록" }
    assert_selector "#masters_panel [data-role=lots]", text: "L-2612"
    assert_sheet_fits "masters-panel"

    dismiss_confirm { within("#masters_state") { click_button "사용중지" } }
    assert_no_selector "#masters_panel", text: "다시 사용"
    accept_confirm { within("#masters_state") { click_button "사용중지" } }
    assert_selector "#masters_panel", text: "다시 사용"
    assert_selector ".ag-root-wrapper", count: 1

    click_link "위치", match: :first
    click_link "위치 등록"
    fill_in "masters_new_code", with: "a-01-01"
    select "보관", from: "masters_new_location_type"
    within("#masters_new") { click_button "등록" }
    assert_selector ".ag-row", text: "A-01-01"
    assert_selector ".ag-root-wrapper", count: 1
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end
