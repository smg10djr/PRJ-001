require_relative "inbound_screen_test"

# UI-LOOKUP-01: the rows of the common lookup window. The reference data has one product (NB01) and two parties of owner 1.
class Ui::LookupTest < Ui::InboundScreenTest
  def self.runnable_methods = public_instance_methods(false).map(&:to_s).grep(/\Atest_/)

  def rows(kind, **query)
    get "/ui/lookup", params: { kind: kind, warehouse_id: 1, owner_id: 1, **query }, headers: MODERN
    css_select("tbody tr").map { |tr| [tr["data-id"], tr["data-text"]] }
  end

  test "LK-01 one condition looks in the code and the name; wildcards are plain text; stopped rows only for a search condition" do
    login_as "demo-operator"
    db = ActiveRecord::Base.connection
    db.execute("INSERT INTO party(party_id,party_code,name,owner_id,active) VALUES(10,'OLD','중지한 거래처',1,0),(11,'A_1','<b>a</b>',1,1)")
    assert_equal [%w[3], %w[3], %w[2]], ["v1", "공급", "고객"].map { |q| rows("parties", q: q).map(&:first) }
    assert_equal [["11", "<b>a</b> (A_1)"]], rows("parties", q: "_")
    refute_includes response.body, "<b>"
    assert_empty rows("parties", q: "%")
    assert_match(/조건에 맞는 내용이 없습니다/, response.body)
    assert_equal %w[11 2 3], rows("parties").map(&:first)
    assert_equal %w[11 2 10 3], rows("parties", stopped: 1).map(&:first)
    stub_const(Wms::MasterQuery, :LOOKUP_LIMIT, 1) do
      assert_equal %w[11], rows("parties").map(&:first)
      assert_match(/처음 1건만/, response.body)
    end
  end

  test "LK-02 the window needs STOCK_READ on the pair, and MASTER_WRITE for the products of another warehouse; wrong input is refused" do
    login_as "demo-operator"
    denied = -> { Wms::Sql.all("SELECT action_code FROM auth_audit WHERE kind='DENIED' ORDER BY audit_id").map { |r| r[:action_code] } }
    before = denied.call.size
    assert_empty rows("parties", owner_id: 2)
    assert_response :forbidden
    assert_empty rows("elsewhere")
    assert_response :forbidden
    assert_equal %w[STOCK_READ MASTER_WRITE], denied.call.drop(before)
    [{ kind: "users" }, { kind: "products", warehouse_id: "x" }, { kind: "products", q: "a" * 121 }].each do |query|
      get "/ui/lookup", params: { warehouse_id: 1, owner_id: 1, **query }, headers: MODERN
      assert_response :bad_request
    end
    login_as "demo-admin"
    assert_empty rows("products")
    assert_response :forbidden
    refute_match(/노트북/, response.body)
  end

  test "LK-05 the count screen chooses the product by name with STOCK_READ and by number without; the dates are calendar inputs" do
    login_as "demo-manager"
    get "/ui/count-evidences?warehouse_id=1&owner_id=1&product_id=1", headers: MODERN
    assert_select "#f_product_id[value='노트북 (NB01)']"
    assert_select "#f_product_id_value[name=product_id][value='1']"
    get "/ui/count-evidences?warehouse_id=1&owner_id=2&product_id=1", headers: MODERN
    assert_select "[data-lookup]", 0
    assert_select "label[for=f_product_id]", /상품 번호/
    refute_match(/노트북/, response.body)
    get "/ui/business-day", headers: MODERN
    assert_select "input[type=date]#open_until[name=open_until][required]"
  end
end
