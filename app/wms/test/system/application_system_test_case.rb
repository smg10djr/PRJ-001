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
end
