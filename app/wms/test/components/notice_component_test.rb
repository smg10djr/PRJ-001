require "test_helper"
require "view_component/test_helpers"
require "rails-dom-testing"

# IN04-S05: state-by-state rendering of the example shared component. No database.
class NoticeComponentTest < ActiveSupport::TestCase
  include ViewComponent::TestHelpers
  include Rails::Dom::Testing::Assertions

  # assert_select looks at the last rendered fragment (Capybara is not installed).
  def document_root_element
    Nokogiri::HTML5.parse(rendered_content)
  end

  test "S05 empty state shows the default message and a status role" do
    render_inline(NoticeComponent.new(state: :empty))
    assert_select "div.alert[data-state=empty][role=status]"
    assert_select "span", text: "표시할 내용이 없습니다."
    assert_select ".badge", 0
  end

  test "S05 info state shows the given message" do
    render_inline(NoticeComponent.new(state: :info, message: "조회했습니다."))
    assert_select "div.alert.alert-info[data-state=info][role=status]"
    assert_select "span", text: "조회했습니다."
  end

  test "S05 warning state is a status, not a refusal" do
    render_inline(NoticeComponent.new(state: :warning, message: "확인하세요."))
    assert_select "div.alert.alert-warning[data-state=warning][role=status]"
    assert_select "span", text: "확인하세요."
  end

  test "S05 error state shows the reason code and an alert role" do
    render_inline(NoticeComponent.new(state: :error, code: "DENIED", message: "권한이 없습니다."))
    assert_select "div.alert.alert-error[data-state=error][role=alert]"
    assert_select ".badge", text: "DENIED"
    assert_select "span", text: "권한이 없습니다."
  end

  test "S05 escapes the message" do
    render_inline(NoticeComponent.new(state: :error, message: "<script>x</script>"))
    assert_select "script", 0
    assert_select "span", text: "<script>x</script>"
  end

  test "S05 rejects an unknown state" do
    assert_raises(ArgumentError) { NoticeComponent.new(state: :warn) }
  end
end
