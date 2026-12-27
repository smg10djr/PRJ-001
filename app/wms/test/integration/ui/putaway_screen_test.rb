require "test_helper"

# MVP-S2 (ADR-DEV-024): the putaway screen, EX-007 STEP 06~08, after STEP 01~05 through the S1 forms
# (plan 100 -> arrival 100 -> inspection 90/10 -> receipt 90 -> return 10). Expected values are written by hand.
# Quantities: [receiving location, storage location, available in storage, completed on the task line].
class Ui::PutawayScreenTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase

  MODERN = { "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36" }.freeze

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
  def key_of(step) = css_select("##{step}_request_key").first["value"]
  def value_of(step, field) = form_value(step, field)
  def error_code(step) = css_select("##{step}_error .badge").first&.text
  # The forms are in the panel of the plan line: open the step's page.
  def putaway_page(step = "task") = get(putaway_form_path(step), headers: MODERN)

  def location_qty(type, column = "on_hand_qty")
    Wms::Sql.value("SELECT coalesce(sum(s.#{column}),0) FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE l.location_type=?", type).to_d
  end

  def available_in_storage = Wms::Sql.value("SELECT coalesce(sum(s.on_hand_qty-s.allocated_qty),0) FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE l.location_type='STORAGE' AND s.stock_status='AVAILABLE'").to_d
  def completed = Wms::Sql.value("SELECT coalesce(sum(completed_qty),0) FROM warehouse_task_line").to_d
  def quantities = [location_qty("RECEIVING"), location_qty("STORAGE"), available_in_storage, completed]

  # --- S1 forms (STEP 01~05), same input as the S1 test ---
  def s1(step, fields)
    form = step == "return" ? "custody_return" : step
    get inbound_form_path(form), headers: MODERN
    post "/ui/inbound/#{step}", params: fields.merge(request_key: css_select("#inbound_#{form}_request_key").first["value"]), headers: MODERN
    assert_response :see_other, css_select("[role=alert]").map(&:text).join(" ").squish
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

  def task_fields(qty, extra = {})
    { warehouse_id: "1", owner_id: "1", task_no: "TP1", assigned_user_id: value_of("putaway_task", "assigned_user_id"),
      receipt_line_id: value_of("putaway_task", "receipt_line_id"), from_slice_id: value_of("putaway_task", "from_slice_id"),
      to_location_id: "2", request_qty: qty }.merge(extra)
  end

  def execute_fields(qty, source = "PA-001")
    { source_id: source, effective_date: value_of("putaway_execute", "effective_date"), task_line_id: value_of("putaway_execute", "task_line_id"), move_qty: qty }
  end

  def post_task(fields, key: nil)
    putaway_page
    post "/ui/putaway/task", params: fields.merge(request_key: key || key_of("putaway_task")), headers: MODERN
  end

  def post_execute(fields, key: nil)
    putaway_page("execute")
    post "/ui/putaway/execute", params: fields.merge(request_key: key || key_of("putaway_execute")), headers: MODERN
  end

  def create_task!(qty = "90", task_no = "TP1")
    putaway_page
    post_task(task_fields(qty, task_no: task_no))
    assert_response :see_other, css_select("[role=alert]").map(&:text).join(" ").squish
    follow_redirect!(headers: MODERN.dup)
  end

  def execute!(qty, source)
    putaway_page("execute")
    post_execute(execute_fields(qty, source))
    assert_response :see_other, css_select("[role=alert]").map(&:text).join(" ").squish
    follow_redirect!(headers: MODERN.dup)
  end

  test "S2-01 a task for 90 changes no stock: one task, no new ledger row; the form is prefilled" do
    login_as "demo-operator"
    step_01_to_05!
    putaway_page
    assert_response :ok
    assert_select "nav a[href='/ui/putaway']"
    assert_equal @users["demo-operator"].to_s, value_of("putaway_task", "assigned_user_id")
    assert_equal "90", value_of("putaway_task", "request_qty")
    assert_equal [90, 0, 0, 0], [location_qty("RECEIVING"), location_qty("STORAGE"), available_in_storage, completed]
    ledger = count("stock_ledger")
    post_task(task_fields("90"))
    assert_response :see_other
    follow_redirect!(headers: MODERN.dup)
    assert_select "#putaway_notice", /1\. 적치지시 만들기 완료 · .*지시 줄 번호 \d+/
    assert_equal 1, count("warehouse_task")
    assert_equal 1, count("warehouse_task_line")
    assert_equal ledger, count("stock_ledger")
    assert_equal [90, 0, 0, 0], quantities
    assert_equal @users["demo-operator"], Wms::Sql.value("SELECT assigned_user_id FROM warehouse_task").to_i
    # Fully ordered, so the panel of the line now opens the execute form on the new task line.
    assert_equal Wms::Sql.value("SELECT task_line_id FROM warehouse_task_line").to_s, value_of("putaway_execute", "task_line_id")
    assert_invariants_clean
  end

  test "S2-02 and S2-03 split putaway 60 then 30 moves 90 to storage and finishes the task" do
    login_as "demo-operator"
    step_01_to_05!
    create_task!
    execute!("60", "PA-001")
    assert_select "#putaway_notice", /2\. 적치 실행 완료 · \S+ · 적치 수량 \d+/
    assert_equal [30, 60, 60, 60], quantities
    assert_equal "IN_PROGRESS", Wms::Sql.value("SELECT status FROM warehouse_task_line")
    assert_invariants_clean
    execute!("30", "PA-002")
    assert_equal [0, 90, 90, 90], quantities
    assert_equal %w[DONE DONE], [Wms::Sql.value("SELECT status FROM warehouse_task_line"), Wms::Sql.value("SELECT status FROM warehouse_task")]
    assert_select "#putaway_panel li[data-step=execute].step-primary"
    assert_select "#putaway_panel form", 0
    assert_invariants_clean
  end

  test "S2-04 over the received quantity (RECEIPT_LIMIT) and over the task quantity (TASK_LIMIT) are refused, input and key kept" do
    login_as "demo-operator"
    step_01_to_05!
    putaway_page
    before = table_snapshot
    key = key_of("putaway_task")
    post_task(task_fields("91"), key: key)
    assert_response :unprocessable_entity
    assert_equal "RECEIPT_LIMIT", error_code("putaway_task")
    assert_select "#putaway_task_error", /반입 확정 수량/
    assert_equal "91", value_of("putaway_task", "request_qty")
    assert_equal key, key_of("putaway_task")
    assert_equal before, table_snapshot, "a refused task changes no row"
    assert_equal 0, count("warehouse_task")
    assert_equal 0, count("warehouse_task_line")

    create_task!("90")
    putaway_page("execute")
    before = table_snapshot
    key = key_of("putaway_execute")
    post_execute(execute_fields("91"), key: key)
    assert_response :unprocessable_entity
    assert_equal "TASK_LIMIT", error_code("putaway_execute")
    assert_equal "91", value_of("putaway_execute", "move_qty")
    assert_equal key, key_of("putaway_execute")
    assert_equal before, table_snapshot
    assert_equal [90, 0, 0, 0], quantities
  end

  test "S2-10 the same task number with a new request key is refused as DOCUMENT_CONFLICT (409), nothing changes, input and key kept" do
    login_as "demo-operator"
    step_01_to_05!
    create_task!("10")
    putaway_page
    before = table_snapshot
    key = key_of("putaway_task")
    post_task(task_fields("10"), key: key)
    assert_response :conflict
    assert_equal "DOCUMENT_CONFLICT", error_code("putaway_task")
    assert_select "#putaway_task_error", /같은 문서 번호/
    assert_equal "TP1", value_of("putaway_task", "task_no")
    assert_equal key, key_of("putaway_task")
    assert_equal before, table_snapshot
    assert_equal 1, count("warehouse_task")
    assert_invariants_clean
  end

  test "S2-05 a viewer is refused on both commands (403 DENIED) with audit rows on channel UI" do
    login_as "demo-operator"
    step_01_to_05!
    create_task!
    line_id = Wms::Sql.value("SELECT task_line_id FROM warehouse_task_line").to_s
    login_as "demo-viewer"
    putaway_page
    assert_response :ok
    before = business_counts
    denied = count("auth_audit WHERE kind='DENIED'")
    assert_select "#putaway_panel form", 0 # the viewer is offered no form, so the commands are posted directly
    post "/ui/putaway/task", params: { request_key: SecureRandom.uuid, warehouse_id: "1", owner_id: "1", task_no: "TP2", assigned_user_id: "1",
                                       receipt_line_id: "1", from_slice_id: "1", to_location_id: "2", request_qty: "10" }, headers: MODERN
    assert_response :forbidden
    assert_equal "DENIED", error_code("putaway_task")
    post "/ui/putaway/execute", params: { request_key: SecureRandom.uuid, source_id: "PA-009", effective_date: WmsTestDatabase::BUSINESS_DAY, task_line_id: line_id, move_qty: "10" }, headers: MODERN
    assert_response :forbidden
    assert_equal "DENIED", error_code("putaway_execute")
    assert_equal denied + 2, count("auth_audit WHERE kind='DENIED'")
    assert_equal %w[UI UI], Wms::Sql.all("SELECT channel FROM auth_audit WHERE kind='DENIED' ORDER BY audit_id DESC LIMIT 2").map { |r| r[:channel] }
    assert_equal before, business_counts
    assert_equal 1, count("warehouse_task")
    assert_equal [90, 0, 0, 0], quantities
  end

  test "S2-06 without a login the screen and both commands go to the login" do
    get "/ui/putaway", headers: MODERN
    assert_redirected_to "/ui/login"
    post "/ui/putaway/task", params: { request_key: "k" }, headers: MODERN
    assert_redirected_to "/ui/login"
    post "/ui/putaway/execute", params: { request_key: "k" }, headers: MODERN
    assert_redirected_to "/ui/login"
    assert_equal 0, count("warehouse_task")
  end

  test "S2-07 the same key and content again changes nothing (REPLAY_ALLOWED); the same key with other content is 409 REQUEST_CONFLICT" do
    login_as "demo-operator"
    step_01_to_05!
    putaway_page
    key = key_of("putaway_task")
    fields = task_fields("90")
    post_task(fields, key: key)
    assert_response :see_other
    before = table_snapshot.except("auth_audit")
    post_task(fields, key: key)
    assert_response :see_other
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 1, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'")
    post_task(fields.merge(request_qty: "80"), key: key)
    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", error_code("putaway_task")
    assert_equal key, key_of("putaway_task")
    assert_equal before, table_snapshot.except("auth_audit")

    putaway_page("execute")
    ekey = key_of("putaway_execute")
    efields = execute_fields("60")
    post_execute(efields, key: ekey)
    assert_response :see_other
    before = table_snapshot.except("auth_audit")
    post_execute(efields, key: ekey)
    assert_response :see_other
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 2, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'")
    post_execute(efields.merge(move_qty: "50"), key: ekey)
    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", error_code("putaway_execute")
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal [30, 60, 60, 60], quantities
  end

  test "S2-08 E1: server-owned keys in the forms are not passed to the engine" do
    login_as "demo-operator"
    step_01_to_05!
    putaway_page
    post_task(task_fields("90", business_day: "2030-01-01", authorize: "1", approval: "1", effective_date: "2030-01-01"))
    assert_response :see_other
    follow_redirect!(headers: MODERN.dup)
    assert_equal 1, count("warehouse_task")
    assert_select "#putaway_notice", /업무일 2026-12-15/ # R5: the server's business day, taken from this request's answer
    last_event = Wms::Sql.value("SELECT coalesce(max(event_id),0) FROM work_event").to_i
    post_execute(execute_fields("60").merge(business_day: "2030-01-01", authorize: "1", approval: "1"))
    assert_response :see_other
    follow_redirect!(headers: MODERN.dup)
    assert_select "#putaway_notice", /2\. 적치 실행 완료/
    assert_equal [30, 60, 60, 60], quantities
    assert_equal ["2026-12-15"], Wms::Sql.all("SELECT DISTINCT effective_date FROM work_event WHERE event_id > ?", last_event).map { |r| r[:effective_date].to_s } # R5: the event this request made
    assert_equal "2026-12-15", Wms::Sql.value("SELECT business_day FROM be_period LIMIT 1").to_s
  end

  # MVP-FIX-02 R2 (F2-01): the destination typed into a task is the caller's input, so a wrong one is a business refusal (422).
  test "F2-01 a task whose destination is not a storage location is refused as 422 DESTINATION, nothing changes, input and key kept" do
    login_as "demo-operator"
    step_01_to_05!
    putaway_page
    before = table_snapshot
    key = key_of("putaway_task")
    post_task(task_fields("90", to_location_id: "1"), key: key) # location 1 is the receiving dock
    assert_response :unprocessable_entity
    assert_equal "DESTINATION", error_code("putaway_task")
    assert_select "#putaway_task_error", /도착 위치는 저장 위치/
    assert_equal "1", value_of("putaway_task", "to_location_id")
    assert_equal key, key_of("putaway_task")
    assert_equal before, table_snapshot
    assert_equal 0, count("warehouse_task")
  end

  # MVP-FIX-02 R2 (F2-02): executing reads the stored destination, so a mismatch there is bad data: 500 ENGINE_INVARIANT, a system fault, not a refusal.
  test "F2-02 a stored destination that no longer fits at putaway execution answers 500 ENGINE_INVARIANT and is logged as a system fault" do
    login_as "demo-operator"
    step_01_to_05!
    create_task!("90")
    ActiveRecord::Base.connection.execute("UPDATE warehouse_task_line SET to_location_id = 1") # the stored destination becomes the receiving dock
    putaway_page("execute")
    faults = []
    rejections = []
    subs = { "wms.system_fault" => faults, "wms.business_rejection" => rejections }.map do |name, sink|
      ActiveSupport::Notifications.subscribe(name) { |_n, _s, _f, _i, payload| sink << payload }
    end
    before = table_snapshot.except("auth_audit")
    post_execute(execute_fields("60"))
    assert_response :internal_server_error
    assert_equal "ENGINE_INVARIANT", error_code("putaway_execute")
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 1, faults.size
    assert_equal "PUTAWAY_EXECUTE", faults.first[:action].to_s
    assert_empty rejections
  ensure
    (subs || []).each { |s| ActiveSupport::Notifications.unsubscribe(s) }
  end

  test "S2-09 the demo seed gives PUTAWAY to the operator and the manager, not to the viewer; the menu follows" do
    assert_equal %w[PUTAWAY_TASK_CREATE PUTAWAY_EXECUTE], Wms::Roles::MAP.fetch("PUTAWAY")
    roles = Wms::Sql.all("SELECT u.subject, g.role_code FROM scope_grant g JOIN wms_user u ON u.user_id=g.user_id WHERE g.revoked_at IS NULL")
                    .group_by { |r| r[:subject] }.transform_values { |rows| rows.map { |r| r[:role_code] } }
    assert_includes roles["demo-operator"], "PUTAWAY"
    assert_includes roles["demo-manager"], "PUTAWAY"
    refute_includes roles["demo-viewer"], "PUTAWAY"
    assert_equal %w[VIEWER], roles["demo-viewer"]
    assert_equal ["/ui/putaway"], Wms::MenuFinder.call(@users["demo-operator"], name: "적치").map { |s| s[:view_path] }
    assert_empty Wms::MenuFinder.call(@users["demo-viewer"], name: "적치")
  end

  test "BOARD-06 the list has the confirmed plan lines only, with tabs; a line opens its panel; the inbound panel links to it" do
    login_as "demo-operator"
    putaway_page
    assert_select "#putaway_new", 0
    assert_select "#putaway_status_title ~ *", /반입 확정된 줄이 없습니다/
    step_01_to_05!
    line = Wms::Sql.value("SELECT max(inbound_line_id) FROM inbound_line")
    s1("plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-WAIT", product_id: "1", plan_base_qty: "5" })

    get "/ui/putaway?new=1", headers: MODERN
    assert_response :ok
    assert_select "tbody th a[data-line]", 1 # PO-WAIT has no confirmed quantity
    assert_select "tbody th a[data-line='#{line}']", "PO-001"
    assert_select "tbody td", "적치지시 대기"
    assert_select "a[data-tab=task] span", "1"
    assert_select "a[data-tab=done] span", "0"
    assert_select "#putaway_panel", 0

    get "/ui/putaway?line=#{line}", headers: MODERN
    assert_select "#putaway_panel #putaway_task_request_qty[value='90']"
    assert_select "#putaway_panel #putaway_execute_move_qty", 0
    get "/ui/inbound?line=#{line}", headers: MODERN
    assert_select "#inbound_panel a[href=?]", "/ui/putaway?line=#{line}", text: "적치 화면"
  end

  test "BOARD-07 a split task offers both steps; the finished line moves to the done tab" do
    login_as "demo-operator"
    step_01_to_05!
    create_task!("60")
    line = Wms::Sql.value("SELECT max(inbound_line_id) FROM inbound_line")
    get "/ui/putaway?line=#{line}&act=execute", headers: MODERN
    assert_equal "60", value_of("putaway_execute", "move_qty")
    assert_select "#putaway_panel li[data-step=task] a", "적치지시"
    execute!("60", "PA-001")
    create_task!("30", "TP2")
    execute!("30", "PA-002")
    get "/ui/putaway?tab=done", headers: MODERN
    assert_select "tbody th a[data-line='#{line}']"
    assert_select "tbody td", "완료"
    get "/ui/putaway?tab=task", headers: MODERN
    assert_select "tbody th a[data-line]", 0
  end

  test "BOARD-08 the search conditions of the inbound and putaway lists filter in the database and stay on the links" do
    login_as "demo-operator"
    step_01_to_05!
    s1("plan", { warehouse_id: "1", owner_id: "1", doc_no: "XX_9", product_id: "1", plan_base_qty: "5" })
    docs = ->(path) { get(path, headers: MODERN) && css_select("tbody th a[data-line]").map(&:text) }

    assert_equal ["XX_9", "PO-001"], docs.("/ui/inbound")
    assert_equal ["PO-001"], docs.("/ui/inbound?doc=po-0"), "part of the text, any case"
    assert_equal ["XX_9"], docs.("/ui/inbound?doc=_9"), "_ is a plain character"
    assert_empty docs.("/ui/inbound?doc=%25"), "% is a plain character"
    assert_empty docs.("/ui/inbound?doc=P_-001")
    assert_select "#inbound_status_title ~ *", /조건에 맞는 자료가 없습니다/
    assert_empty docs.("/ui/inbound?party=2")
    assert_empty docs.("/ui/inbound?kind=TRANSFER")
    assert_equal 2, docs.("/ui/inbound?kind=nonsense").size, "a value outside the list is ignored"
    assert_equal 2, docs.("/ui/inbound?product=1").size
    assert_select "#inbound_search_product[value='노트북 (NB01)']"
    assert_select "#inbound_search_product_value[name=product][value='1']"
    assert_select "a[aria-label='상품 노트북 (NB01) 조건 빼기'][href='/ui/inbound']"
    assert_equal 2, docs.("/ui/inbound?product=NB").size, "only a chosen number is a condition"
    assert_select "a[data-tab=all] span", "2"

    # UI-DESIGN-11: the search box looks in the document, the party and the product; the other conditions still apply.
    assert_equal ["PO-001"], docs.("/ui/inbound?q=po-0")
    assert_equal 2, docs.("/ui/inbound?q=nb01").size
    assert_equal 2, docs.("/ui/inbound?q=#{CGI.escape('노트')}").size
    assert_empty docs.("/ui/inbound?q=%25")
    assert_equal ["PO-001"], docs.("/ui/inbound?q=nb01&doc=PO")
    assert_select "#inbound_search_q[value=nb01]"
    assert_select "a[aria-label='예정 문서 PO 조건 빼기'][href='/ui/inbound?q=nb01']"
    assert_equal ["PO-001"], docs.("/ui/putaway?q=po")
    %w[outbound holds exceptions].each do |name|
      get "/ui/#{name}?q=nb01", headers: MODERN
      assert_response :ok
      assert_select "##{name}_search_q[value=nb01]"
    end
    assert_equal ["PO-001"], docs.("/ui/putaway?doc=PO")
    assert_select "tbody th a[href*='doc=PO']"
    assert_empty docs.("/ui/putaway?product=2")

    line = Wms::Sql.value("SELECT min(inbound_line_id) FROM inbound_line")
    get "/ui/putaway?doc=PO&line=#{line}&act=task", headers: MODERN
    assert_select "#putaway_task[action=?], #putaway_task form[action=?]", "/ui/putaway/task?doc=PO", "/ui/putaway/task?doc=PO"
    post "/ui/putaway/task?doc=PO", params: task_fields("90").merge(request_key: key_of("putaway_task")), headers: MODERN
    assert_redirected_to "/ui/putaway?doc=PO&line=#{line}"
  end
end
