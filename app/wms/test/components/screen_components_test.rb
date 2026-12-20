require "test_helper"
require "view_component/test_helpers"
require "rails-dom-testing"

# IN04-U01 at component level: every state of the read screen parts, no database.
class ScreenComponentsTest < ActiveSupport::TestCase
  include ViewComponent::TestHelpers
  include Rails::Dom::Testing::Assertions

  def document_root_element = Nokogiri::HTML5.parse(rendered_content)

  test "screen state: initial, empty, denied, fault and every input error code have a fixed message" do
    render_inline(ScreenStateComponent.new(state: :initial))
    assert_select "#screen-state[data-screen-state=initial] [data-state=info]"
    render_inline(ScreenStateComponent.new(state: :empty))
    assert_select "[data-screen-state=empty] [data-state=empty]"
    render_inline(ScreenStateComponent.new(state: :denied))
    assert_select "[data-screen-state=denied] [role=alert] .badge", "DENIED"
    render_inline(ScreenStateComponent.new(state: :fault))
    assert_select "[data-screen-state=fault] [role=alert]"
    assert_select "span", text: ScreenStateComponent::FAULT
    ScreenStateComponent::MESSAGES.each do |code, text|
      render_inline(ScreenStateComponent.new(state: :invalid, error_code: code))
      assert_select ".badge", code
      assert_select "span", text: text
    end
  end

  test "screen state: an unknown error code gets the general text and a list renders nothing" do
    render_inline(ScreenStateComponent.new(state: :invalid, error_code: "<b>x</b>"))
    assert_select "span", text: "조건이 올바르지 않습니다."
    assert_select "b", 0
    assert_equal "", render_inline(ScreenStateComponent.new(state: :list)).to_html.strip
  end

  test "query form: labelled inputs, required mark, hint, and the error link only when invalid" do
    fields = [{ name: "warehouse_id", label: "창고", value: "1", required: true }, { name: "limit", label: "건수", value: nil, hint: "기본 50" }]
    render_inline(QueryFormComponent.new(action: "/ui/stock", fields: fields))
    assert_select "form[action='/ui/stock'][method=get]"
    assert_select "label[for=f_warehouse_id]", /창고/
    assert_select "input#f_warehouse_id[value='1'][required]"
    assert_select "input#f_limit[aria-describedby=h_limit]"
    assert_select "#h_limit", "기본 50"
    assert_select "[aria-invalid]", 0
    render_inline(QueryFormComponent.new(action: "/ui/stock", fields: fields, invalid: true))
    assert_select "input#f_warehouse_id[aria-describedby=screen-state][aria-invalid=true]"
    assert_select "input#f_limit[aria-describedby='h_limit screen-state']"
  end

  test "query form escapes a value" do
    render_inline(QueryFormComponent.new(action: "/x", fields: [{ name: "a", label: "A", value: %("><script>x</script>) }]))
    assert_select "script", 0
  end

  test "result table: caption, scoped headers, numeric alignment, nil cells, escaped values" do
    render_inline(ResultTableComponent.new(caption: "목록", rows: [{ id: 1, name: "<i>a</i>", qty: "1.000", note: nil }], columns: [
      { key: :id, label: "번호", numeric: true }, { key: :name, label: "이름" }, { key: :qty, label: "수량", numeric: true }, { key: :note, label: "비고" }
    ]))
    assert_select "table caption", "목록"
    assert_select "thead th[scope=col]", 4
    assert_select "tbody th[scope=row]", "1"
    assert_select "td.text-right", "1.000"
    assert_select "i", 0
    assert_select "td", text: "<i>a</i>"
    assert_select "[data-controller=ag-grid]", 0
  end

  test "result table with a grid carries the same cells as JSON" do
    component = ResultTableComponent.new(caption: "구획", grid: true, rows: [{ a: 1, b: "2.500" }, { a: 3, b: nil }],
                                         columns: [{ key: :a, label: "A", numeric: true }, { key: :b, label: "B", numeric: true }])
    render_inline(component)
    assert_select "[data-controller=ag-grid][data-ag-grid-rows-value]"
    assert_select "[data-ag-grid-target=grid][hidden]"
    assert_equal [{ "a" => "1", "b" => "2.500" }, { "a" => "3", "b" => "" }], JSON.parse(component.rows_json)
    assert_equal [{ "field" => "a", "headerName" => "A", "numeric" => true }, { "field" => "b", "headerName" => "B", "numeric" => true }],
                 JSON.parse(component.column_defs_json)
  end

  test "pager: count with a next link, or the last page" do
    render_inline(PagerComponent.new(count: 50, next_path: "/ui/stock?before_id=7"))
    assert_select "[data-role=page-count]", "50건"
    assert_select "a[rel=next]", "다음 쪽"
    assert_equal "/ui/stock?before_id=7", css_select("a[rel=next]").first["href"]
    assert_select "[data-role=last-page]", 0
    render_inline(PagerComponent.new(count: 3, next_path: nil))
    assert_select "a[rel=next]", 0
    assert_select "[data-role=last-page]"
  end

  test "availability: value, negative value and no control row" do
    render_inline(AvailabilityComponent.new(availability: { product_id: 7, available_qty: "12.500" }, product_id: 7))
    assert_select "[data-role=available-qty]", "12.500"
    assert_select ".text-error", 0
    render_inline(AvailabilityComponent.new(availability: { product_id: 7, available_qty: "-500.000" }, product_id: 7))
    assert_select "[data-role=available-qty].text-error", "-500.000"
    assert_select ".stat-desc", "예약이 공급보다 많습니다."
    render_inline(AvailabilityComponent.new(availability: nil, product_id: 9))
    assert_select "[data-role=availability]", 0
    assert_select ".badge", "NOT_FOUND"
  end

  test "user bar lists the screen links when given" do
    render_inline(UserBarComponent.new(subject: "v", logout_path: "/ui/logout", links: [["재고", "/ui/stock"]]))
    assert_select "nav[aria-label] a[href='/ui/stock']", "재고"
  end
end
