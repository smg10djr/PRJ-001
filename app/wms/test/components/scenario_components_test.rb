require "test_helper"
require "view_component/test_helpers"
require "rails-dom-testing"

# SCN-01: state-by-state rendering of the scenario components. No database.
class ScenarioComponentsTest < ActiveSupport::TestCase
  include ViewComponent::TestHelpers
  include Rails::Dom::Testing::Assertions

  def document_root_element = Nokogiri::HTML5.parse(rendered_content)
  def find(code) = Wms::ScenarioCatalog.find(code)

  test "steps: number, kind, values and shared scenarios" do
    render_inline(ScenarioStepsComponent.new(steps: find("STOCK_HOLD").steps, shared: { "RECORD_HOLD_EVENT" => [{ name: "보류 해제", path: "/x" }] }))
    assert_select "ol > li", 2
    assert_select "li[data-action-code=HOLD_STOCK] .badge-warning", "수량 변경"
    assert_select "li[data-action-code=RECORD_HOLD_EVENT] a[href='/x']", "보류 해제"
    assert_select "li[data-action-code=HOLD_STOCK] a", 0
  end

  test "steps: a document line step is marked as repeated, and no steps render nothing" do
    render_inline(ScenarioStepsComponent.new(steps: find("ARRIVAL_REGISTER").steps))
    assert_select ".badge-outline", { text: "줄마다 반복", count: 2 }
    render_inline(ScenarioStepsComponent.new(steps: []))
    assert_empty rendered_content.strip
  end

  test "group: a row with a screen, without one, and with a broken definition" do
    broken = find("RELEASE_HOLD").with(steps: [], error: "UNREADABLE")
    render_inline(ScenarioGroupComponent.new(name: "보류", rows: [
      { scenario: find("STOCK_HOLD"), path: "/a", screen: { name: "보류", path: "/ui/holds" } }, { scenario: broken, path: "/b", screen: nil }
    ]))
    assert_select "caption", /보류\s+2개/
    assert_select "#scenario_STOCK_HOLD a[href='/ui/holds']", "보류"
    assert_select "#scenario_RELEASE_HOLD .badge-error", /UNREADABLE/
    assert_select "#scenario_RELEASE_HOLD td:last-child", "화면 없음"
  end
end
