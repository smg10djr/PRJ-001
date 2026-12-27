require_relative "application_system_test_case"

# UI-TABS-01 (docs/50-results/PRJ-001-UI-TABS-01-result.md): the menu opens screens as tabs above the page.
class ScreenTabsTest < ApplicationSystemTestCase
  include WmsTestDatabase

  setup do
    @secret = SecureRandom.hex(16)
    Wms::Demo.seed_users!
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    login_as "demo-operator"
    page.execute_script("sessionStorage.removeItem('wms-tabs')")
    visit "/ui"
  end

  test "TAB-01 menu adds tabs, a tab keeps its address and typed text, closing goes to the neighbour" do
    assert_tabs "현황", active: "현황"
    assert_no_selector ".wms-tabs button"
    menu "보류"
    menu "재고·가용량"
    assert_tabs "현황", "보류", "재고·가용량", active: "재고·가용량"
    click_button "필터" # UI-DESIGN-09: the condition is behind this button
    fill_in "location_id", with: "2"
    find(".board-search button[type=submit]").click
    assert_current_path(/location_id=2/)
    address = page.current_url

    click_button "필터"
    fill_in "location_id", with: "3" # typed, not searched
    tab "보류"
    assert_tabs "현황", "보류", "재고·가용량", active: "보류"
    menu "재고·가용량" # already open: no second tab, back to where it was
    assert_tabs "현황", "보류", "재고·가용량", active: "재고·가용량"
    assert_equal address, page.current_url
    click_button "필터"
    assert_field "location_id", with: "3"
    tab "재고·가용량" # the tab on display keeps the text too
    click_button "필터"
    assert_field "location_id", with: "3"
    menu "재고·가용량" # the menu item of the current screen opens it afresh
    assert_current_path "/ui/stock"
    click_button "필터"
    assert_field "location_id", with: ""

    page.refresh
    assert_tabs "현황", "보류", "재고·가용량", active: "재고·가용량"
    find('button[aria-label="보류 탭 닫기"]').click
    assert_tabs "현황", "재고·가용량", active: "재고·가용량"
    find('button[aria-label="재고·가용량 탭 닫기"]').click
    assert_current_path "/ui"
    assert_tabs "현황", active: "현황"
  end

  test "TAB-02 sent text does not come back, and the next user starts without the tabs" do
    menu "보류"
    menu "재고·가용량"
    click_button "필터"
    fill_in "location_id", with: "9"
    # A form whose answer was not seen when the user moved on.
    page.execute_script("document.querySelector('.board-search').dispatchEvent(new CustomEvent('turbo:submit-start', { bubbles: true }))")
    tab "보류"
    assert_tabs "현황", "보류", "재고·가용량", active: "보류"
    tab "재고·가용량"
    click_button "필터"
    assert_field "location_id", with: ""

    find('summary[aria-label="사용자 메뉴"]').click
    click_button "로그아웃"
    assert_current_path "/ui/login"
    assert_nil page.evaluate_script("sessionStorage.getItem('wms-tabs')")
    login_as "demo-viewer"
    assert_tabs "현황", active: "현황"
  end

  test "TAB-03 tabs that do not fit are behind 더 보기, none is cut off, and the current one stays in sight" do
    names = all("#wms-menu nav a span:first-of-type").map(&:text).reject { |name| name == "현황" }
    assert_operator names.size, :>, 6
    names.each { |name| menu name }
    all_names = ["현황", *names]
    [1700, 1400, 1100, 390].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      { "/ui/stock" => "재고·가용량", "/ui/scenarios" => "시나리오" }.each do |path, name|
        visit path
        assert_selector ".wms-tabs [aria-current=page]", text: name
        assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "tabs at #{width}px"
        page.document.synchronize(5, errors: [Minitest::Assertion]) do
          assert page.evaluate_script(<<~JS), "every tab in the bar is whole at #{width}px"
            (() => { const bar = document.querySelector(".wms-tabs").getBoundingClientRect(), more = document.querySelector(".tabs-more")
                     const end = more.hidden ? bar.right + 1 : more.getBoundingClientRect().left
                     return end <= bar.right + 1 && [...document.querySelectorAll("[data-screen-tabs-target=list] > li")].every(li => { const r = li.getBoundingClientRect(); return r.left >= bar.left && r.right <= end }) })()
          JS
        end
        hidden = page.evaluate_script("[...document.querySelectorAll('.tabs-rest a')].map(a => a.textContent)")
        shown = all("[data-screen-tabs-target=list] a").map(&:text)
        assert_equal all_names.sort, (shown + hidden).sort
        assert_equal hidden.any?, page.has_css?(".tabs-more", wait: 0)
        assert_equal hidden.size.to_s, find(".tabs-more span").text if hidden.any?
      end
    end
    # 390px, on 시나리오: open one from the list, close another there.
    assert_no_selector ".tabs-rest a"
    find(".tabs-more").click
    first, second = all(".tabs-rest a").map(&:text)
    find("button[aria-label='#{second} 탭 닫기']").click
    assert_no_selector ".tabs-rest a", text: second, exact_text: true
    find(".tabs-rest a", text: first, exact_text: true).click
    assert_selector "[data-screen-tabs-target=list] [aria-current=page]", text: first, exact_text: true
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  private

  def menu(name)
    find("#wms-menu nav a", text: name).click
    assert_selector ".wms-tabs [aria-current=page]", text: name
  end

  def tab(name) = find(".wms-tabs a", text: name, exact_text: true).click

  def assert_tabs(*names, active:)
    assert_selector ".wms-tabs [aria-current=page]", text: active, exact_text: true
    assert_equal names, all(".wms-tabs a").map(&:text)
  end

  def login_as(name)
    visit "/ui/login"
    if page.current_path == "/ui"
      find('summary[aria-label="사용자 메뉴"]').click
      click_button "로그아웃"
      assert_current_path "/ui/login"
    end
    fill_in "subject", with: name
    fill_in "dev_secret", with: @secret
    click_button "로그인"
    assert_current_path "/ui"
  end
end
