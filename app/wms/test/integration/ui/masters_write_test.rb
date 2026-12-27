require "test_helper"
require_relative "../../support/read_api_support"

# MST-01 (ADR-DEV-034): 기준정보 등록·수정·사용중지. MT 번호는 docs/20-spec/PRJ-001-MST-01.md 8절. 기대값은 손으로 적었다.
class Ui::MastersWriteTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include ReadApi

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze
  PAIR = "warehouse_id=1&owner_id=1".freeze
  WORK = %w[INBOUND RECEIVER RETURNER PUTAWAY OUTBOUND PICKER SHIPPER].freeze

  setup do
    setup_read_world!
    @dev_secret = SecureRandom.hex(16)
    configure_wms(dev_login: true, dev_login_secret: @dev_secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
    Wms::Sql.run("INSERT INTO stock_avail_ctrl VALUES(1,2,1,0)") unless Wms::Sql.value("SELECT 1 FROM stock_avail_ctrl WHERE owner_id=2")
    @manager = dev_user("mina", %w[MASTER_MANAGER VIEWER] + WORK)
    @other = dev_user("otto", %w[MASTER_MANAGER VIEWER], owner_id: 2)
    dev_user("vic", %w[VIEWER])
    login_as "mina"
  end

  teardown { teardown_evidence_world! }

  def dev_user(name, roles, owner_id: 1)
    id = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: name)
    roles.each { |role| Wms::UserAdmin.grant!(@admin, user_id: id, warehouse_id: 1, owner_id: owner_id, role: role) }
    id
  end

  def login_as(name)
    reset!
    post "/ui/login", params: { subject: name, dev_secret: @dev_secret }, headers: MODERN
    assert_redirected_to "/ui"
  end

  def principal(name) = Wms::Principal.new(user_id: Wms::Sql.value("SELECT user_id FROM wms_user WHERE subject=?", name), issuer: Wms::DevLogin::ISSUER, subject: name, channel: "UI", request_id: "t", credential: "SESSION")
  def save(path, values, pair: PAIR) = post("/ui/masters/#{path}#{path.include?("?") ? "&" : "?"}#{pair}", params: values, headers: MODERN)
  def open_row(kind, id, pair: PAIR) = get("/ui/masters/#{kind}?#{pair}&id=#{id}", headers: MODERN)
  def error_code = css_select("[role=alert] .badge").first&.text
  def row(table, id) = Wms::Sql.one("SELECT * FROM #{table} WHERE #{table}_id=?", id)

  def created_id
    assert_response :see_other, response.body[/role="alert".*?<\/div>/m].to_s
    response.location[/[?&]id=(\d+)/, 1].to_i
  end

  def product!(code: "P001", name: "신라면", uom: "BOX")
    save("products", { code: code, name: name, base_uom: uom })
    created_id
  end

  def version_of(kind, id)
    open_row(kind, id)
    css_select("#masters_state input[name=version]").first["value"]
  end

  def run_command(code, input) = Wms::EngineGateway.execute(code, input, principal: principal("mina"))
  def doc(code, key, lines, **extra) = run_command(code, { warehouse_id: 1, owner_id: 1, request_key: key, lines: lines }.merge(extra))
  def flat(code, key, **fields) = run_command(code, { request_key: key, source_id: key, effective_date: BUSINESS_DAY }.merge(fields))

  def refused(code)
    error = assert_raises(BusinessEngine::Error) { yield }
    assert_equal code, error.message
    assert_equal 422, Wms::ErrorMapper.call(error).status
  end

  test "MT-01 a product, parties, locations and a LOT made on the screens go from plan to shipment" do
    product = product!
    save("parties", { code: "s-01", name: "면 공장" })
    supplier = created_id
    save("parties", { code: "C-01", name: "이천 마트" })
    customer = created_id
    dock, storage, staging = { "D-01" => "RECEIVING", "A-01-01" => "STORAGE", "G-01" => "STAGING" }.map do |code, type|
      save("locations", { code: code, location_type: type })
      created_id
    end
    save("products/lot?id=#{product}", { lot_no: "20261227-a" })
    assert_redirected_to(/id=#{product}/)
    lot = Wms::Sql.one("SELECT * FROM lot WHERE product_id=?", product)
    assert_equal "20261227-A", lot[:lot_no]
    assert_equal ["S-01", "면 공장", 1, 1], row("party", supplier).values_at(:party_code, :name, :owner_id, :active)
    assert_equal ["A-01-01", "STORAGE", 1, 1], row("location", storage).values_at(:location_code, :location_type, :warehouse_id, :active)
    assert_equal 0, Wms::Sql.value("SELECT unalloc_reserved_qty FROM stock_avail_ctrl WHERE warehouse_id=1 AND owner_id=1 AND product_id=?", product)

    plan = doc("INBOUND_REGISTER", "P", [{ product_id: product, plan_base_qty: 100 }], doc_no: "P-1", source_party_id: supplier)
    arrival = doc("ARRIVAL_REGISTER", "A", [{ inbound_line_id: plan["line_ids"][0], actual_product_id: product, lot_id: lot[:lot_id], arrived_base_qty: 100 }], doc_no: "A-1", dock_location_id: dock)
    check = doc("INSPECTION_REGISTER", "I", [{ arrival_line_id: arrival["line_ids"][0], portion_no: 1, pass_qty: 100, fail_qty: 0 }])
    receipt = flat("RECEIPT_CONFIRM", "R", arrival_line_id: arrival["line_ids"][0], inspection_id: check["line_ids"][0], confirmed_qty: 100)
    slice = BusinessEngine::ReceiptLine.find(receipt["receipt_line_id"]).slice_id
    task = doc("PUTAWAY_TASK_CREATE", "T", [{ receipt_line_id: receipt["receipt_line_id"], from_slice_id: slice, to_location_id: storage, request_qty: 100 }], task_no: "T-1", assigned_user_id: @manager)
    flat("PUTAWAY_EXECUTE", "U", task_line_id: task["line_ids"][0], move_qty: 100)
    stored = Wms::Sql.value("SELECT slice_id FROM stock_slice WHERE location_id=?", storage)
    order = doc("OUTBOUND_REGISTER", "O", [{ product_id: product, request_qty: 30 }], ship_to_party_id: customer, ext_order_no: "O-1", split_no: 1)["line_ids"][0]
    flat("STOCK_RESERVE", "V", outbound_line_id: order, reserve_qty: 30)
    claim = flat("STOCK_ALLOCATE", "L", outbound_line_id: order, slice_id: stored, allocate_qty: 30)["commitment_id"]
    pick = doc("PICK_TASK_CREATE", "K", [{ commitment_id: claim, from_slice_id: stored, to_location_id: staging, request_qty: 30 }], task_no: "K-1", assigned_user_id: @manager)
    picked = flat("PICK_EXECUTE", "X", task_line_id: pick["line_ids"][0], pick_qty: 30)["commitment_id"]
    doc("OUTBOUND_CHECK", "Q", [{ commitment_id: picked, pass_qty: 30, fail_qty: 0 }])
    flat("SHIP_CONFIRM", "S", outbound_line_id: order, commitment_id: picked, ship_qty: 30)
    assert_equal 70, BusinessEngine::StockSlice.where(product_id: product).sum(:on_hand_qty)
    assert_invariants_clean
    assert_auth_clean
  end

  test "MT-02 a code is unique within its owner, warehouse or product; another owner may use the same code" do
    product = product!
    save("products", { code: " p001 ", name: "너구리", base_uom: "BOX" })
    assert_response :conflict
    assert_equal "DUPLICATE_CODE", error_code
    assert_select "#masters_new_name[value=너구리]"
    save("locations", { code: "A-1", location_type: "STORAGE" })
    save("locations", { code: "A-1", location_type: "STAGING" })
    assert_equal "DUPLICATE_CODE", error_code
    2.times { save("products/lot?id=#{product}", { lot_no: "L1" }) }
    assert_equal "DUPLICATE_CODE", error_code
    login_as "otto"
    save("products", { code: "P001", name: "진라면", base_uom: "BOX" }, pair: "warehouse_id=1&owner_id=2")
    assert_equal ["P001", "진라면", 2], row("product", created_id).values_at(:product_code, :name, :owner_id)
    get "/ui/masters/products?#{PAIR}", headers: MODERN
    assert_response :forbidden
    refute_includes response.body, "신라면"
  end

  test "MT-03 nothing is left when the control row or the history cannot be written" do
    [[BusinessEngine::StockControl, :open!], [Wms::Clock, :now_ms]].each do |target, name|
      before = table_snapshot.except("lab_seq", "sqlite_sequence", "auth_audit")
      admin = Wms::MasterAdmin.new(principal("mina"), warehouse_id: 1, owner_id: 1)
      target.stub(name, ->(*, **) { raise "stop" }) do
        assert_raises(RuntimeError) { admin.create(:products, { code: "X1", name: "x", base_uom: "EA" }) }
      end
      assert_equal before, table_snapshot.except("lab_seq", "sqlite_sequence", "auth_audit"), name
    end
  end

  test "MT-04 a used product keeps its code and unit; its name may change; an unused one may change everything" do
    version = version_of("products", 1)
    assert_select "#masters_edit_name[value=노트북]"
    assert_select "#masters_edit_code, #masters_edit_base_uom", 0
    { code: "NB99", base_uom: "BOX" }.each do |field, value|
      save("products/edit?id=1", { version: version, field => value })
      assert_response 422
      assert_equal "IN_USE", error_code
    end
    save("products/edit?id=1", { version: version, name: "노트북 14인치" })
    assert_redirected_to(/id=1/)
    assert_equal ["NB01", "EA", "노트북 14인치"], row("product", 1).values_at(:product_code, :base_uom, :name)
    open_row("products", 1)
    assert_select "[data-role=history] li", { count: 1, text: /이름 노트북 → 노트북 14인치.*mina/m }

    fresh = product!
    save("products/edit?id=#{fresh}", { version: version_of("products", fresh), code: "P002", name: "신라면 컵", base_uom: "EA" })
    assert_equal ["P002", "EA", "신라면 컵"], row("product", fresh).values_at(:product_code, :base_uom, :name)
    doc("INBOUND_REGISTER", "P", [{ product_id: fresh, plan_base_qty: 1 }], doc_no: "P-1")
    save("products/edit?id=#{fresh}", { version: version_of("products", fresh), base_uom: "BOX" })
    assert_equal "IN_USE", error_code
  end

  test "MT-04 the empty code of an old location can be filled once, even in use" do
    save("locations/edit?id=2", { version: version_of("locations", 2), code: "A-01" })
    assert_redirected_to(/id=2/)
    save("locations/edit?id=2", { version: version_of("locations", 2), code: "A-02" })
    assert_equal "IN_USE", error_code
    assert_equal "A-01", row("location", 2)[:location_code]
  end

  test "MT-05 a stopped product or party cannot start new work; work already started and a repeated request go on" do
    product = product!
    save("parties", { code: "C1", name: "마트" })
    party = created_id
    plan = ->(key, id = product, **extra) { doc("INBOUND_REGISTER", key, [{ product_id: id, plan_base_qty: 10 }], doc_no: key, **extra) }
    first = plan.("P1", source_party_id: party)
    save("products/state?id=#{product}", { version: version_of("products", product), active: "0" })
    assert_equal 0, row("product", product)[:active]
    before = BusinessEngine::InboundOrder.count
    refused("PRODUCT_STOPPED") { plan.("P2") }
    refused("PRODUCT_STOPPED") { doc("TRANSFER_PLAN_REGISTER", "P3", [{ product_id: product, plan_base_qty: 1 }], doc_no: "P3") }
    refused("PRODUCT_STOPPED") { doc("OUTBOUND_REGISTER", "O1", [{ product_id: product, request_qty: 1 }], ship_to_party_id: party, ext_order_no: "O1", split_no: 1) }
    assert_equal before, BusinessEngine::InboundOrder.count
    assert_equal first, plan.("P1", source_party_id: party)

    arrival = doc("ARRIVAL_REGISTER", "A1", [{ inbound_line_id: first["line_ids"][0], actual_product_id: product, lot_id: nil, arrived_base_qty: 10 }], doc_no: "A1", dock_location_id: 1)
    check = doc("INSPECTION_REGISTER", "I1", [{ arrival_line_id: arrival["line_ids"][0], portion_no: 1, pass_qty: 10, fail_qty: 0 }])
    flat("RECEIPT_CONFIRM", "R1", arrival_line_id: arrival["line_ids"][0], inspection_id: check["line_ids"][0], confirmed_qty: 10)
    save("products/lot?id=#{product}", { lot_no: "L1" })
    assert_equal "INACTIVE", error_code

    save("parties/state?id=#{party}", { version: version_of("parties", party), active: "0" })
    refused("PARTY_STOPPED") { plan.("P4", 1, source_party_id: party) }
    save("products/state?id=#{product}", { version: version_of("products", product), active: "1" })
    plan.("P5")
    assert_invariants_clean
  end

  test "MT-05 a caller without the right gets DENIED, not the state of the product" do
    product = product!
    save("products/state?id=#{product}", { version: version_of("products", product), active: "0" })
    error = assert_raises(BusinessEngine::Error) do
      Wms::EngineGateway.execute("INBOUND_REGISTER", { warehouse_id: 1, owner_id: 1, request_key: "Z", doc_no: "Z", lines: [{ product_id: product, plan_base_qty: 1 }] }, principal: principal("vic"))
    end
    assert_equal "DENIED", error.message
  end

  test "MT-06 a location is stopped only when it is empty; a stopped one cannot be chosen" do
    save("locations", { code: "S-9", location_type: "STORAGE" })
    storage = created_id
    save("locations", { code: "D-9", location_type: "RECEIVING" })
    dock = created_id
    stop = ->(id) { save("locations/state?id=#{id}", { version: version_of("locations", id), active: "0" }) }
    plan = doc("INBOUND_REGISTER", "P", [{ product_id: 1, plan_base_qty: 10 }], doc_no: "P")["line_ids"][0]
    arrival = doc("ARRIVAL_REGISTER", "A", [{ inbound_line_id: plan, actual_product_id: 1, lot_id: nil, arrived_base_qty: 6 }], doc_no: "A", dock_location_id: dock)["line_ids"][0]
    stop.(dock) # 인수하지 않은 도착
    assert_equal "LOCATION_BUSY", error_code
    check = doc("INSPECTION_REGISTER", "I", [{ arrival_line_id: arrival, portion_no: 1, pass_qty: 6, fail_qty: 0 }])["line_ids"][0]
    receipt = flat("RECEIPT_CONFIRM", "R", arrival_line_id: arrival, inspection_id: check, confirmed_qty: 6)["receipt_line_id"]
    slice = BusinessEngine::ReceiptLine.find(receipt).slice_id
    task = doc("PUTAWAY_TASK_CREATE", "T", [{ receipt_line_id: receipt, from_slice_id: slice, to_location_id: storage, request_qty: 6 }], task_no: "T", assigned_user_id: @manager)["line_ids"][0]
    [dock, storage].each do |id| # 재고, 끝나지 않은 지시의 도착 위치
      stop.(id)
      assert_equal "LOCATION_BUSY", error_code
    end
    flat("PUTAWAY_EXECUTE", "U", task_line_id: task, move_qty: 6)
    stop.(storage)
    assert_equal "LOCATION_BUSY", error_code
    stop.(dock)
    assert_equal 0, row("location", dock)[:active]
    refused("LOCATION_STOPPED") { doc("ARRIVAL_REGISTER", "A2", [{ inbound_line_id: plan, actual_product_id: 1, lot_id: nil, arrived_base_qty: 4 }], doc_no: "A2", dock_location_id: dock) }
  end

  test "MT-07 no role, or the role on another owner, changes nothing and leaves one DENIED row" do
    { "vic" => PAIR, "otto" => PAIR }.each do |name, pair|
      login_as name
      before = table_snapshot.except("auth_audit")
      count = audit_rows.size
      save("products", { code: "P9", name: "x", base_uom: "EA" }, pair: pair)
      assert_response :forbidden
      assert_equal before, table_snapshot.except("auth_audit"), name
      assert_equal ["MASTER_WRITE", "DENY", "UI"], audit_rows.drop(count).first.values_at(:action_code, :decision, :channel)
    end
    login_as "otto"
    save("products/edit?id=1", { version: "x", name: "훔친 이름" }, pair: "warehouse_id=1&owner_id=2")
    assert_equal "NOT_FOUND", error_code unless row("product", 1)[:owner_id] == 2
    assert_equal "노트북", row("product", 1)[:name]
  end

  test "MT-08 the second of two people is refused and sees the value of the first" do
    version = version_of("products", 1)
    save("products/edit?id=1", { version: version, name: "첫째" })
    save("products/edit?id=1", { version: version, name: "둘째" })
    assert_response :conflict
    assert_equal "STALE_ROW", error_code
    assert_select "[data-role=facts]", /첫째/
    assert_select "#masters_edit_name[value=둘째]"
    save("products/edit?id=1", { version: css_select("#masters_edit_version").first["value"], name: "둘째" })
    assert_equal "둘째", row("product", 1)[:name]
    save("products/state?id=1", { version: version, active: "0" })
    assert_equal "STALE_ROW", error_code
    assert_equal 1, row("product", 1)[:active]
  end

  test "MT-09 a new product does not change who may close the business day; a new pair is refused" do
    scopes = BusinessEngine::BusinessDays.scopes
    product!
    assert_equal scopes, BusinessEngine::BusinessDays.scopes
    Wms::Sql.run("INSERT INTO warehouse(warehouse_id,warehouse_code) VALUES(2,'W2')")
    Wms::UserAdmin.grant!(@admin, user_id: @manager, warehouse_id: 2, owner_id: 1, role: "MASTER_MANAGER")
    save("products", { code: "P2", name: "x", base_uom: "EA" }, pair: "warehouse_id=2&owner_id=1")
    assert_equal scopes, BusinessEngine::BusinessDays.scopes
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM product WHERE product_code='P2'")
  end

  test "a product of the same owner can be used in another warehouse without a second product" do
    product = product!
    Wms::Sql.run("INSERT INTO warehouse(warehouse_id,warehouse_code) VALUES(2,'W2')")
    Wms::Sql.run("INSERT INTO stock_avail_ctrl VALUES(2,1,1,0)")
    %w[MASTER_MANAGER VIEWER].each { |role| Wms::UserAdmin.grant!(@admin, user_id: @manager, warehouse_id: 2, owner_id: 1, role: role) }
    pair = "warehouse_id=2&owner_id=1"
    get "/ui/masters/products?#{pair}&new=1", headers: MODERN
    get css_select("[data-lookup]:has(#masters_use_product_id)").first["data-url"], headers: MODERN
    assert_equal ["신라면 (P001)"], css_select("tbody tr").map { |tr| tr["data-text"] }
    2.times { save("products/use", { product_id: product }, pair: pair) }
    assert_equal product, created_id
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM product WHERE product_code='P001'")
    assert_equal 2, Wms::Sql.value("SELECT count(*) FROM stock_avail_ctrl WHERE product_id=?", product)
  end

  test "wrong values are refused with a reason and keep what was typed" do
    count = Wms::Sql.value("SELECT count(*) FROM product")
    { { code: "한글", name: "x", base_uom: "EA" } => "CODE", { code: "-A", name: "x", base_uom: "EA" } => "CODE", { code: "A" * 41, name: "x", base_uom: "EA" } => "CODE",
      { code: "A1", name: " ", base_uom: "EA" } => "FIELDS", { code: "A1", name: "x" * 101, base_uom: "EA" } => "FIELDS", { code: "A1", name: "x", base_uom: "박스" } => "FIELDS",
      { code: "A1", name: "x" } => "FIELDS", { code: %w[A], name: "x", base_uom: "EA" } => "FIELDS" }.each do |values, code|
      save("products", values)
      assert_response 422
      assert_equal code, error_code, values.inspect
    end
    assert_equal count, Wms::Sql.value("SELECT count(*) FROM product")
    save("products", { code: "A1", name: "<b>x</b>", base_uom: "EA" })
    get response.location, headers: MODERN
    refute_includes response.body, "<b>x</b>"
  end

  test "the unit list follows the common code UOM when it exists" do
    { "" => "단위", "EA" => "낱개", "CAN" => "캔" }.each { |code, label| Wms::Sql.run("INSERT INTO sys_code VALUES('UOM',?,?,1,1)", code, label) }
    get "/ui/masters/products?#{PAIR}&new=1", headers: MODERN
    assert_equal ["CAN (캔)", "EA (낱개)"], css_select("#masters_new_base_uom option").map(&:text).drop(1)
  end
end
