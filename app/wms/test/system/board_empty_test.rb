require_relative "application_system_test_case"

# UAT-01 U-01: a list-and-panel screen with no rows renders no grid targets; the controller must not raise there.
class BoardEmptyTest < ApplicationSystemTestCase
  include WmsTestDatabase

  setup do
    @saved_admins = Rails.configuration.x.wms.account_admins
    @secret = SecureRandom.hex(16)
    Wms::Demo.seed_users!
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
  end

  teardown { Rails.configuration.x.wms.account_admins = @saved_admins }

  test "UI-12 admin keeps the standard boards without reading stock" do
    configure_wms(account_admins: [[Wms::DevLogin::ISSUER, "demo-admin"]])
    login_as "demo-admin"
    %w[inbound putaway outbound holds exceptions].each do |screen|
      visit "/ui/#{screen}?new=1&line=1"
      assert_selector ".board-page .board-search input[disabled]"
      assert_selector ".board-page .board", text: "재고 조회 권한이 필요합니다"
      assert_no_selector ".board-page form[method=post], .board-panel, .ag-row"
      assert_sheet_fits "admin-#{screen}"
    end
    login_as "demo-operator"
    visit "/ui/inbound"
    assert_selector ".board-page .board-search input[type=search]:enabled"
    find("#wms-menu summary", text: "시스템관리").click
    assert_selector "#wms-menu details a", count: 14
    Wms::SystemAdmin::PAGES.each do |key, title|
      find("#wms-menu a[href='/ui/system/#{key}/mine']").click
      assert_current_path "/ui/system/#{key}/mine"
      assert_selector "[data-role=personal-system] h1", text: title
      assert_sheet_fits "my-#{key}" if %w[users effective].include?(key)
    end
  end

  test "UAT-01 U-01 empty lists connect and disconnect without a console error" do
    page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
      window.__errors = []
      const original = console.error
      console.error = (...args) => { window.__errors.push(args.map(String).join(" ")); original(...args) }
    JS
    visit "/ui/login"
    if page.current_path == "/ui" # an earlier browser test left its session
      find('summary[aria-label="사용자 메뉴"]').click
      click_button "로그아웃"
      assert_current_path "/ui/login"
    end
    fill_in "subject", with: "demo-operator"
    fill_in "dev_secret", with: @secret
    click_button "로그인"
    assert_current_path "/ui"

    ["반입", "적치", "출고", "예외 처리", "보류", "재고·가용량", "현황"].each do |name|
      within("#wms-menu") { click_link name, match: :first }
      assert_selector "#wms-menu [aria-current=page]", text: name
    end
    assert_equal [], page.evaluate_script("window.__errors")
  end
end
