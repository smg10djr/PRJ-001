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
