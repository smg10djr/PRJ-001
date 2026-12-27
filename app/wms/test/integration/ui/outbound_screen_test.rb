require "test_helper"

# MVP-S3 (ADR-DEV-024): the outbound screen, EX-007 STEP 09~15 and 17~19, after STEP 01~08 through the S1 and S2 forms
# (plan 100 -> arrival 100 -> inspection 90/10 -> receipt 90 -> return 10 -> putaway task 90 -> putaway 60 + 30, so 90 sit in
# the storage slice). Order SO1 for 80, ship-to party 2, pick from the storage slice to location 3. Expected values are written by hand.
# Quantities: [on hand total, allocated total, available, on hand in the storage slice, on hand in staging, issued on the order line].
class Ui::OutboundScreenTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze
  PATHS = { "order" => "order", "reserve" => "reserve", "allocate" => "allocate", "pick_task" => "pick-task",
            "pick_execute" => "pick", "check" => "check", "ship" => "ship" }.freeze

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
    css_select("#inbound_#{step}_#{field}").first["value"]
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
    v = ->(field) { css_select("#putaway_task_#{field}").first["value"] }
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

  def to_allocation!
    do!("order")
    do!("reserve", "80")
    do!("allocate", "80")
  end

  def to_pick_task!(qty = "80")
    to_allocation!
    do!("pick_task", qty)
  end

  test "S3-01 order 80, reserve 80 and allocate 80 leave available 10, allocated 80, on hand 90; the forms are prefilled" do
    login_as "demo-operator"
    stock_ready!
    assert_equal [90, 0, 90, 90, 0, 0], quantities
    outbound_page
    assert_response :ok
    assert_select "nav a[href='/ui/outbound']"
    do!("order")
    assert_select "#outbound_notice", /1\. 출고 지시 완료 · .*출고 줄 번호 \d+/
    assert_equal 1, count("outbound_order")
    assert_equal [90, 0, 90, 90, 0, 0], quantities
    line = Wms::Sql.value("SELECT outbound_line_id FROM outbound_line").to_s
    assert_equal line, value_of("reserve", "outbound_line_id"), "the new line opens with its first step"
    assert_equal "80", value_of("reserve", "reserve_qty")
    do!("reserve", "80")
    assert_select "#outbound_notice", /2\. 재고 예약 완료 · .*예약 번호 \d+/
    assert_equal [90, 0, 10, 90, 0, 0], quantities
    assert_equal line, value_of("allocate", "outbound_line_id")
    assert_equal Wms::Sql.value("SELECT slice_id FROM stock_slice WHERE on_hand_qty > 0").to_s, value_of("allocate", "slice_id")
    do!("allocate", "80")
    assert_select "#outbound_notice", /3\. 구획 할당 완료 · .*할당 번호 \d+/
    assert_equal [90, 80, 10, 90, 0, 0], quantities
    claim = Wms::Sql.value("SELECT commitment_id FROM stock_commitment WHERE commitment_stage='ALLOCATED'").to_s
    assert_equal claim, value_of("pick_task", "commitment_id")
    assert_equal Wms::Sql.value("SELECT slice_id FROM stock_commitment WHERE commitment_stage='ALLOCATED'").to_s, value_of("pick_task", "from_slice_id")
    assert_equal @users["demo-operator"].to_s, value_of("pick_task", "assigned_user_id")
    assert_equal "3", value_of("pick_task", "to_location_id")
    assert_select "#outbound_status_title ~ * tbody tr td", text: "피킹지시 대기"
    assert_invariants_clean
  end

  test "S3-02 a pick task for 80 changes no stock; picking 50 moves 50 from the storage slice to staging" do
    login_as "demo-operator"
    stock_ready!
    to_allocation!
    ledger = count("stock_ledger")
    do!("pick_task", "80")
    assert_select "#outbound_notice", /4\. 피킹지시 만들기 완료 · .*피킹지시 줄 번호 \d+/
    assert_equal 1, count("warehouse_task WHERE task_type='PICK'")
    assert_equal ledger, count("stock_ledger")
    assert_equal [90, 80, 10, 90, 0, 0], quantities
    assert_equal Wms::Sql.value("SELECT max(task_line_id) FROM warehouse_task_line").to_s, value_of("pick_execute", "task_line_id")
    do!("pick_execute", "50")
    assert_select "#outbound_notice", /5\. 피킹 실행 완료 · .*피킹 완료 번호 \d+/
    assert_equal [90, 80, 10, 40, 50, 0], quantities
    assert_equal "IN_PROGRESS", Wms::Sql.value("SELECT status FROM warehouse_task_line WHERE commitment_id IS NOT NULL")
    open_form("check")
    assert_equal Wms::Sql.value("SELECT commitment_id FROM stock_commitment WHERE commitment_stage='PICKED'").to_s, value_of("check", "commitment_id")
    assert_invariants_clean
  end

  test "S3-03 check 50 then ship 30 leaves on hand 60 and issued 30" do
    login_as "demo-operator"
    stock_ready!
    to_pick_task!
    do!("pick_execute", "50")
    do!("check", "50")
    assert_select "#outbound_notice", /6\. 출고 검수 완료 · .*검수 번호 \d+/
    assert_equal 0, Wms::Sql.value("SELECT fail_qty FROM outbound_check").to_d
    assert_equal [90, 80, 10, 40, 50, 0], quantities
    do!("ship", "30")
    assert_select "#outbound_notice", /7\. 출고 확정 완료 · .*출고 전표 \d+/
    assert_equal [60, 50, 10, 40, 20, 30], quantities
    assert_equal "PARTIALLY_SHIPPED", Wms::Sql.value("SELECT status FROM outbound_order")
    assert_invariants_clean
  end

  test "S3-04 pick 30, check 30 and ship 50 finish the order: on hand 10, issued 80, tasks done" do
    login_as "demo-operator"
    stock_ready!
    to_pick_task!
    do!("pick_execute", "50")
    do!("check", "50")
    do!("ship", "30")
    do!("pick_execute", "30", "PK-002")
    assert_equal [60, 50, 10, 10, 50, 30], quantities
    do!("check", "30")
    do!("ship", "50", "SH-002")
    assert_equal [10, 0, 10, 10, 0, 80], quantities
    assert_equal %w[DONE DONE], [Wms::Sql.value("SELECT status FROM warehouse_task_line WHERE commitment_id IS NOT NULL"),
                                 Wms::Sql.value("SELECT status FROM warehouse_task WHERE task_type='PICK'")]
    assert_equal "COMPLETED", Wms::Sql.value("SELECT status FROM outbound_order")
    assert_select "#outbound_status_title ~ * tbody tr td", text: "완료"
    assert_select "#outbound_panel form", 0
    assert_invariants_clean
  end

  test "S3-05 over the order (ORDER_LIMIT), ship without a check (PASS_SHORTAGE) and over the task (TASK_LIMIT) are refused, input and key kept" do
    login_as "demo-operator"
    stock_ready!
    do!("order")
    before = table_snapshot
    key = new_key("reserve")
    post_step("reserve", "81", key: key)
    assert_response :unprocessable_entity
    assert_equal "ORDER_LIMIT", error_code("reserve")
    assert_select "#outbound_reserve_error", /지시 수량/
    assert_equal "81", value_of("reserve", "reserve_qty")
    assert_equal key, key_of("reserve")
    assert_equal before, table_snapshot, "a refused reservation changes no row"
    assert_equal [90, 0, 90, 90, 0, 0], quantities

    do!("reserve", "80")
    do!("allocate", "80")
    do!("pick_task", "80")
    do!("pick_execute", "50")
    before = table_snapshot
    key = new_key("ship")
    post_step("ship", "30", key: key)
    assert_response :unprocessable_entity
    assert_equal "PASS_SHORTAGE", error_code("ship")
    assert_select "#outbound_ship_error", /검수/
    assert_equal "30", value_of("ship", "ship_qty")
    assert_equal key, key_of("ship")
    assert_equal before, table_snapshot
    assert_equal [90, 80, 10, 40, 50, 0], quantities

    before = table_snapshot
    key = new_key("pick_execute")
    post_step("pick_execute", "31", "PK-002", key: key) # 50 done of 80: 81 in all
    assert_response :unprocessable_entity
    assert_equal "TASK_LIMIT", error_code("pick_execute")
    assert_equal "31", value_of("pick_execute", "pick_qty")
    assert_equal key, key_of("pick_execute")
    assert_equal before, table_snapshot
    assert_equal [90, 80, 10, 40, 50, 0], quantities
    assert_invariants_clean
  end

  test "S3-06 the same order number and the same pick task number with new keys are refused as DOCUMENT_CONFLICT (409), nothing changes" do
    login_as "demo-operator"
    stock_ready!
    to_allocation!
    do!("pick_task", "50")
    before = table_snapshot
    key = new_key("order")
    post_step("order", "80", key: key)
    assert_response :conflict
    assert_equal "DOCUMENT_CONFLICT", error_code("order")
    assert_select "#outbound_order_error", /같은 문서 번호/
    assert_equal "SO1", value_of("order", "ext_order_no")
    assert_equal key, key_of("order")
    assert_equal before, table_snapshot
    assert_equal 1, count("outbound_order")

    before = table_snapshot
    key = new_key("pick_task")
    post_step("pick_task", "10", key: key)
    assert_response :conflict
    assert_equal "DOCUMENT_CONFLICT", error_code("pick_task")
    assert_equal "TK1", value_of("pick_task", "task_no")
    assert_equal key, key_of("pick_task")
    assert_equal before, table_snapshot
    assert_equal 1, count("warehouse_task WHERE task_type='PICK'")
    assert_invariants_clean
  end

  test "S3-07 a viewer is refused on all seven commands (403 DENIED) with audit rows on channel UI" do
    login_as "demo-operator"
    stock_ready!
    to_pick_task!
    do!("pick_execute", "50")
    outbound_page
    fields = { "order" => order_fields("10", "SO2"), "reserve" => reserve_fields("10", "RS-009"), "allocate" => allocate_fields("10", "AL-009"),
               "pick_task" => task_fields("10", "TK9"), "pick_execute" => pick_fields("10", "PK-009"), "check" => check_fields("10"),
               "ship" => ship_fields("10", "SH-009") }
    login_as "demo-viewer"
    outbound_page
    assert_response :ok
    before = table_snapshot.except("auth_audit")
    quantities_before = quantities
    denied = count("auth_audit WHERE kind='DENIED'")
    fields.each do |step, params|
      post "/ui/outbound/#{PATHS.fetch(step)}", params: params.merge(request_key: SecureRandom.uuid), headers: MODERN # a viewer is offered no form
      assert_response :forbidden, step
      assert_equal "DENIED", error_code(step), step
    end
    assert_equal denied + 7, count("auth_audit WHERE kind='DENIED'")
    assert_equal ["UI"] * 7, Wms::Sql.all("SELECT channel FROM auth_audit WHERE kind='DENIED' ORDER BY audit_id DESC LIMIT 7").map { |r| r[:channel] }
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal quantities_before, quantities
  end

  test "S3-08 without a login the screen and all seven commands go to the login" do
    get "/ui/outbound", headers: MODERN
    assert_redirected_to "/ui/login"
    PATHS.each_value do |path|
      post "/ui/outbound/#{path}", params: { request_key: "k" }, headers: MODERN
      assert_redirected_to "/ui/login", path
    end
    assert_equal 0, count("outbound_order")
  end

  test "S3-09 the same key and content again changes nothing (REPLAY_ALLOWED); the same key with other content is 409 REQUEST_CONFLICT" do
    login_as "demo-operator"
    stock_ready!
    key = new_key("order")
    post_step("order", "80", key: key)
    assert_response :see_other
    before = table_snapshot.except("auth_audit")
    post_step("order", "80", key: key)
    assert_response :see_other
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 1, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'")
    post_step("order", "70", key: key)
    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", error_code("order")
    assert_equal key, key_of("order")
    assert_equal before, table_snapshot.except("auth_audit")

    rkey = new_key("reserve")
    post_step("reserve", "80", key: rkey)
    assert_response :see_other
    before = table_snapshot.except("auth_audit")
    post_step("reserve", "80", key: rkey)
    assert_response :see_other
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 2, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'")
    post_step("reserve", "70", key: rkey)
    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", error_code("reserve")
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal [90, 0, 10, 90, 0, 0], quantities
  end

  test "S3-10 E1: server-owned keys and the failed quantity in the forms are not passed to the engine" do
    login_as "demo-operator"
    stock_ready!
    first_outbound_event = Wms::Sql.value("SELECT coalesce(max(event_id),0) FROM work_event").to_i
    order_key = new_key("order")
    post_step("order", "80", key: order_key, business_day: "2030-01-01", authorize: "1", approval: "1", effective_date: "2030-01-01")
    assert_response :see_other
    # Order registration and the check are document commands: their business day is stored in the command result, not in an event.
    order_result = JSON.parse(Wms::Sql.value("SELECT result_data FROM be_doc_request WHERE source_system='WMS' AND request_key=?", order_key))
    assert_equal ["OUTBOUND_REGISTER", "2026-12-15"], order_result.values_at("scenario", "business_day")
    follow_redirect!(headers: MODERN.dup)
    assert_equal 1, count("outbound_order")
    do!("reserve", "80")
    do!("allocate", "80")
    do!("pick_task", "80")
    post_step("pick_execute", "50", business_day: "2030-01-01", authorize: "1", approval: "1")
    assert_response :see_other
    follow_redirect!(headers: MODERN.dup)
    assert_select "#outbound_notice", /5\. 피킹 실행 완료/
    check_key = new_key("check")
    post_step("check", "45", key: check_key, fail_qty: "5", business_day: "2030-01-01", approver_id: "1")
    assert_response :see_other
    check_result = JSON.parse(Wms::Sql.value("SELECT result_data FROM be_doc_request WHERE source_system='WMS' AND request_key=?", check_key))
    assert_equal ["OUTBOUND_CHECK", "2026-12-15"], check_result.values_at("scenario", "business_day")
    assert_equal [5, 45], Wms::Sql.all("SELECT fail_qty, pass_qty FROM outbound_check").first.values_at(:fail_qty, :pass_qty).map(&:to_d)
    assert_equal [90, 80, 10, 40, 50, 0], quantities
    # R5: the business day the server used, read from the events these requests made (not from the reference table)
    assert_equal ["2026-12-15"], Wms::Sql.all("SELECT DISTINCT effective_date FROM work_event WHERE event_id > ?", first_outbound_event).map { |r| r[:effective_date].to_s }
    assert_equal "2026-12-15", Wms::Sql.value("SELECT business_day FROM be_period LIMIT 1").to_s
  end

  # MVP-FIX-02 R2 (F2-01): the destination typed into a pick task is the caller's input, so a wrong one is a business refusal (422).
  test "F2-01 a pick task whose destination is not a staging location is refused as 422 DESTINATION, nothing changes, input and key kept" do
    login_as "demo-operator"
    stock_ready!
    to_allocation!
    before = table_snapshot
    key = new_key("pick_task")
    post_step("pick_task", "80", key: key, to_location_id: "2") # location 2 is the storage location
    assert_response :unprocessable_entity
    assert_equal "DESTINATION", error_code("pick_task")
    assert_select "#outbound_pick_task_error", /출고 준비 위치/
    assert_equal "2", value_of("pick_task", "to_location_id")
    assert_equal key, key_of("pick_task")
    assert_equal before, table_snapshot
    assert_equal 0, count("warehouse_task WHERE task_type='PICK'")
  end

  # MVP-FIX-02 R2 (F2-02): picking reads the stored destination, so a mismatch there is bad data: 500 ENGINE_INVARIANT, a system fault.
  test "F2-02 a stored destination that no longer fits at pick execution answers 500 ENGINE_INVARIANT and is logged as a system fault" do
    login_as "demo-operator"
    stock_ready!
    to_pick_task!("80")
    ActiveRecord::Base.connection.execute("UPDATE warehouse_task_line SET to_location_id = 2 WHERE commitment_id IS NOT NULL")
    outbound_page
    faults = []
    rejections = []
    subs = { "wms.system_fault" => faults, "wms.business_rejection" => rejections }.map do |name, sink|
      ActiveSupport::Notifications.subscribe(name) { |_n, _s, _f, _i, payload| sink << payload }
    end
    before = table_snapshot.except("auth_audit")
    post_step("pick_execute", "50")
    assert_response :internal_server_error
    assert_equal "ENGINE_INVARIANT", error_code("pick_execute")
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 1, faults.size
    assert_equal "PICK_EXECUTE", faults.first[:action].to_s
    assert_empty rejections
  ensure
    (subs || []).each { |s| ActiveSupport::Notifications.unsubscribe(s) }
  end

  test "S3-11 the demo seed gives the three outbound roles to the operator and the manager, not to the viewer; the menu follows" do
    assert_equal %w[OUTBOUND_REGISTER STOCK_RESERVE STOCK_ALLOCATE STOCK_UNRESERVE STOCK_DEALLOCATE], Wms::Roles::MAP.fetch("OUTBOUND")
    assert_equal %w[PICK_TASK_CREATE PICK_EXECUTE PICK_SHORTAGE PICK_RETURN PICK_TASK_CANCEL], Wms::Roles::MAP.fetch("PICKER")
    assert_equal %w[OUTBOUND_CHECK SHIP_CONFIRM], Wms::Roles::MAP.fetch("SHIPPER")
    roles = Wms::Sql.all("SELECT u.subject, g.role_code FROM scope_grant g JOIN wms_user u ON u.user_id=g.user_id WHERE g.revoked_at IS NULL")
                    .group_by { |r| r[:subject] }.transform_values { |rows| rows.map { |r| r[:role_code] } }
    %w[OUTBOUND PICKER SHIPPER].each do |role|
      assert_includes roles["demo-operator"], role
      assert_includes roles["demo-manager"], role
      refute_includes roles["demo-viewer"], role
    end
    assert_equal %w[VIEWER], roles["demo-viewer"]
    assert_equal ["/ui/outbound"], Wms::MenuFinder.call(@users["demo-operator"], name: "출고").map { |s| s[:view_path] }
    assert_empty Wms::MenuFinder.call(@users["demo-viewer"], name: "출고")
  end

  test "S3-05b the engine reasons of the outbound path answer their exact status (R4)" do
    expected = { "ORDER_NO" => 400, "SPLIT" => 400 }
    %w[DESTINATION ORDER ORDER_LIMIT AVAILABLE FREE_QTY POOL NOT_STORAGE STAGE PICK_BASIS ASSIGNED_LIMIT TASK_LIMIT
       PICK_STAGE CLAIM_LIMIT IDENTITY NOT_PICKED CHECK_LIMIT PASS_SHORTAGE CHECK_DRIFT ORDER_CLOSED ORDER_REQUIRED PICKED_LIMIT SHIP_BASIS
       COUNT_REQUIRED SOURCE TASK_STATUS].each { |code| expected[code] = 422 }
    expected.each do |code, status|
      result = Wms::ErrorMapper.call(BusinessEngine::Error.new(code))
      assert_equal status, result.status, code
      assert_equal code, result.code
      assert Ui::OutboundController::MESSAGES.key?(code), "#{code} needs a screen message"
    end
  end
  # --- UI-DESIGN-01: 첫 화면 현황. 같은 흐름을 따라가며 단계별 남은 줄 수를 확인한다. ---
  STAGES = %w[in-arrival in-inspection in-receipt in-task in-execute out-reserve out-allocate out-pick_task out-pick_execute out-check out-ship].freeze

  def home = get("/ui", headers: MODERN)
  def stage_count(stage) = css_select("[data-stage='#{stage}']").first["data-lines"].to_i
  # 남은 줄이 있는 단계만 { 단계 => 건수 }.
  def open_stages = (home and STAGES.to_h { |s| [s, stage_count(s)] }.reject { |_s, n| n.zero? })
  def attention(kind) = css_select("[data-role=alerts] [data-alert='#{kind}']").size
  def menu_count(path) = css_select("#wms-menu a[href='#{path}'] .badge").first&.text.to_i
  def summary = %w[inbound outbound shipped alerts].map { |key| css_select("[data-kpi=#{key}] [data-role=value]").first.text }
  def recent = css_select("[data-role=recent] tbody tr").map { |tr| tr.css("td")[1..5].map { |td| td.text.strip } }
  def zones = css_select("[data-role=zones] tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip }.values_at(0, 2, 3, 4, 5) }

  test "HOME-01 the stage counts follow the work from the inbound plan to the shipment" do
    login_as "demo-operator"
    assert_equal({}, open_stages)
    assert_equal %w[0 0 0 0], summary
    s1("plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "100" })
    assert_equal({ "in-arrival" => 1 }, open_stages)
    get "/ui/inbound", headers: MODERN
    s1("arrival", { warehouse_id: "1", owner_id: "1", doc_no: "ARR-001", dock_location_id: "1", inbound_line_id: inbound_value("arrival", "inbound_line_id"),
                    actual_product_id: "1", lot_id: "", arrived_base_qty: "100" })
    assert_equal({ "in-inspection" => 1 }, open_stages)
    get "/ui/inbound", headers: MODERN
    s1("inspection", { warehouse_id: "1", owner_id: "1", arrival_line_id: inbound_value("inspection", "arrival_line_id"), portion_no: "1", pass_qty: "90", fail_qty: "10" })
    assert_equal({ "in-receipt" => 1 }, open_stages)
    get "/ui/inbound", headers: MODERN
    s1("receipt", { source_id: "RCPT-001", effective_date: inbound_value("receipt", "effective_date"), arrival_line_id: inbound_value("receipt", "arrival_line_id"),
                    inspection_id: inbound_value("receipt", "inspection_id"), confirmed_qty: "90" })
    assert_equal({ "in-task" => 1 }, open_stages)
    get "/ui/inbound", headers: MODERN
    s1("return", { warehouse_id: "1", owner_id: "1", arrival_line_id: inbound_value("custody_return", "arrival_line_id"), return_qty: "10" })
    step_06_to_08!
    assert_equal({}, open_stages)
    do!("order")
    assert_equal({ "out-reserve" => 1 }, open_stages)
    do!("reserve", "80")
    assert_equal({ "out-allocate" => 1 }, open_stages)
    do!("allocate", "80")
    assert_equal({ "out-pick_task" => 1 }, open_stages)
    do!("pick_task", "80")
    assert_equal({ "out-pick_execute" => 1 }, open_stages)
    do!("pick_execute", "80")
    assert_equal({ "out-check" => 1 }, open_stages)
    do!("check", "80")
    assert_equal({ "out-ship" => 1 }, open_stages)
    assert_equal %w[0 1 0 0], summary
    assert_equal 1, menu_count("/ui/outbound")
    assert_select "[data-stage='out-ship'][href='/ui/outbound?tab=ship']"
    assert_equal [%w[입고장 0 0 0 0], %w[보관 10 0 0 10], ["출고 준비", "80", "80", "0", "0"]], zones
    assert_equal [%w[검수 SO1 노트북 80 demo-operator], %w[피킹 SO1 노트북 80 demo-operator], %w[피킹지시 TK1 노트북 80 demo-operator], %w[할당 SO1 노트북 80 demo-operator],
                  %w[예약 SO1 노트북 80 demo-operator], ["출고 지시", "SO1", "노트북", "80", "demo-operator"], %w[적치 PA-002 노트북 30 demo-operator]], recent
    do!("ship", "80")
    assert_equal({}, open_stages)
    assert_equal %w[0 0 80 0], summary
    assert_equal %w[8건 7건], %w[in out].map { |side| css_select("[data-hours=#{side}] p").last.text }
    assert_equal 0, menu_count("/ui/outbound")
    assert_select "h1", 1
    assert_invariants_clean
  end

  test "HOME-02 a failed check waits for disposal and is neither to check again nor to ship" do
    login_as "demo-operator"
    stock_ready!
    to_pick_task!
    do!("pick_execute", "80")
    do!("check", "70", "10")
    assert_equal({ "out-ship" => 1 }, open_stages)
    assert_equal 1, attention("failed")
    assert_equal %w[0 1 0 1], summary
    assert_equal 1, menu_count("/ui/exceptions")
    assert_select "[data-role=alerts] [data-alert=failed]", /SO1 검수 불합격\s*노트북, 처분 대기/
  end

  test "HOME-03 without STOCK_READ only the menu is shown and no audit row is written" do
    login_as "demo-operator"
    stock_ready!
    Rails.configuration.x.wms.account_admins = [[Wms::DevLogin::ISSUER, Wms::Demo::ADMIN]]
    admin = Wms::Sql.value("SELECT user_id FROM wms_user WHERE subject=?", Wms::Demo::ADMIN).to_i
    Wms::UserAdmin.create_user!(admin, issuer: Wms::DevLogin::ISSUER, subject: "demo-nobody")
    login_as "demo-nobody"
    audits = count("auth_audit")
    home
    assert_response :ok
    assert_select "[data-role=status-denied]"
    assert_select "[data-stage], [data-alert], [data-role=site], #wms-menu .badge, table", 0
    assert_select "#wms-menu a[href='/ui/stock']"
    assert_equal audits, count("auth_audit")
  end


  test "HOME-04 an order beyond the available stock and a pick shortage are listed, and a viewer sees no other user's name" do
    login_as "demo-operator"
    stock_ready!
    do!("order", "120")
    home
    assert_equal 1, attention("short")
    assert_select "[data-role=alerts] [data-alert=short]", /SO1 가용 부족\s*노트북 120개 필요, 가용 90/
    assert_equal 0, menu_count("/ui/exceptions")
    login_as "demo-viewer"
    home
    assert_equal ["다른 사용자"], recent.map(&:last).uniq
    login_as "demo-manager" # AUDITOR
    home
    assert_equal ["demo-operator"], recent.map(&:last).uniq
  end

  test "HOME-05 the search finds screens, documents and stock of the pair, and only screens without STOCK_READ" do
    login_as "demo-operator"
    stock_ready!
    do!("order")
    rows = ->(q) { get("/ui/search", params: { q: q }, headers: MODERN); css_select("a").map { |a| [a["href"], a.text.squish] } }
    assert_equal ["/ui/inbound", "반입"], rows.("").first
    assert_equal [["/ui/outbound", "SO1 노트북"]], rows.("so1")
    assert_equal [["/ui/inbound", "PO-001 노트북"]], rows.("PO-0")
    assert_includes rows.("노트북"), ["/ui/stock?line=#{Wms::Sql.value("SELECT slice_id FROM stock_slice WHERE location_id=2")}&owner_id=1&warehouse_id=1", "위치 2 노트북, 보유 90"]
    assert_empty rows.("%")
    assert_empty rows.("<script>")
    Rails.configuration.x.wms.account_admins = [[Wms::DevLogin::ISSUER, Wms::Demo::ADMIN]]
    admin = Wms::Sql.value("SELECT user_id FROM wms_user WHERE subject=?", Wms::Demo::ADMIN).to_i
    Wms::UserAdmin.create_user!(admin, issuer: Wms::DevLogin::ISSUER, subject: "demo-nobody")
    login_as "demo-nobody"
    assert_empty rows.("so1")
    assert_equal [["/ui/stock", "재고·가용량"]], rows.("가용")
  end

end

# UI-DESIGN-03: the list and the detail panel of the outbound screen.
class Ui::OutboundBoardTest < Ui::OutboundScreenTest
  def self.runnable_methods = public_instance_methods(false).map(&:to_s).grep(/\Atest_/)

  def tab_counts
    get "/ui/outbound", headers: MODERN
    css_select("a[data-tab]").to_h { |a| [a["data-tab"], a.css("span").text.to_i] }.reject { |_tab, n| n.zero? }
  end

  def line = Wms::Sql.value("SELECT max(outbound_line_id) FROM outbound_line").to_s

  test "BOARD-04 the line moves through the step tabs, a failed check is shown, and the history lists its events" do
    login_as "demo-operator"
    stock_ready!
    do!("order")
    assert_equal({ "all" => 1, "reserve" => 1 }, tab_counts)
    do!("reserve", "80")
    do!("allocate", "80")
    do!("pick_task", "80")
    assert_equal({ "all" => 1, "pick_execute" => 1 }, tab_counts)
    do!("pick_execute", "80")
    do!("check", "70", "10")
    assert_equal({ "all" => 1, "ship" => 1 }, tab_counts)
    open_form("ship")
    assert_equal "70", value_of("ship", "ship_qty")
    assert_select "#outbound_panel", /불합격 10 · 예외 처리 화면에서 처분합니다/
    assert_select "#outbound_panel a[href='/ui/exceptions?tab=fail']"
    assert_select "#outbound_panel a[href='/ui/exceptions?line=o#{line}&tab=undo']", text: "되돌리기·취소"
    do!("ship", "70")
    get "/ui/outbound", headers: MODERN
    assert_select "#outbound_status_title ~ * tbody tr td", text: "불합격 처분 대기"
    get "/ui/outbound?line=#{line}&view=log", headers: MODERN
    assert_equal ["출고 확정 70", "피킹 80", "할당 80", "예약 80"], css_select("#outbound_panel ol li").map { |li| li.text.squish[/\A\D+\d+/] }
    get "/ui/outbound?line=#{line}&view=stock", headers: MODERN
    assert_select "#outbound_panel tbody tr", /보관 2/
    assert_invariants_clean
  end

  test "BOARD-05 an order beyond the stock opens with the reserve form, and a line of another owner opens no panel" do
    login_as "demo-operator"
    stock_ready!
    do!("order", "120")
    assert_select "#outbound_reserve_reserve_qty[value='120']"
    assert_select "#outbound_panel", /상품 가용90/
    db = SQLite3::Database.new(ActiveRecord::Base.connection_db_config.database)
    db.execute("PRAGMA foreign_keys=OFF")
    db.execute("UPDATE outbound_line SET owner_id=2")
    db.close
    [line, "999999", "x"].each do |id|
      get "/ui/outbound?line=#{id}", headers: MODERN
      assert_response :ok
      assert_select "#outbound_panel", 0
      assert_select "#outbound_status_title ~ * tbody tr", 0
    end
  end

  test "BOARD-09 the search conditions of the outbound list filter by order, ship-to and product" do
    login_as "demo-operator"
    stock_ready!
    do!("order")
    count = ->(query) { get("/ui/outbound#{query}", headers: MODERN) && css_select("tbody th a[data-line]").size }

    assert_equal 1, count.("")
    order = Wms::Sql.value("SELECT ext_order_no FROM outbound_order")
    party = Wms::Sql.value("SELECT d.name FROM outbound_order o JOIN party d ON d.party_id=o.ship_to_party_id")
    assert_equal 1, count.("?#{{ doc: order.downcase, party: party, product: "NB" }.to_query}")
    assert_equal 0, count.("?doc=no-such-order")
    assert_equal 0, count.("?party=no-such-party")
    assert_equal 0, count.("?product=no-such-product")
    assert_select "#outbound_status_title ~ *", /조건에 맞는 자료가 없습니다/
    assert_select "#outbound_search a[href='/ui/outbound']", "초기화"
  end
end
