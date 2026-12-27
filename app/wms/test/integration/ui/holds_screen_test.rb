require "test_helper"

# MVP-S4 (ADR-DEV-024): the hold screen, EX-007 STEP 16 and 20, after STEP 01~15 through the S1, S2 and S3 forms
# (storage slice: on hand 40, allocated 30, available 10; 20 sit in staging, 30 are shipped). Expected values are written by hand.
# Quantities: [on hand in the storage slice, allocated in it, held in it, available of the product, ledger rows].
class Ui::HoldsScreenTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze
  PATHS = { "order" => "order", "reserve" => "reserve", "allocate" => "allocate", "pick_task" => "pick-task",
            "pick_execute" => "pick", "check" => "check", "ship" => "ship" }.freeze
  HOLD_PATHS = { "hold" => "hold", "release" => "release" }.freeze

  setup do
    @saved_admins = Rails.configuration.x.wms.account_admins
    @users = Wms::Demo.seed_users!
    @secret = SecureRandom.hex(16)
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: @secret)
    Ui::SessionsController::ATTEMPT_STORE.clear
  end

  teardown { Rails.configuration.x.wms.account_admins = @saved_admins }

  def login_as(name)
    reset!
    post "/ui/login", params: { subject: name, dev_secret: @secret }, headers: MODERN
    assert_redirected_to "/ui"
  end

  def count(table) = Wms::Sql.value("SELECT count(*) FROM #{table}").to_i
  def key_of(step) = css_select("#outbound_#{step}_request_key").first["value"]
  def value_of(step, field) = form_value("outbound_#{step}", field)
  def open_form(step) = get(outbound_form_path(step), headers: MODERN)
  # The key of the step's form; a step that is not offered gets a new one, as a form opened earlier would have.
  def new_key(step) = (open_form(step) && form_value("outbound_#{step}", "request_key")) || SecureRandom.uuid
  def error_code(step) = css_select("#outbound_#{step}_error .badge").first&.text
  def outbound_page = get("/ui/outbound", headers: MODERN)
  def alert_text = css_select("[role=alert]").map(&:text).join(" ").squish

  def location_qty(type) = Wms::Sql.value("SELECT coalesce(sum(s.on_hand_qty),0) FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE l.location_type=?", type).to_d
  def sum_of(sql) = Wms::Sql.value(sql).to_d
  def available = sum_of("SELECT raw_available FROM v_availability WHERE warehouse_id=1 AND owner_id=1 AND product_id=1")
  def quantities
    [sum_of("SELECT coalesce(sum(on_hand_qty),0) FROM stock_slice"), sum_of("SELECT coalesce(sum(allocated_qty),0) FROM stock_slice"), available,
     location_qty("STORAGE"), location_qty("STAGING"), sum_of("SELECT coalesce(sum(issued_qty),0) FROM outbound_line")]
  end

  # --- S1 and S2 forms (STEP 01~08) ---
  def s1(step, fields)
    form = step == "return" ? "custody_return" : step
    get inbound_form_path(form), headers: MODERN
    post "/ui/inbound/#{step}", params: fields.merge(request_key: css_select("#inbound_#{form}_request_key").first["value"]), headers: MODERN
    assert_response :see_other, alert_text
    follow_redirect!(headers: MODERN.dup)
  end

  # The forms are in the panel of the plan line: open the step's page, then read the value the screen filled in.
  def inbound_value(step, field)
    get inbound_form_path(step), headers: MODERN
    form_value("inbound_#{step}", field)
  end

  def step_01_to_05!
    s1("plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "100" })
    s1("arrival", { warehouse_id: "1", owner_id: "1", doc_no: "ARR-001", dock_location_id: "1", inbound_line_id: inbound_value("arrival", "inbound_line_id"),
                    actual_product_id: "1", lot_id: "", arrived_base_qty: "100" })
    s1("inspection", { warehouse_id: "1", owner_id: "1", arrival_line_id: inbound_value("inspection", "arrival_line_id"), portion_no: "1", pass_qty: "90", fail_qty: "10" })
    s1("receipt", { source_id: "RCPT-001", effective_date: inbound_value("receipt", "effective_date"), arrival_line_id: inbound_value("receipt", "arrival_line_id"),
                    inspection_id: inbound_value("receipt", "inspection_id"), confirmed_qty: "90" })
    s1("return", { warehouse_id: "1", owner_id: "1", arrival_line_id: inbound_value("custody_return", "arrival_line_id"), return_qty: "10" })
  end

  def putaway(path, fields)
    get putaway_form_path(path), headers: MODERN
    form = path == "task" ? "putaway_task" : "putaway_execute"
    post "/ui/putaway/#{path}", params: fields.merge(request_key: css_select("##{form}_request_key").first["value"]), headers: MODERN
    assert_response :see_other, alert_text
    follow_redirect!(headers: MODERN.dup)
  end

  def step_06_to_08!
    get putaway_form_path("task"), headers: MODERN
    v = ->(field) { form_value("putaway_task", field) }
    putaway("task", { warehouse_id: "1", owner_id: "1", task_no: "TP1", assigned_user_id: v.("assigned_user_id"), receipt_line_id: v.("receipt_line_id"),
                      from_slice_id: v.("from_slice_id"), to_location_id: "2", request_qty: "90" })
    [["PA-001", "60"], ["PA-002", "30"]].each do |source, qty|
      get putaway_form_path("execute"), headers: MODERN
      putaway("execute", { source_id: source, effective_date: css_select("#putaway_execute_effective_date").first["value"],
                           task_line_id: css_select("#putaway_execute_task_line_id").first["value"], move_qty: qty })
    end
  end

  def stock_ready!
    step_01_to_05!
    step_06_to_08!
  end

  # --- the outbound forms ---
  def filled(step, field) = form_value("outbound_#{step}", field) || outbound_default(step, field)

  def order_fields(qty = "80", no = "SO1")
    { warehouse_id: "1", owner_id: "1", ship_to_party_id: "2", ext_order_no: no, split_no: "1", product_id: "1", request_qty: qty }
  end

  def reserve_fields(qty, source = "RS-001")
    { source_id: source, effective_date: filled("reserve", "effective_date"), outbound_line_id: filled("reserve", "outbound_line_id"), reserve_qty: qty }
  end

  def allocate_fields(qty, source = "AL-001")
    { source_id: source, effective_date: filled("allocate", "effective_date"), outbound_line_id: filled("allocate", "outbound_line_id"),
      slice_id: filled("allocate", "slice_id"), allocate_qty: qty }
  end

  def task_fields(qty, no = "TK1")
    { warehouse_id: "1", owner_id: "1", task_no: no, assigned_user_id: filled("pick_task", "assigned_user_id"), commitment_id: filled("pick_task", "commitment_id"),
      from_slice_id: filled("pick_task", "from_slice_id"), to_location_id: "3", request_qty: qty }
  end

  def pick_fields(qty, source = "PK-001")
    { source_id: source, effective_date: filled("pick_execute", "effective_date"), task_line_id: filled("pick_execute", "task_line_id"), pick_qty: qty }
  end

  def check_fields(qty, fail = filled("check", "fail_qty")) = { warehouse_id: "1", owner_id: "1", commitment_id: filled("check", "commitment_id"), pass_qty: qty, fail_qty: fail }

  def ship_fields(qty, source = "SH-001")
    { source_id: source, effective_date: filled("ship", "effective_date"), outbound_line_id: filled("ship", "outbound_line_id"),
      commitment_id: filled("ship", "commitment_id"), ship_qty: qty }
  end

  FIELDS = { "order" => :order_fields, "reserve" => :reserve_fields, "allocate" => :allocate_fields, "pick_task" => :task_fields,
             "pick_execute" => :pick_fields, "check" => :check_fields, "ship" => :ship_fields }.freeze

  # Opens the screen, builds the fields from the prefilled form and posts them.
  def post_step(step, *args, key: nil, **extra)
    get outbound_form_path(step), headers: MODERN
    fields = send(FIELDS.fetch(step), *args).merge(extra)
    post "/ui/outbound/#{PATHS.fetch(step)}", params: fields.merge(request_key: key || form_value("outbound_#{step}", "request_key") || SecureRandom.uuid), headers: MODERN
  end

  def do!(step, *args)
    post_step(step, *args)
    assert_response :see_other, alert_text
    follow_redirect!(headers: MODERN.dup)
  end

  # The hold form is in the register dialog, the release form in the panel of the hold.
  def hold_page(step = "hold", hold = nil) = get(holds_form_path(step, hold), headers: MODERN)

  # A step that is not offered gets a new key, as a form opened earlier would have.
  def key_of_holds(step) = form_value("holds_#{step}", "request_key") || SecureRandom.uuid
  def hvalue(step, field) = form_value("holds_#{step}", field)
  def herror(step) = css_select("#holds_#{step}_error .badge").first&.text
  def slice_id = Wms::Sql.value("SELECT slice_id FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE l.location_type='STORAGE' AND s.on_hand_qty > 0").to_s

  def slice_quantities
    id = slice_id
    [sum_of("SELECT on_hand_qty FROM stock_slice WHERE slice_id=#{id}"), sum_of("SELECT allocated_qty FROM stock_slice WHERE slice_id=#{id}"),
     sum_of("SELECT coalesce(sum(hold_qty),0) FROM stock_hold WHERE slice_id=#{id} AND released_at IS NULL"), available, count("stock_ledger")]
  end

  def hold_fields(qty = "5", reason = "RECALL_REVIEW", source = "E10", slice: nil)
    { source_id: source, effective_date: hvalue("hold", "effective_date") || WmsTestDatabase::BUSINESS_DAY, slice_id: slice || hvalue("hold", "slice_id"), hold_qty: qty, hold_reason: reason }
  end

  def release_fields(source = "E11", hold: nil)
    { source_id: source, effective_date: hvalue("release", "effective_date") || WmsTestDatabase::BUSINESS_DAY,
      hold_id: hold || hvalue("release", "hold_id") || Wms::Sql.value("SELECT max(hold_id) FROM stock_hold").to_s }
  end

  HFIELDS = { "hold" => :hold_fields, "release" => :release_fields }.freeze

  # Opens the screen, builds the fields from the prefilled form and posts them.
  def post_hold(step, *args, key: nil, **extra)
    hold_page(step, extra[:hold])
    fields = send(HFIELDS.fetch(step), *args, **extra.slice(:slice, :hold)).merge(extra.except(:slice, :hold))
    post "/ui/holds/#{HOLD_PATHS.fetch(step)}", params: fields.merge(request_key: key || key_of_holds(step)), headers: MODERN
  end

  def hdo!(step, *args)
    post_hold(step, *args)
    assert_response :see_other, alert_text
    follow_redirect!(headers: MODERN.dup)
  end

  # EX-007 STEP 01~15 through the screens.
  def stock_to_step_15!
    stock_ready!
    do!("order")
    do!("reserve", "80")
    do!("allocate", "80")
    do!("pick_task", "80")
    do!("pick_execute", "50")
    do!("check", "50")
    do!("ship", "30")
    assert_equal [40, 30, 0, 10], slice_quantities.first(4)
  end

  test "S4-01 holding 5 of the storage slice leaves on hand 40 and allocated 30, available 10 to 5, no ledger row; the release form is prefilled" do
    login_as "demo-operator"
    stock_to_step_15!
    ledger = count("stock_ledger")
    hold_page
    assert_response :ok
    assert_select "nav a[href='/ui/holds']"
    assert_equal slice_id, hvalue("hold", "slice_id")
    assert_equal "RECALL_REVIEW", hvalue("hold", "hold_reason")
    assert_select "#holds_hold_slice_id option[selected][value=?]", slice_id
    get "/ui/holds", headers: MODERN
    assert_select "#holds_status_title ~ *", /열린 보류가 없습니다/
    hdo!("hold", "5")
    assert_select "#holds_notice", /1\. 재고 보류 완료 · .*보류 번호 \d+/
    assert_equal [40, 30, 5, 5, ledger], slice_quantities
    assert_equal 1, count("stock_hold WHERE released_at IS NULL")
    assert_equal "RECALL_REVIEW", Wms::Sql.value("SELECT hold_reason FROM stock_hold")
    assert_equal Wms::Sql.value("SELECT hold_id FROM stock_hold").to_s, hvalue("release", "hold_id")
    assert_select "#holds_status_title ~ * tbody tr td", text: "회수 검토"
    assert_select "#holds_status_title ~ * tbody tr th", text: "E10"
    assert_select "#holds_panel dd", text: "5"
    assert_invariants_clean
  end

  test "S4-02 releasing the hold gives available 10 again, on hand and allocated unchanged, no ledger row" do
    login_as "demo-operator"
    stock_to_step_15!
    ledger = count("stock_ledger")
    hdo!("hold", "5")
    hdo!("release")
    assert_select "#holds_notice", /2\. 보류 해제 완료 · .*해제한 보류 번호 \d+/
    assert_equal [40, 30, 0, 10, ledger], slice_quantities
    assert_equal 0, count("stock_hold WHERE released_at IS NULL")
    assert_equal 1, count("stock_hold WHERE released_at IS NOT NULL")
    assert_select "#holds_status_title ~ *", /열린 보류가 없습니다/
    assert_select "#holds_panel", /해제됨/
    assert_invariants_clean
  end

  test "S4-03 over the free quantity, a second release, PICK_SHORTAGE, a malformed reason and unknown slice and hold numbers are refused, never 500, input and key kept" do
    login_as "demo-operator"
    stock_to_step_15!
    hdo!("hold", "5")
    hold_id = hvalue("release", "hold_id")
    refusals = [
      ["hold", [ "11" ], {}, "FREE_QTY", 422, "hold_qty", "11", /빈 수량/],
      ["hold", [ "5", "PICK_SHORTAGE" ], {}, "RESERVED_REASON", 422, "hold_reason", "PICK_SHORTAGE", /시스템 전용/],
      ["hold", [ "5", "lower case" ], {}, "HOLD_REASON", 400, "hold_reason", "lower case", /영문 대문자/],
      ["hold", [ "5" ], { slice: "999999" }, "NOT_FOUND", 404, "slice_id", "999999", /찾을 수 없습니다/],
      ["release", [], { hold: "999999" }, "NOT_FOUND", 404, "hold_id", "999999", /찾을 수 없습니다/]
    ]
    refusals.each_with_index do |(step, args, extra, code, status, field, value, text), index|
      hold_page
      before = table_snapshot
      key = key_of_holds(step)
      post_hold(step, *args, key: key, **extra, source_id: "X#{index}")
      assert_response status, "#{code} #{response.body[/role=.alert.*?<\/div>/m]}"
      assert_equal code, herror(step), code
      assert_select "#holds_#{step}_error", text, code
      assert_equal value, hvalue(step, field), code
      assert_equal key, key_of_holds(step), code
      assert_equal before, table_snapshot, "#{code} changes no row"
    end
    hdo!("release", "E11")
    hold_page
    before = table_snapshot
    key = key_of_holds("release")
    post "/ui/holds/release", params: release_fields("E12", hold: hold_id).merge(request_key: key), headers: MODERN
    assert_response :unprocessable_entity
    assert_equal "ALREADY_RELEASED", herror("release")
    assert_select "#holds_release_error", /이미 해제/
    assert_equal hold_id, hvalue("release", "hold_id")
    assert_equal key, key_of_holds("release")
    assert_equal before, table_snapshot
    assert_equal [40, 30, 0, 10], slice_quantities.first(4)
    assert_invariants_clean
  end

  test "S4-04 a viewer is refused on both commands (403 DENIED) with audit rows on channel UI" do
    login_as "demo-operator"
    stock_to_step_15!
    hdo!("hold", "5")
    hold_page
    fields = { "hold" => hold_fields("2", "RECALL_REVIEW", "E20"), "release" => release_fields("E21") }
    login_as "demo-viewer"
    hold_page
    assert_response :ok
    before = table_snapshot.except("auth_audit")
    quantities_before = slice_quantities
    denied = count("auth_audit WHERE kind='DENIED'")
    fields.each do |step, params|
      post "/ui/holds/#{HOLD_PATHS.fetch(step)}", params: params.merge(request_key: key_of_holds(step)), headers: MODERN
      assert_response :forbidden, step
      assert_equal "DENIED", herror(step), step
    end
    assert_equal denied + 2, count("auth_audit WHERE kind='DENIED'")
    assert_equal ["UI"] * 2, Wms::Sql.all("SELECT channel FROM auth_audit WHERE kind='DENIED' ORDER BY audit_id DESC LIMIT 2").map { |r| r[:channel] }
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal quantities_before, slice_quantities
  end

  test "S4-05 without a login the screen and both commands go to the login" do
    get "/ui/holds", headers: MODERN
    assert_redirected_to "/ui/login"
    HOLD_PATHS.each_value do |path|
      post "/ui/holds/#{path}", params: { request_key: "k" }, headers: MODERN
      assert_redirected_to "/ui/login", path
    end
    assert_equal 0, count("stock_hold")
  end

  test "S4-06 the same key and content again changes nothing (REPLAY_ALLOWED); the same key with other content is 409 REQUEST_CONFLICT" do
    login_as "demo-operator"
    stock_to_step_15!
    hold_page
    key = key_of_holds("hold")
    post_hold("hold", "5", key: key)
    assert_response :see_other
    before = table_snapshot.except("auth_audit")
    post_hold("hold", "5", key: key)
    assert_response :see_other
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 1, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'")
    post_hold("hold", "4", key: key)
    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", herror("hold")
    assert_equal key, key_of_holds("hold")
    assert_equal before, table_snapshot.except("auth_audit")

    hold_page
    rkey = key_of_holds("release")
    post_hold("release", key: rkey)
    assert_response :see_other
    before = table_snapshot.except("auth_audit")
    post_hold("release", key: rkey)
    assert_response :see_other
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 2, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'")
    post_hold("release", "E99", key: rkey)
    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", herror("release")
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal [40, 30, 0, 10], slice_quantities.first(4)
  end

  test "S4-07 E1: server-owned keys in the forms are not passed to the engine" do
    login_as "demo-operator"
    stock_to_step_15!
    post_hold("hold", "5", business_day: "2030-01-01", authorize: "1", approval: "1")
    assert_response :see_other
    follow_redirect!(headers: MODERN.dup)
    assert_equal 1, count("stock_hold")
    assert_equal "2026-12-15", Wms::Sql.value("SELECT effective_date FROM work_event WHERE event_type='HOLD'").to_s
    last_event = Wms::Sql.value("SELECT coalesce(max(event_id),0) FROM work_event").to_i
    post_hold("release", business_day: "2030-01-01", authorize: "1", approval: "1")
    assert_response :see_other
    released = Wms::Sql.all("SELECT effective_date FROM work_event WHERE event_id > ?", last_event).map { |r| r[:effective_date].to_s } # R5: the release this request made
    assert_equal ["2026-12-15"], released
    assert_equal "2026-12-15", Wms::Sql.value("SELECT business_day FROM be_period LIMIT 1").to_s
    assert_equal [40, 30, 0, 10], slice_quantities.first(4)
  end

  test "S4-08 the demo seed gives HOLDER to the operator and the manager, not to the viewer; the menu follows" do
    assert_equal %w[STOCK_HOLD RELEASE_HOLD], Wms::Roles::MAP.fetch("HOLDER")
    roles = Wms::Sql.all("SELECT u.subject, g.role_code FROM scope_grant g JOIN wms_user u ON u.user_id=g.user_id WHERE g.revoked_at IS NULL")
                    .group_by { |r| r[:subject] }.transform_values { |rows| rows.map { |r| r[:role_code] } }
    assert_includes roles["demo-operator"], "HOLDER"
    assert_includes roles["demo-manager"], "HOLDER"
    refute_includes roles["demo-viewer"], "HOLDER"
    assert_equal %w[VIEWER], roles["demo-viewer"]
    assert_equal ["/ui/holds"], Wms::MenuFinder.call(@users["demo-operator"], name: "보류").map { |s| s[:view_path] }
    assert_empty Wms::MenuFinder.call(@users["demo-viewer"], name: "보류")
  end

  test "S4-03b the engine reasons of the hold path answer their exact status (R4) and have a screen message" do
    expected = { "HOLD_REASON" => 400 }
    %w[RESERVED_REASON FREE_QTY AVAILABLE ALREADY_RELEASED COUNT_REQUIRED RELEASE_DATE HOLD_LOCATION].each { |code| expected[code] = 422 }
    expected.each do |code, status|
      result = Wms::ErrorMapper.call(BusinessEngine::Error.new(code))
      assert_equal status, result.status, code
      assert_equal code, result.code
      assert Ui::HoldsController::MESSAGES.key?(code), "#{code} needs a screen message"
    end
  end

  test "BOARD-10 the search conditions filter the open holds; the panel shows the hold and its events; a hold of another owner opens no panel" do
    login_as "demo-operator"
    stock_to_step_15!
    hdo!("hold", "5")
    hold_id = Wms::Sql.value("SELECT hold_id FROM stock_hold").to_s
    location = Wms::Sql.value("SELECT location_id FROM stock_slice WHERE slice_id=?", slice_id.to_i).to_s
    rows = ->(query) { get("/ui/holds#{query}", headers: MODERN) && css_select("tbody th a[data-line]").map(&:text) }

    assert_equal ["E10"], rows.("")
    assert_select "a[data-tab]", 0
    assert_equal ["E10"], rows.("?doc=e1&location=#{location}&product=NB&reason=RECALL_REVIEW")
    %w[doc location product].each { |name| assert_equal [], rows.("?#{name}=999"), name }
    assert_equal [], rows.("?reason=QUALITY_CHECK") # U-06: the reason is chosen from the list
    get "/ui/holds?line=#{hold_id}&view=log", headers: MODERN
    assert_select "#holds_panel ol li", /보류 5/
    get "/ui/holds?line=#{hold_id}&view=stock", headers: MODERN
    assert_select "#holds_panel tbody tr", /보관 2/

    db = SQLite3::Database.new(ActiveRecord::Base.connection_db_config.database)
    db.execute("PRAGMA foreign_keys=OFF")
    db.execute("UPDATE stock_slice SET owner_id=2")
    db.close
    [hold_id, "999999", "x"].each do |id|
      get "/ui/holds?line=#{id}", headers: MODERN
      assert_response :ok
      assert_select "#holds_panel", 0
      assert_select "tbody th a[data-line]", 0
    end
  end
end

# UI-DESIGN-07: the list, the detail panel and the hold form of the stock screen, on the stock of EX-007 STEP 15
# (storage 40 with 30 allocated, staging 20 allocated, available 10). Expected values are written by hand.
class Ui::StockBoardTest < Ui::HoldsScreenTest
  def self.runnable_methods = public_instance_methods(false).map(&:to_s).grep(/\Atest_/)

  def stock(query = {}) = get("/ui/stock?#{{ warehouse_id: 1, owner_id: 1 }.merge(query).to_query}", headers: MODERN)
  def lines = css_select("[data-controller=board-grid] tbody a[data-line]").map { |a| a["data-line"] }
  def staging_id = Wms::Sql.value("SELECT slice_id FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE l.location_type='STAGING'").to_s
  def steps = css_select("[data-role=availability-steps] dd").map(&:text)

  # Presses the form of the panel with the given values changed.
  def post_from_panel(changes)
    form = css_select("#stock_hold form").first
    fields = form.css("input[name]").to_h { |i| [i["name"], i["value"]] }.except("authenticity_token").merge("hold_reason" => form_value("stock_hold", "hold_reason"))
    post form["action"], params: fields.merge(changes.stringify_keys), headers: MODERN
  end

  def prepare(user = "demo-operator")
    login_as "demo-operator"
    stock_to_step_15!
    login_as user unless user == "demo-operator"
  end

  test "STOCK-01 the conditions, the zones and the view by product" do
    prepare
    stock
    assert_equal [staging_id, slice_id].sort, lines.sort
    assert_equal ["전체 구역2", "입고장0", "보관1", "위치 21", "출고 준비1", "위치 31"], css_select("#stock_tree a").map { |a| a.text.squish.delete_prefix(" ") }
    { { zone: "STORAGE" } => [slice_id], { location_id: 3 } => [staging_id], { product: "nb0" } => [staging_id, slice_id], { product: "%" } => [], { zone: "RECEIVING" } => [] }.each do |query, expected|
      stock(query)
      assert_response :ok
      assert_equal expected.sort, lines.sort, query.inspect
    end
    assert_equal "empty", css_select("#screen-state").first["data-screen-state"]

    stock(mode: "product")
    assert_equal ["1"], lines
    assert_select "#stock_tree", 0
    assert_equal ["노트북", "NB01", "60", "50", "-", "-", "-", "10", ""], css_select("[data-controller=board-grid] tbody tr th, [data-controller=board-grid] tbody tr td").map { |c| c.text.strip }
    stock(mode: "product", product: "none")
    assert_equal [], lines
  end

  test "U-06 the reasons come from the common codes when they are set; the form, the list and the filter show the names" do
    login_as "demo-operator"
    stock_to_step_15!
    db = ActiveRecord::Base.connection
    db.execute("INSERT INTO sys_code VALUES('HOLD_REASON','','보류 사유',0,1),('HOLD_REASON','CUSTOMS','통관 대기',2,1),('HOLD_REASON','WET','젖음',1,1),('HOLD_REASON','OFF','안 씀',3,0),('HOLD_REASON','bad code','모양이 틀림',4,1)")
    hold_page
    assert_equal ["고르세요", "젖음", "통관 대기"], css_select("#holds_hold_hold_reason option").map(&:text)
    post_hold("hold", "5", hold_reason: "CUSTOMS")
    assert_response :see_other, alert_text
    follow_redirect!(headers: MODERN.dup)
    assert_select "#holds_status_title ~ * tbody tr td", text: "통관 대기"
    assert_select "#holds_panel", /사유 통관 대기/
    assert_equal "CUSTOMS", Wms::Sql.value("SELECT hold_reason FROM stock_hold")
    assert_includes css_select("#holds_search_reason option").map(&:text), "통관 대기"
  end

  test "STOCK-02 the panel explains the availability; reservations, holds and slices under count are taken off" do
    prepare
    stock(line: slice_id)
    assert_select "#stock_panel h2", "노트북"
    assert_equal %w[60 -50 0 0 0 10], steps
    assert_equal ["보관 2", "출고 준비 3"], css_select("#stock_panel tbody th").map { |c| c.text.squish }
    hdo!("hold", "4")
    do!("order", "3", "SO2")
    do!("reserve", "3", "RS-002")
    stock(line: 1, mode: "product")
    assert_equal %w[60 -50 -4 -3 0 3], steps
    assert_equal BigDecimal(3), available
    assert_select "#stock_hold", 0
  end

  test "STOCK-03 the hold of the panel: refused with the reason, input and key kept, then done and back on the slice" do
    prepare
    stock(line: slice_id, zone: "STORAGE")
    ledger = count("stock_ledger")
    key = css_select("#stock_hold_request_key").first["value"]
    before = table_snapshot
    post_from_panel(source_id: "HD-1", hold_qty: "11")
    assert_response :unprocessable_entity
    assert_equal "FREE_QTY", css_select("#stock_hold_error .badge").first.text
    assert_equal ["11", "HD-1", key], %w[hold_qty source_id request_key].map { |f| form_value("stock_hold", f) }
    assert_equal before, table_snapshot
    post_from_panel(hold_qty: "10", business_day: "2030-01-01", authorize: "1")
    assert_response :see_other
    follow_redirect!(headers: MODERN.dup)
    assert_select "#stock_notice", /재고 보류 완료 · 보류 번호 \d+/
    assert_equal [40, 30, 10, 0, ledger], slice_quantities
    assert_equal [slice_id], lines
    assert_select "#stock_panel dd.text-error", "0"
    assert_select "#stock_hold", 0, "nothing free is left to hold"
    assert_equal "2026-12-15", Wms::Sql.value("SELECT effective_date FROM work_event WHERE event_type='HOLD'").to_s
    assert_invariants_clean
  end

  test "STOCK-04 the hold form is offered on a free storage slice only and to a holder only; a posted hold of a viewer is refused" do
    prepare
    stock(line: staging_id)
    assert_select "#stock_panel"
    assert_select "#stock_hold", 0
    login_as "demo-viewer"
    stock(line: slice_id)
    assert_select "#stock_panel"
    assert_select "#stock_hold", 0
    before = table_snapshot.except("auth_audit")
    post "/ui/stock/hold?warehouse_id=1&owner_id=1", params: hold_fields("1", slice: slice_id).merge(request_key: SecureRandom.uuid), headers: MODERN
    assert_response :forbidden
    assert_equal "DENIED", css_select("#stock_hold_error .badge").first.text
    assert_equal before, table_snapshot.except("auth_audit")
    reset!
    post "/ui/stock/hold", params: { request_key: "k" }, headers: MODERN
    assert_redirected_to "/ui/login"
  end

  test "STOCK-05 a slice of another owner opens no panel" do
    prepare
    id = slice_id
    db = SQLite3::Database.new(ActiveRecord::Base.connection_db_config.database)
    db.execute("PRAGMA foreign_keys=OFF")
    db.execute("UPDATE stock_slice SET owner_id=2")
    db.close
    [id, "999999", "x"].each do |line|
      stock(line: line)
      assert_response :ok
      assert_select "#stock_panel", 0
      assert_equal [], lines
    end
  end
end
