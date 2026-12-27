require "test_helper"
require_relative "../../support/read_api_support"

# MD-01: 기준정보 조회 화면 (/ui/masters 와 상품·거래처·위치 목록). 기대값은 손으로 적었다. 등록·수정은 masters_write_test.rb 에 있다.
class Ui::MastersScreenTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include ReadApi

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze
  PAIR = { warehouse_id: 1, owner_id: 1 }.freeze
  LISTS = %w[/ui/masters/products /ui/masters/parties /ui/masters/locations].freeze

  setup do
    setup_read_world!
    @dev_secret = SecureRandom.hex(16)
    configure_wms(dev_login: true, dev_login_secret: @dev_secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    # 화주 2(고객 B)의 상품 2와 창고 2의 위치 9. 화주 1의 화면에 나오면 안 된다.
    sql = ActiveRecord::Base.connection
    sql.execute("INSERT INTO product(product_id,product_code,base_uom,name) VALUES(2,'SECRET-2','EA','다른 화주 상품'),(3,'NB03','BOX','가방')")
    sql.execute("INSERT INTO party(party_id,party_code,name,owner_id) VALUES(4,'SECRET-4','다른 화주 거래처',2)")
    sql.execute("INSERT INTO stock_avail_ctrl VALUES(1,2,2,0),(1,1,3,0)")
    sql.execute("INSERT INTO warehouse(warehouse_id,warehouse_code) VALUES(2,'W2')")
    sql.execute("INSERT INTO location(location_id,warehouse_id,location_type,allocatable) VALUES(9,2,'STORAGE','Y')")
    @viewer = dev_user("mvera", %w[VIEWER])
    @nobody = dev_user("meve", [])
    dev_user("mcounter", %w[COUNTER])
    @audit_start = audit_rows.size
  end

  teardown { teardown_evidence_world! }

  def dev_user(name, roles)
    id = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: name)
    roles.each { |role| Wms::UserAdmin.grant!(@admin, user_id: id, warehouse_id: 1, owner_id: 1, role: role) }
    id
  end

  def login_as(name)
    reset!
    post "/ui/login", params: { subject: name, dev_secret: @dev_secret }, headers: MODERN
    assert_redirected_to "/ui"
  end

  def screen(path, query = {}) = get("#{path}#{"?#{query.to_query}" if query.any?}", headers: MODERN)
  def state = css_select("#screen-state").first&.[]("data-screen-state")
  def table_rows = css_select("tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }
  def new_audit = audit_rows.drop(@audit_start)

  test "UI-DESIGN-11 the menu opens the products of the pair; its name is shown and the three lists are one click away" do
    login_as "mvera"
    screen("/ui/masters")
    assert_redirected_to "/ui/masters/products?owner_id=1&warehouse_id=1"
    follow_redirect!(headers: MODERN.dup)
    assert_select "[data-role=pair]", "창고 W1 · A사(화주)"
    assert_select "[data-role=pairs]", 0, "one pair: nothing to choose"
    links = css_select("[data-kind]")
    assert_equal %w[상품 거래처 위치], links.map { |a| a.text.strip }
    links.each do |link|
      get link["href"], headers: MODERN
      assert_response :ok
      assert_nil state
    end
    assert_empty new_audit
  end

  test "UI-DESIGN-11 pairs are chosen by name, only those the user may read, and no number is typed" do
    Wms::UserAdmin.grant!(@admin, user_id: @viewer, warehouse_id: 2, owner_id: 1, role: "VIEWER")
    Wms::UserAdmin.grant!(@admin, user_id: @viewer, warehouse_id: 1, owner_id: 2, role: "COUNTER") # does not read stock
    login_as "mvera"
    screen("/ui/masters/locations", PAIR)
    choices = css_select("[data-role=pairs] a")
    assert_equal ["창고 W1 · A사(화주)", "창고 W2 · A사(화주)"], choices.map { |a| a.text.strip }
    assert_equal ["창고 W1 · A사(화주)"], css_select("[data-role=pairs] [aria-current]").map { |a| a.text.strip }
    get choices.last["href"], headers: MODERN
    assert_equal [["번호 9", "보관", "사용"]], table_rows
    [{}, { warehouse_id: "x", owner_id: 1 }].each do |query|
      screen("/ui/masters/products", query)
      assert_select "[data-role=pairs] a", 2
      assert_select "input:not([type=hidden])[name=warehouse_id]", 0
    end
  end

  test "MD-01 index: no stock read role, or a revoked one, shows no pair" do
    %w[meve mcounter].each do |name|
      login_as name
      screen("/ui/masters")
      assert_response :ok
      assert_equal "empty", state, name
    end
    grant = Wms::Grants.open_for(@viewer, 1, 1, "STOCK_READ").first
    Wms::UserAdmin.revoke!(@admin, grant_id: grant[:grant_id])
    login_as "mvera"
    screen("/ui/masters")
    assert_equal "empty", state
  end

  test "MD-01 products: only the products of the pair, never those of another owner" do
    login_as "mvera"
    screen("/ui/masters/products", PAIR)
    assert_equal [%w[NB03 가방 BOX 사용], %w[NB01 노트북 EA 사용]], table_rows
    refute_includes response.body, "SECRET-2"
  end

  test "MST-01 parties: only the parties of the owner, not the owner and not those of another owner" do
    login_as "mvera"
    screen("/ui/masters/parties", PAIR)
    assert_equal [%w[V1 공급업체 사용], ["B1", "고객 B", "사용"]], table_rows
    refute_includes response.body, "SECRET-4"
  end

  test "MD-01 locations: the locations of the warehouse only; one without a code shows its number" do
    login_as "mvera"
    screen("/ui/masters/locations", PAIR)
    assert_equal [["번호 3", "출고 준비", "사용"], ["번호 2", "보관", "사용"], ["번호 1", "입고장", "사용"]], table_rows
  end

  test "MST-01 search: a part of the code or the name, wildcards are plain text" do
    login_as "mvera"
    { "nb0" => 2, "노트" => 1, "%" => 0, "_" => 0, "SECRET" => 0 }.each do |text, count|
      screen("/ui/masters/products", PAIR.merge(q: text))
      assert_equal count, table_rows.size, text
    end
  end

  test "MST-01 a user without the role sees the detail but no form; a row of another owner is not opened" do
    login_as "mvera"
    screen("/ui/masters/products", PAIR.merge(id: 1, new: 1))
    assert_select "#masters_panel [data-role=facts]", /NB01/
    assert_select "#masters_panel form", 0
    assert_select "#masters_new_link, dialog[aria-label$=등록]", 0
    screen("/ui/masters/products", PAIR.merge(id: 2))
    assert_response :ok
    assert_select "#masters_panel", 0
    refute_includes response.body, "SECRET-2"
  end

  test "MD-01 paging walks every row once" do
    login_as "mvera"
    { "/ui/masters/products" => %w[NB03 NB01], "/ui/masters/locations" => ["번호 3", "번호 2", "번호 1"] }.each do |path, ids|
      screen(path, PAIR.merge(limit: 1))
      seen = table_rows.map(&:first)
      while (link = css_select("a[rel=next]").first)
        get link["href"], headers: MODERN
        seen += table_rows.map(&:first)
      end
      assert_equal ids, seen
    end
  end

  test "MD-01 another pair is refused with one DENIED row and shows nothing" do
    login_as "mvera"
    LISTS.each do |path|
      [{ warehouse_id: 1, owner_id: 2 }, { warehouse_id: 2, owner_id: 1 }].each do |pair|
        count = new_audit.size
        screen(path, pair)
        assert_response :forbidden
        assert_equal "denied", state
        assert_select "table", 0
        assert_equal count + 1, new_audit.size
        assert_equal ["DENIED", "STOCK_READ", "UI", @viewer], new_audit.last.values_at(:kind, :action_code, :channel, :actor_id)
      end
    end
  end

  test "MD-01 initial, invalid and unknown conditions" do
    login_as "mvera"
    LISTS.each do |path|
      screen(path)
      assert_equal "initial", state
      { { warehouse_id: "x", owner_id: 1 } => "ID", { owner_id: 1 } => "FIELDS", PAIR.merge(limit: 201) => "LIMIT", PAIR.merge(product_id: 1) => "UNKNOWN_PARAM" }.each do |query, code|
        screen(path, query)
        assert_response :bad_request
        assert_select ".badge", text: code
      end
    end
    assert_empty new_audit
  end

  test "MD-01 login is required and the dev login switch closes the screens" do
    (LISTS + ["/ui/masters"]).each do |path|
      reset!
      screen(path, PAIR)
      assert_redirected_to "/ui/login"
    end
    configure_wms(dev_login: false)
    screen("/ui/masters")
    assert_response :not_found
  end
end
