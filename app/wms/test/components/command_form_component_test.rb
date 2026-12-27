require "test_helper"
require "view_component/test_helpers"
require "rails-dom-testing"

# MVP-S1-C01~C02: state-by-state rendering of the command form (ready, error). No database.
class CommandFormComponentTest < ActiveSupport::TestCase
  include ViewComponent::TestHelpers
  include Rails::Dom::Testing::Assertions

  def document_root_element
    Nokogiri::HTML5.parse(rendered_content)
  end

  def build(error: nil)
    CommandFormComponent.new(id: "f", title: "1. 예정", action: "/ui/inbound/plan", request_key: "key-1", error: error,
                             fields: [{ name: "doc_no", label: "문서 번호", value: "PO-1" },
                                      { name: "lot_id", label: "로트", required: false, hint: "없으면 비워 둡니다" }])
  end

  test "C01 ready: POST form, hidden request key, labelled inputs, required mark only on required fields, no alert" do
    render_inline(build)
    assert_select "section[data-form-state=ready][aria-labelledby=f_title]"
    assert_select "form[method=post][action='/ui/inbound/plan']"
    assert_select "input[type=hidden][name=request_key][value=key-1]"
    assert_select "label[for=f_doc_no]", /문서 번호/
    assert_select "input#f_doc_no[required][value=PO-1]"
    assert_select "input#f_lot_id:not([required])"
    assert_select "input#f_lot_id[aria-describedby=f_lot_id_hint]"
    assert_select "[role=alert]", 0
    assert_select "input[aria-invalid]", 0
    assert_select "button[type=submit]", text: "등록"
  end

  test "C02 error: code and message in an alert, every input points at it and is marked invalid" do
    render_inline(build(error: { code: "PASS_LIMIT", message: "검수 합격 수량을 넘습니다." }))
    assert_select "section[data-form-state=error]"
    assert_select "#f_error[role=alert] .badge", text: "PASS_LIMIT"
    assert_select "#f_error", /검수 합격 수량을 넘습니다/
    assert_select "input#f_doc_no[aria-invalid=true][aria-describedby=f_error]"
    assert_select "input#f_lot_id[aria-describedby='f_lot_id_hint f_error']"
  end

  test "C03 options make a select with a prompt; the posted value stays chosen and the error is announced" do
    form = ->(value, error) { CommandFormComponent.new(id: "f", title: "처분", action: "/x", request_key: "k", error: error, fields: [{ name: "kind", label: "종류", value: value, options: [%w[정상 PASS], %w[파손 DAMAGE]] }]) }
    render_inline(form.call(nil, nil))
    assert_select "label[for=f_kind]", /종류/
    assert_equal ["", "PASS", "DAMAGE"], css_select("select#f_kind[name=kind][required] option").map { |option| option["value"] }
    assert_select "option[selected]", 0
    assert_select "input[type=text]", 0
    render_inline(form.call("DAMAGE", { code: "FAIL_LIMIT", message: "초과" }))
    assert_select "select#f_kind[aria-invalid=true][aria-describedby=f_error] option[selected][value=DAMAGE]"
  end
  test "C04 a lookup field shows the name and sends the number; a date field is a calendar input" do
    render_inline(CommandFormComponent.new(id: "f", title: "예정", action: "/x", request_key: "k", error: { code: "DATE", message: "날짜" }, fields: [
      { name: "product_id", label: "상품", value: "1", lookup: { url: "/ui/lookup?kind=products", text: "노트북 (NB01)" } }, { name: "effective_date", label: "적용일", value: "2026-12-15" }]))
    assert_select "label[for=f_product_id]", /상품/
    assert_select "[data-lookup][data-url='/ui/lookup?kind=products'] input#f_product_id[required]:not([name])[value='노트북 (NB01)'][aria-invalid=true][aria-describedby=f_error]"
    assert_select "[data-lookup] button[type=button][aria-label='상품 찾기']"
    assert_select "input[hidden][name=product_id][value='1']", 1
    assert_select "input[type=date]#f_effective_date[name=effective_date][value='2026-12-15']"
  end
end
