require "test_helper"

# MVP-S5: browser tests. `bin/rails test` does not run test/system; the `mvp_system` suite in harness.yml does
# (`ruby bin/rails test test/system`). Headless Chrome is driven by Selenium; Selenium Manager fetches the browser
# driver on first use and keeps it in the folder named by the SE_CACHE_PATH environment variable.
# Capybara 3.40 resets Chrome with Storage.clearDataForOrigin origin "*", which current Chrome rejects ("* is not a valid
# URL") and so fails every test in its teardown. The cookies are already cleared by the call before it, so a test-only
# shim ignores exactly that refusal.
module ChromeResetShim
  private

  def execute_cdp(cmd, params = {})
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError
    raise unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"
  end
end
Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeResetShim)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]

  private

  # @secret: the dev login secret of the test.
  def login_as(name)
    visit "/ui/login"
    if page.current_path == "/ui" # an earlier browser test left its session
      find('summary[aria-label="사용자 메뉴"]').click
      click_button "로그아웃"
      assert_current_path "/ui/login"
    end
    fill_in "subject", with: name
    fill_in "dev_secret", with: @secret
    click_button "로그인"
    assert_current_path "/ui"
  end

  # UI-LOOKUP-01: opens the lookup window of the field and chooses the row with this code.
  def choose_master(id, code)
    find("[data-lookup]:has(##{id}) button").click
    within("dialog[open][aria-labelledby=lookup_title]") { find("tbody button", exact_text: code).click }
    assert_no_selector "dialog[open][aria-labelledby=lookup_title]"
  end

  # Puts a master number in a form field: a lookup field takes the row of that number, any other field the number itself.
  def set_number(field, number)
    return field.set(number) unless field.has_ancestor?("[data-lookup]", wait: 0)

    choose_master(field[:id], Wms::Sql.value(field[:id].end_with?("party_id") ? "SELECT party_code FROM party WHERE party_id=?" : "SELECT product_code FROM product WHERE product_id=?", number.to_i))
  end

  # No sideways scroll at both widths. With WMS_SHOTS set, a picture of each width and theme is kept there for a human look.
  def assert_sheet_fits(name)
    [1400, 390].each do |width|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: width, height: 900, deviceScaleFactor: 1, mobile: false)
      assert page.evaluate_script("document.documentElement.scrollWidth <= innerWidth"), "#{name} at #{width}px"
      %w[wms wms-dark].each do |theme|
        next unless ENV["WMS_SHOTS"]

        was = page.evaluate_script("document.documentElement.dataset.theme")
        page.execute_script("document.documentElement.dataset.theme = arguments[0]", theme)
        page.save_screenshot(File.join(ENV["WMS_SHOTS"], "#{name}-#{width}-#{theme}.png"))
        page.execute_script("document.documentElement.dataset.theme = arguments[0]", was)
      end
    end
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end
end
