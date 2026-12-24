require "test_helper"

# MVP-S1 (ADR-DEV-024 M2): the inbound command screen. EX-007 STEP 01~05 through the browser forms
# (plan 100 -> arrival 100 -> inspection 90/10 -> receipt 90 -> return 10). Expected values are written by hand.
class Ui::InboundScreenTest < ActionDispatch::IntegrationTest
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

  def page = get("/ui/inbound", headers: MODERN)
  def key_of(step) = css_select("##{step}_request_key").first["value"]
  def value_of(step, field) = css_select("##{step}_#{field}").first["value"]
  def error_code(step) = css_select("##{step}_error .badge").first&.text
  def on_hand = Wms::Sql.value("SELECT coalesce(sum(on_hand_qty),0) FROM stock_slice WHERE warehouse_id=1 AND owner_id=1").to_d
  def count(table) = Wms::Sql.value("SELECT count(*) FROM #{table}").to_i

  def submit(step, path, fields, key: nil)
    page if key.nil?
    key ||= key_of("inbound_#{step}")
    post "/ui/inbound/#{path}", params: fields.merge(request_key: key), headers: MODERN
    key
  end

  def succeed(step, path, fields)
    key = submit(step, path, fields)
    assert_response :see_other, "#{step}: #{css_select("[role=alert]").map(&:text).join(" ").squish}"
    follow_redirect!(headers: MODERN.dup)
    assert_response :ok
    key
  end

  def plan! = succeed("plan", "plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "100" })

  def through_inspection!
    plan!
    succeed("arrival", "arrival", { warehouse_id: "1", owner_id: "1", doc_no: "ARR-001", dock_location_id: "1",
                                    inbound_line_id: value_of("inbound_arrival", "inbound_line_id"), actual_product_id: "1",
                                    lot_id: "", arrived_base_qty: "100" })
    succeed("inspection", "inspection", { warehouse_id: "1", owner_id: "1", arrival_line_id: value_of("inbound_inspection", "arrival_line_id"),
                                          portion_no: "1", pass_qty: "90", fail_qty: "10" })
  end

  def receipt_fields(qty)
    { source_id: "RCPT-001", effective_date: value_of("inbound_receipt", "effective_date"),
      arrival_line_id: value_of("inbound_receipt", "arrival_line_id"), inspection_id: value_of("inbound_receipt", "inspection_id"),
      confirmed_qty: qty }
  end

  test "S1-01 the screen shows seven forms, each with its own request key and the business day" do
    login_as "demo-operator"
    page
    assert_response :ok
    keys = %w[plan arrival inspection receipt custody_return transfer_plan revise].map { |s| key_of("inbound_#{s}") }
    assert_equal 7, keys.uniq.size
    assert_select "form[method=post]", 8 # seven commands and the logout
    assert_select "#inbound_receipt_effective_date[value=?]", WmsTestDatabase::BUSINESS_DAY
    assert_select "nav a[href='/ui/inbound']"
  end

  test "S1-02 EX-007 STEP 01~05 through the forms: on hand 90, ids carried to the next forms, invariants clean" do
    login_as "demo-operator"
    through_inspection!
    assert_equal 0, on_hand, "arrival and inspection do not add confirmed stock"
    refute_empty value_of("inbound_receipt", "inspection_id")
    assert_equal value_of("inbound_inspection", "arrival_line_id"), value_of("inbound_custody_return", "arrival_line_id")

    succeed("receipt", "receipt", receipt_fields("90"))
    assert_equal 90, on_hand
    assert_select "#inbound_notice", /4\. 반입확정 완료 · .*반입 번호 \d+/

    succeed("custody_return", "return", { warehouse_id: "1", owner_id: "1",
                                         arrival_line_id: value_of("inbound_custody_return", "arrival_line_id"), return_qty: "10" })
    assert_equal 90, on_hand
    assert_select "#inbound_notice", /5\. 미인수 반송 완료/
    assert_equal 1, count("receipt")
    assert_invariants_clean
  end

  test "S1-03 sending the same form again (same key, same content) changes nothing" do
    login_as "demo-operator"
    page
    key = key_of("inbound_plan")
    fields = { warehouse_id: "1", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "100" }
    submit("plan", "plan", fields, key: key)
    assert_response :see_other
    before = table_snapshot.except("auth_audit")
    submit("plan", "plan", fields, key: key)
    assert_response :see_other
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 1, count("auth_audit WHERE kind='REPLAY_ALLOWED' AND channel='UI'"), "E6: the replay is audited"
  end

  test "S1-04 the same key with other content is refused as REQUEST_CONFLICT and the key is kept" do
    login_as "demo-operator"
    page
    key = key_of("inbound_plan")
    submit("plan", "plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "100" }, key: key)
    before = table_snapshot
    submit("plan", "plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "99" }, key: key)
    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", error_code("inbound_plan")
    assert_equal key, key_of("inbound_plan")
    assert_equal before, table_snapshot
  end

  test "S1-05 confirming more than passed is refused (PASS_LIMIT), nothing changes, posted values stay" do
    login_as "demo-operator"
    through_inspection!
    fields = receipt_fields("91")
    before = table_snapshot
    key = submit("receipt", "receipt", fields, key: key_of("inbound_receipt"))
    assert_response :unprocessable_entity
    assert_equal "PASS_LIMIT", error_code("inbound_receipt")
    assert_select "#inbound_receipt_error", /합격 수량/
    assert_equal "91", value_of("inbound_receipt", "confirmed_qty")
    assert_equal key, key_of("inbound_receipt")
    assert_equal before, table_snapshot
    assert_equal 0, on_hand
  end

  # The result of a command, from where the engine keeps it (document commands: be_doc_request, others: command_receipt).
  def stored_result(request_key)
    json = %w[be_doc_request command_receipt].filter_map { |t| Wms::Sql.value("SELECT result_data FROM #{t} WHERE request_key=?", request_key) }.first
    flunk "no stored result for #{request_key}" unless json
    JSON.parse(json)
  end

  test "U-01 the receipt screen stores the same result shape as the API (lines form), on hand 90, one ledger row" do
    login_as "demo-operator"
    through_inspection!
    key = succeed("receipt", "receipt", receipt_fields("90"))
    stored = stored_result(key)
    # Hand-written from the API result of RECEIPT_CONFIRM (receipts_test T01): top level and one element of lines.
    assert_equal %w[lines receipt_id scenario version], stored.keys.sort
    assert_equal "RECEIPT_CONFIRM", stored["scenario"]
    assert_equal 1, stored["lines"].size
    assert_equal %w[event_id line_no receipt_line_id], stored["lines"].first.keys.sort
    assert_equal 1, stored["lines"].first["line_no"]
    assert_equal [90, 1], [on_hand, count("stock_ledger")]
    assert_equal 1, count("receipt")
    assert_invariants_clean
  end

  test "U-03 the same key with another confirmed quantity from the screen is 409 REQUEST_CONFLICT, nothing changes, input and key kept" do
    login_as "demo-operator"
    through_inspection!
    page
    key = key_of("inbound_receipt")
    first, other = receipt_fields("90"), receipt_fields("80")
    submit("receipt", "receipt", first, key: key)
    assert_response :see_other
    before = table_snapshot.except("auth_audit")
    submit("receipt", "receipt", other, key: key)
    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", error_code("inbound_receipt")
    other.each { |field, value| assert_equal value.to_s, value_of("inbound_receipt", field), "submitted #{field} is kept in the failed form" }
    assert_equal key, key_of("inbound_receipt")
    assert_equal [90, 1], [on_hand, count("stock_ledger")]
    assert_equal before, table_snapshot.except("auth_audit")
    assert_invariants_clean
  end

  test "U-05 a receipt for an arrival line that exists but a missing inspection number is refused 422 BASIS, nothing changes, input and key kept" do
    login_as "demo-operator"
    through_inspection!
    page
    key = key_of("inbound_receipt")
    fields = receipt_fields("90").merge(inspection_id: "999999")
    before = table_snapshot
    submit("receipt", "receipt", fields, key: key)
    assert_response :unprocessable_entity
    assert_equal "BASIS", error_code("inbound_receipt")
    assert_select "#inbound_receipt_error", /#{Regexp.escape(Ui::InboundController::MESSAGES.fetch("BASIS"))}/
    fields.each { |field, value| assert_equal value.to_s, value_of("inbound_receipt", field), "submitted #{field} is kept in the failed form" }
    assert_equal key, key_of("inbound_receipt")
    assert_equal before, table_snapshot
    assert_equal [0, 0, 0], [on_hand, count("receipt"), count("stock_ledger")]
    assert_invariants_clean
  end

  test "S1-06 a viewer is refused (403 DENIED) with one DENIED audit row on channel UI, no document" do
    login_as "demo-viewer"
    page
    assert_select "form button[type=submit].btn-primary[disabled]", 7 # no grant: every command button is off
    login_as "demo-operator"
    page
    assert_select "form button[type=submit].btn-primary[disabled]", 0
    login_as "demo-viewer"
    page
    denied_before = count("auth_audit WHERE kind='DENIED'")
    submit("plan", "plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "100" },
           key: key_of("inbound_plan"))
    assert_response :forbidden
    assert_equal "DENIED", error_code("inbound_plan")
    assert_equal 0, count("inbound_order")
    assert_equal denied_before + 1, count("auth_audit WHERE kind='DENIED'")
    assert_equal "UI", Wms::Sql.value("SELECT channel FROM auth_audit WHERE kind='DENIED' ORDER BY audit_id DESC LIMIT 1")
  end

  test "S1-07 E1: server-owned keys in the form are not passed to the engine" do
    login_as "demo-operator"
    page
    submit("plan", "plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "100",
                             business_day: "2030-01-01", authorize: "1", approval: "1" }, key: key_of("inbound_plan"))
    assert_response :see_other
    follow_redirect!(headers: MODERN.dup)
    assert_select "#inbound_notice", /업무일 2026-12-15/
  end

  test "S1-08 bad input answers the engine code with a message (ID), not a server error" do
    login_as "demo-operator"
    page
    submit("plan", "plan", { warehouse_id: "x", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "100" },
           key: key_of("inbound_plan"))
    assert_includes [400, 422], response.status
    refute_nil error_code("inbound_plan")
    assert_equal 0, count("inbound_order")
  end

  test "S1-09 without a login the screen and the commands go to the login" do
    get "/ui/inbound", headers: MODERN
    assert_redirected_to "/ui/login"
    post "/ui/inbound/plan", params: { request_key: "k" }, headers: MODERN
    assert_redirected_to "/ui/login"
    assert_equal 0, count("inbound_order")
  end

  def status_cells = css_select("#inbound_status_title ~ * tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }

  test "S1-10 form hints list the master numbers that exist" do
    login_as "demo-operator"
    page
    assert_select "#inbound_plan_product_id_hint", /있는 번호: 1 노트북 \(NB01\)/
    assert_select "#inbound_plan_owner_id_hint", /1 A사\(화주\)/
    assert_select "#inbound_arrival_dock_location_id_hint", /1 입고장 · 2 보관 · 3 출고 준비/
    assert_select "#inbound_arrival_lot_id_hint", /없으면 비워 둡니다 \/ 있는 번호: 1 LOT001, 상품 1/
    assert_select "#inbound_plan_warehouse_id_hint", /1 W1/
  end

  test "S1-11 status table: plan, arrived, confirmed, returned and pending per plan line" do
    login_as "demo-operator"
    page
    assert_select "#inbound_status_title", /반입 현황/
    assert_select "#inbound_status_title ~ [data-state=empty]"
    through_inspection!
    line = value_of("inbound_arrival", "inbound_line_id")
    assert_equal [["PO-001", line, "1", "100.000", "100.000", "0.000", "0.000", "100.000", "구매", "1"]], status_cells
    succeed("receipt", "receipt", receipt_fields("90"))
    succeed("custody_return", "return", { warehouse_id: "1", owner_id: "1",
                                         arrival_line_id: value_of("inbound_custody_return", "arrival_line_id"), return_qty: "10" })
    assert_equal [["PO-001", line, "1", "100.000", "100.000", "90.000", "10.000", "10.000", "구매", "1"]], status_cells
  end

  test "S1-12 a user without STOCK_READ gets the forms but no status table, and nothing is read or audited" do
    login_as "demo-viewer" # has STOCK_READ: sees the table
    page
    assert_select "#inbound_status_title", 1
    login_as "demo-admin"  # USER_ADMIN only
    before = count("auth_audit")
    page
    assert_response :ok
    assert_select "#inbound_status_title", 0
    assert_equal before, count("auth_audit")
  end

  test "SCN-02 a transfer plan is registered as TRANSFER and its line goes on to the arrival" do
    login_as "demo-operator"
    fields = { warehouse_id: "1", owner_id: "1", doc_no: "TR-001", product_id: "1", plan_base_qty: "30" }
    key = succeed("transfer_plan", "transfer-plan", fields)
    line = Wms::Sql.one("SELECT l.inbound_line_id, o.inbound_type, l.plan_base_qty FROM inbound_line l JOIN inbound_order o ON o.inbound_id=l.inbound_id")
    assert_equal ["TRANSFER", 30], [line[:inbound_type], line[:plan_base_qty].to_i]
    assert_equal line[:inbound_line_id].to_s, value_of("inbound_arrival", "inbound_line_id")
    assert_equal "이동", status_cells.first[8]
    before = table_snapshot.except("auth_audit")
    submit("transfer_plan", "transfer-plan", fields, key: key)
    assert_response :see_other
    submit("transfer_plan", "transfer-plan", fields.merge(plan_base_qty: "31"), key: key)
    assert_response :conflict
    submit("transfer_plan", "transfer-plan", fields)
    assert_response :conflict
    assert_equal "DOCUMENT_CONFLICT", error_code("inbound_transfer_plan")
    assert_equal before, table_snapshot.except("auth_audit")
    assert_equal 0, on_hand
  end

  test "SCN-02 a plan line is revised from the table; a change in between, an arrival and a missing line are refused" do
    login_as "demo-operator"
    plan!
    line = Wms::Sql.value("SELECT inbound_line_id FROM inbound_line").to_s
    assert_nil value_of("inbound_revise", "inbound_line_id"), "nothing is filled in before a number is chosen"
    open_line = lambda do
      get "/ui/inbound", params: { revise_line: line }, headers: MODERN
      %w[inbound_line_id revision_no plan_base_qty].to_h { |field| [field, value_of("inbound_revise", field)] }.merge("warehouse_id" => "1", "owner_id" => "1")
    end
    seen = open_line.call
    assert_equal [line, "1", "100.000"], seen.values.first(3)
    succeed("revise", "revise", seen.merge("plan_base_qty" => "80"))
    stored = -> { Wms::Sql.one("SELECT plan_base_qty, revision_no FROM inbound_line").values.map(&:to_i) }
    assert_equal [80, 2], stored.call
    refuse = lambda do |status, code, fields|
      submit("revise", "revise", fields)
      assert_response status, code
      assert_equal code, error_code("inbound_revise")
      refute_includes css_select("#inbound_revise_error").text, "업무 규칙에 맞지 않아"
      assert_equal [80, 2], stored.call
    end
    refuse.call(409, "STALE_REVISION", seen.merge("plan_base_qty" => "70"))
    refuse.call(400, "QTY", open_line.call.merge("plan_base_qty" => "0"))
    refuse.call(404, "NOT_FOUND", seen.merge("inbound_line_id" => "999999"))
    login_as "demo-viewer"
    refuse.call(403, "DENIED", seen.merge("revision_no" => "2"))
    assert_select "#inbound_status_title ~ * a.link", 0
    login_as "demo-operator"
    succeed("arrival", "arrival", { warehouse_id: "1", owner_id: "1", doc_no: "ARR-001", dock_location_id: "1", inbound_line_id: line, actual_product_id: "1", lot_id: "", arrived_base_qty: "80" })
    assert_nil open_line.call["inbound_line_id"], "an arrived line is not offered"
    refuse.call(422, "ALREADY_ARRIVED", seen.merge("revision_no" => "2"))
  end
end
