require_relative "application_system_test_case"

# UI-LOOKUP-01: the lookup window and the calendar inputs in a browser.
class LookupBrowserTest < ApplicationSystemTestCase
  include WmsTestDatabase

  WINDOW = "dialog[open][aria-labelledby=lookup_title]".freeze

  setup do
    @saved_admins = Rails.configuration.x.wms.account_admins
    @secret = SecureRandom.hex(16)
    Wms::Demo.seed_users!
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    @lab = FullLab.new
  end

  teardown { Rails.configuration.x.wms.account_admins = @saved_admins }

  def sent(id) = find("##{id}_value", visible: :all).value

  test "LK-03 register: Enter opens the window with the typed text, the keys choose a row, a text without a choice is not sent" do
    @lab.run(5)
    login_as "demo-operator"
    visit "/ui/inbound?new=1"
    fill_in "inbound_plan_doc_no", with: "PO-9"
    fill_in "inbound_plan_plan_base_qty", with: "5"
    fill_in "inbound_plan_source_party_id", with: "공급"
    within("#inbound_plan") { click_button "등록" }
    assert_equal "돋보기를 눌러 목록에서 고르세요.", find("#inbound_plan_source_party_id").evaluate_script("this.validationMessage")
    assert_selector "#inbound_plan" # nothing was sent
    find("#inbound_plan_source_party_id").send_keys(:enter)
    within(WINDOW) do
      assert_selector "tbody tr", count: 1, text: "공급업체"
      assert_selector "thead th", count: 2
      find("input").set("")
      click_button "조회"
      assert_selector "tbody tr", count: 2
    end
    assert_sheet_fits "lookup"
    find("#{WINDOW} input").send_keys(:down, :down, :enter)
    assert_no_selector WINDOW
    assert_field "inbound_plan_source_party_id", with: "공급업체 (V1)"
    assert_equal "3", sent("inbound_plan_source_party_id")
    find("#inbound_plan_source_party_id").send_keys(:backspace)
    assert_equal "", sent("inbound_plan_source_party_id"), "typing takes the choice back"
    choose_master "inbound_plan_source_party_id", "V1"
    assert_sheet_fits "lookup-form"
    within("#inbound_plan") { click_button "등록" }
    assert_selector "#inbound_notice", text: "PO-9"
    assert_equal 3, Wms::Sql.value("SELECT source_party_id FROM inbound_order WHERE doc_no='PO-9'")
  end

  test "LK-04 conditions: the filter opens again with the choice, a tab keeps it, the stock box searches at once, dates have a calendar" do
    @lab.run(15)
    login_as "demo-operator"
    visit "/ui/inbound"
    click_button "필터"
    choose_master "inbound_search_party", "V1"
    assert_selector "#inbound_filter:popover-open"
    within("#wms-menu") { click_link "재고·가용량" }
    assert_selector "#f_product_id"
    within("#wms-menu") { click_link "반입" }
    click_button "필터"
    assert_field "inbound_search_party", with: "공급업체 (V1)"
    assert_equal "3", sent("inbound_search_party")
    assert_sheet_fits "lookup-filter"
    within("#inbound_filter") { click_button "조회" }
    assert_selector 'a[aria-label="공급처 공급업체 (V1) 조건 빼기"]'
    assert_current_path "/ui/inbound?q=&doc=&party=3&product=&kind="

    visit "/ui/stock"
    choose_master "f_product_id", "NB01"
    assert_selector 'a[aria-label="상품 노트북 (NB01) 조건 빼기"]'
    assert_sheet_fits "lookup-stock"

    find(".stock-grid .ag-row", text: "보관").click
    assert_selector "#stock_hold_effective_date[type=date]"
    assert_sheet_fits "date-panel"
    # The calendar itself is drawn by the browser, outside the page.
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end
