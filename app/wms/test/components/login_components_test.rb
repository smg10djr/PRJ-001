require "test_helper"
require "view_component/test_helpers"
require "rails-dom-testing"

# State-by-state rendering of the login components (no database).
class LoginComponentsTest < ActiveSupport::TestCase
  include ViewComponent::TestHelpers
  include Rails::Dom::Testing::Assertions

  def document_root_element = Nokogiri::HTML5.parse(rendered_content)

  test "login form without a failure has two fields and no alert" do
    render_inline(LoginFormComponent.new(action: "/ui/login"))
    assert_select "form[action='/ui/login'][method=post]"
    assert_select "input[name=subject]"
    assert_select "input[type=password][name=dev_secret]"
    assert_select "[role=alert]", 0
  end

  test "login form after a failure shows one message" do
    render_inline(LoginFormComponent.new(action: "/ui/login", failed: true))
    assert_select "[role=alert]", 1
    assert_select "span", text: "로그인할 수 없습니다."
  end

  test "user bar shows the subject escaped and a logout post button" do
    render_inline(UserBarComponent.new(subject: "<b>x</b>", logout_path: "/ui/logout"))
    assert_select "[data-role=current-user]", text: "<b>x</b>"
    assert_select "b", 0
    assert_select "form[action='/ui/logout'][method=post]"
  end
end
