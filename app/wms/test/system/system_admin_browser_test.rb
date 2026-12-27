require_relative "application_system_test_case"

class SystemAdminBrowserTest < ApplicationSystemTestCase
  include WmsTestDatabase

  test "SYS-07 local admin navigates all pages and creates group on mobile" do
    secret = SecureRandom.hex(16)
    Wms::Demo.seed_users!
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: secret,
                  account_admins: [[Wms::DevLogin::ISSUER, "demo-admin"]])
    Ui::SessionsController::ATTEMPT_STORE.clear
    visit "/ui/login"
    if page.current_path == "/ui"
      find('summary[aria-label="사용자 메뉴"]').click
      click_button "로그아웃"
      assert_current_path "/ui/login"
    end
    fill_in "subject", with: "demo-admin"
    fill_in "dev_secret", with: secret
    click_button "로그인"
    find("#wms-menu summary", text: "시스템관리").click
    assert_selector "#wms-menu details a", count: 14
    click_link "사용자관리", exact: true
    assert_selector "h1", text: "사용자관리"
    page.execute_script("localStorage.removeItem('wms-theme')")
    visit "/ui/system"
    assert_selector "html[data-theme=wms]"
    page.current_window.resize_to(390, 900)
    assert_no_selector "#wms-menu"
    find('button[aria-label="메뉴 열기 및 접기"]').click
    assert_selector "#wms-menu details[open] [aria-current=page]", text: "사용자관리"
    click_link "그룹관리", exact: true
    assert_no_selector "#wms-menu"
    click_button "그룹 등록"
    fill_in "그룹명", with: "출고팀"
    click_button "저장"
    assert_text "저장했습니다."
    assert_selector ".ag-row", text: "출고팀"
    [390, 1400].each do |width|
      page.current_window.resize_to(width, 900)
      Wms::SystemAdmin::PAGES.each do |key, title|
        visit "/ui/system/#{key}"
        assert_selector "h1", text: title
        find('button[aria-label="메뉴 열기 및 접기"]').click if width == 390
        assert_selector "#wms-menu details[open] a[aria-current=page]", text: title
        assert_no_selector "nav[aria-label='시스템관리']"
        find('button[aria-label="메뉴 닫기"]').click if width == 390
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{key} at #{width}"
      end
      find('button[aria-label="어두운 테마"]').click if width == 390
    end
    assert_selector "html[data-theme=wms-dark]"
  ensure
    page.execute_script("localStorage.removeItem('wms-theme')")
    page.current_window.resize_to(1400, 1400)
  end
end
