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

  def page(path = "/ui/inbound") = get(path, headers: MODERN)
  def key_of(step) = css_select("##{step}_request_key").first["value"]
  def value_of(step, field) = form_value(step, field)
  def error_code(step) = css_select("##{step}_error .badge").first&.text
  def on_hand = Wms::Sql.value("SELECT coalesce(sum(on_hand_qty),0) FROM stock_slice WHERE warehouse_id=1 AND owner_id=1").to_d
  def count(table) = Wms::Sql.value("SELECT count(*) FROM #{table}").to_i

  def submit(step, path, fields, key: nil)
    page(inbound_form_path(step == "return" ? "custody_return" : step)) if key.nil?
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

  test "S1-01 the register dialog holds the two plan forms; the panel of a line shows one step form at a time" do
    login_as "demo-operator"
    page
    assert_response :ok
    assert_select "form[method=post]", 1 # the logout only
    assert_select "a#inbound_new[href='/ui/inbound?new=1']"
    assert_select "nav a[href='/ui/inbound']"

    page("/ui/inbound?new=1")
    keys = %w[plan transfer_plan].map { |s| key_of("inbound_#{s}") }
    assert_equal 2, keys.uniq.size
    assert_select "form[method=post]", 3

    through_inspection!
    assert_select "#inbound_receipt_effective_date[value=?]", WmsTestDatabase::BUSINESS_DAY
    assert_select "#inbound_panel form[method=post]", 1
    line = Wms::Sql.value("SELECT inbound_line_id FROM inbound_line")
    page(inbound_form_path("custody_return", line))
    assert_select "#inbound_custody_return_return_qty[value='10']"
    assert_select "#inbound_receipt_confirmed_qty", 0
  end

  test "S1-02 EX-007 STEP 01~05 through the forms: on hand 90, ids carried to the next forms, invariants clean" do
    login_as "demo-operator"
    through_inspection!
    assert_equal 0, on_hand, "arrival and inspection do not add confirmed stock"
    refute_empty value_of("inbound_receipt", "inspection_id")
    assert_equal "90", value_of("inbound_receipt", "confirmed_qty")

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
    page("/ui/inbound?new=1")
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
    page("/ui/inbound?new=1")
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
    assert_select "button#inbound_new[disabled]" # no grant: nothing to register from the list
    page("/ui/inbound?new=1")
    assert_select "form button[type=submit].btn-primary[disabled]", 2
    login_as "demo-operator"
    page("/ui/inbound?new=1")
    assert_select "form button[type=submit].btn-primary[disabled]", 0
    login_as "demo-viewer"
    page("/ui/inbound?new=1")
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
    page("/ui/inbound?new=1")
    submit("plan", "plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-001", product_id: "1", plan_base_qty: "100",
                             business_day: "2030-01-01", authorize: "1", approval: "1" }, key: key_of("inbound_plan"))
    assert_response :see_other
    follow_redirect!(headers: MODERN.dup)
    assert_select "#inbound_notice", /업무일 2026-12-15/
  end

  test "S1-08 bad input answers the engine code with a message (ID), not a server error" do
    login_as "demo-operator"
    page("/ui/inbound?new=1")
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

  def status_cells
    page
    css_select("#inbound_status_title ~ * tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }
  end

  def options_of(id) = css_select("select##{id} option").to_h { |option| [option.text, option["value"].to_s] }

  # The name in the box of a lookup field and the number it sends.
  def chosen(id) = ["##{id}", "##{id}_value"].map { |field| css_select(field).first["value"] }

  # The rows [code, name] the lookup window of the field shows.
  def lookup(id, q = nil)
    url = css_select("[data-lookup]:has(##{id})").first["data-url"]
    get "#{url}&#{{ q: q }.to_query}", headers: MODERN
    assert_response :ok
    css_select("tbody tr").map { |tr| tr.css("th,td").map { |cell| cell.text.strip } }
  end

  test "S1-10 U-02 masters are chosen by name: only this pair's, only active ones; another owner's names do not appear" do
    sql = ActiveRecord::Base.connection
    sql.execute("INSERT INTO party(party_id,party_code,name) VALUES(8,'O2','B사(화주)')")
    sql.execute("INSERT INTO party(party_id,party_code,name,owner_id,active) VALUES(9,'X9','다른 화주 거래처',8,1),(10,'OLD','중지한 거래처',1,0)")
    sql.execute("INSERT INTO product(product_id,product_code,base_uom,name) VALUES(9,'X9','EA','다른 화주 상품')")
    sql.execute("INSERT INTO stock_avail_ctrl VALUES(1,8,9,0)")
    login_as "demo-operator"
    page("/ui/inbound?new=1")
    assert_equal ["노트북 (NB01)", "1"], chosen("inbound_plan_product_id"), "the only product is chosen from the start"
    assert_equal [nil, nil], chosen("inbound_plan_source_party_id")
    assert_equal [["NB01", "노트북"]], lookup("inbound_plan_product_id")
    page("/ui/inbound?new=1")
    assert_equal [["B1", "고객 B"], ["V1", "공급업체"]], lookup("inbound_plan_source_party_id")
    refute_match(/다른 화주|B사/, response.body)
    page("/ui/inbound?new=1")
    refute_match(/다른 화주|B사/, response.body)
    assert_select "input[type=hidden]#inbound_plan_owner_id[value='1']"
    assert_select "input[type=hidden]#inbound_plan_warehouse_id[value='1']"
    plan!
    assert_equal({ "고르세요" => "", "위치 1" => "1" }, options_of("inbound_arrival_dock_location_id"))
    assert_select "#inbound_arrival_dock_location_id option[selected]", "위치 1"
    assert_equal({ "없음" => "", "LOT001" => "1" }, options_of("inbound_arrival_lot_id"))
  end

  test "U-02 too many places to list: the number is typed; a stopped choice of a refused form keeps its name" do
    login_as "demo-operator"
    plan!
    stub_const(Wms::MasterChoices, :LIMIT, 0) do
      page("/ui/inbound?line=#{Wms::Sql.value("SELECT max(inbound_line_id) FROM inbound_line")}")
      assert_select "input[type=text]#inbound_arrival_dock_location_id", 1
      assert_select "label[for=inbound_arrival_dock_location_id]", /도크 위치 번호/
    end
    page("/ui/inbound?new=1")
    key = key_of("inbound_plan")
    ActiveRecord::Base.connection.execute("UPDATE party SET active=0 WHERE party_id=3")
    submit("plan", "plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-9", source_party_id: "3", product_id: "1", plan_base_qty: "1" }, key: key)
    assert_equal ["PARTY_STOPPED", key], [error_code("inbound_plan"), key_of("inbound_plan")]
    assert_equal ["공급업체 (V1) · 사용중지", "3"], chosen("inbound_plan_source_party_id")
  end

  test "U-02 without STOCK_READ the forms ask for numbers and show no master names" do
    login_as "demo-admin"
    %w[inbound putaway outbound].each do |screen|
      page("/ui/#{screen}")
      assert_select "select", 0
      refute_match(/노트북|고객 B|공급업체|LOT001/, response.body)
    end
    assert_select "#outbound_order_product_id", 0
    admin = Wms::Sql.value("SELECT user_id FROM wms_user WHERE subject='demo-admin'")
    configure_wms(account_admins: [[Wms::DevLogin::ISSUER, "demo-admin"]])
    writer = Wms::UserAdmin.create_user!(admin, issuer: Wms::DevLogin::ISSUER, subject: "order-writer")
    Wms::UserAdmin.grant!(admin, user_id: writer, warehouse_id: 1, owner_id: 1, role: "OUTBOUND")
    login_as "order-writer"
    page("/ui/outbound")
    assert_select "label[for=outbound_order_product_id]", /상품 번호/
    assert_select "select", 0
    refute_match(/노트북|고객 B|공급업체|LOT001/, response.body)
  end

  test "S1-11 status table: plan, arrived, confirmed, returned and pending per plan line" do
    login_as "demo-operator"
    page
    assert_select "#inbound_status_title", /반입 현황/
    assert_select "#inbound_status_title ~ * [data-state=empty]"
    through_inspection!
    line = Wms::Sql.value("SELECT inbound_line_id FROM inbound_line").to_s
    assert_equal [["PO-001", "-", "NB01", "노트북", "반입 확정 대기", "100", "100", "90", "10", "-", "-", "0%"]], status_cells
    assert_select "a[data-line=?]", line
    page(inbound_form_path("receipt", line))
    succeed("receipt", "receipt", receipt_fields("90"))
    succeed("custody_return", "return", { warehouse_id: "1", owner_id: "1",
                                         arrival_line_id: value_of("inbound_custody_return", "arrival_line_id"), return_qty: "10" })
    assert_equal [["PO-001", "-", "NB01", "노트북", "적치지시 대기", "100", "100", "90", "10", "90", "-", "0%"]], status_cells
  end

  test "S1-12 no stock table or audit without STOCK_READ" do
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
    assert_select "#inbound_panel", /이동 반입/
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
    assert_select "#inbound_revise_plan_base_qty", 0, "the revise form opens only when it is asked for"
    open_line = lambda do
      page(inbound_form_path("revise", line))
      %w[inbound_line_id revision_no plan_base_qty].to_h { |field| [field, css_select("#inbound_revise_#{field}").first&.[]("value")] }.merge("warehouse_id" => "1", "owner_id" => "1")
    end
    seen = open_line.call
    assert_equal [line, "1", "100"], seen.values.first(3)
    succeed("revise", "revise", seen.merge("plan_base_qty" => "80"))
    stored = -> { Wms::Sql.one("SELECT plan_base_qty, revision_no FROM inbound_line").values.map(&:to_i) }
    assert_equal [80, 2], stored.call
    refuse = lambda do |status, code, fields|
      submit("revise", "revise", fields, key: SecureRandom.uuid)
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
    page(inbound_form_path("revise", line))
    assert_select "#inbound_panel form", 0
    login_as "demo-operator"
    succeed("arrival", "arrival", { warehouse_id: "1", owner_id: "1", doc_no: "ARR-001", dock_location_id: "1", inbound_line_id: line, actual_product_id: "1", lot_id: "", arrived_base_qty: "80" })
    assert_nil open_line.call["inbound_line_id"], "an arrived line is not offered"
    refuse.call(422, "ALREADY_ARRIVED", seen.merge("revision_no" => "2"))
  end
  test "BOARD-01 tabs count the lines of each step, the panel follows the tab, and a finished line moves to done" do
    login_as "demo-operator"
    through_inspection!
    counts = -> { page; css_select("a[data-tab]").to_h { |a| [a["data-tab"], a.css("span").text.to_i] } }
    assert_equal({ "all" => 1, "arrival" => 0, "inspection" => 0, "receipt" => 1, "custody_return" => 1, "done" => 0 }, counts.call)
    page("/ui/inbound?tab=arrival")
    assert_select "#inbound_status_title ~ * tbody tr", 0
    line = Wms::Sql.value("SELECT inbound_line_id FROM inbound_line")
    page("/ui/inbound?line=#{line}&tab=custody_return")
    assert_select "#inbound_panel #inbound_custody_return_return_qty[value='10']"
    page(inbound_form_path("receipt", line))
    succeed("receipt", "receipt", receipt_fields("90"))
    assert_equal({ "all" => 1, "arrival" => 0, "inspection" => 0, "receipt" => 0, "custody_return" => 1, "done" => 1 }, counts.call)
    page("/ui/inbound?line=#{line}&view=log")
    assert_equal ["반입 확정 90", "검수 100", "도착 100"], css_select("#inbound_panel ol li").map { |li| li.text.squish[/\A\D+\d+/] }
    page("/ui/inbound?line=#{line}&view=stock")
    assert_select "#inbound_panel tbody tr", /입고장 1/
    assert_invariants_clean
  end

  test "BOARD-02 two arrivals of one line: the form takes one, the other is a link that fills its numbers" do
    login_as "demo-operator"
    plan!
    line = Wms::Sql.value("SELECT inbound_line_id FROM inbound_line")
    [["ARR-001", "60"], ["ARR-002", "40"]].each do |doc, qty|
      page(inbound_form_path("arrival", line))
      succeed("arrival", "arrival", { warehouse_id: "1", owner_id: "1", doc_no: doc, dock_location_id: "1", inbound_line_id: line.to_s,
                                     actual_product_id: "1", lot_id: "", arrived_base_qty: qty })
    end
    first, second = Wms::Sql.all("SELECT arrival_line_id FROM arrival_line ORDER BY arrival_line_id").map { |r| r[:arrival_line_id].to_s }
    page(inbound_form_path("inspection", line))
    assert_equal [first, "60"], [value_of("inbound_inspection", "arrival_line_id"), value_of("inbound_inspection", "pass_qty")]
    assert_select "#inbound_panel ul[aria-label=?] a", "처리할 대상", 2
    page("#{inbound_form_path("inspection", line)}&pick=#{second}")
    assert_equal [second, "40"], [value_of("inbound_inspection", "arrival_line_id"), value_of("inbound_inspection", "pass_qty")]
  end

  test "BOARD-03 a line of another owner or an unknown number opens no panel" do
    login_as "demo-operator"
    plan!
    other = Wms::Sql.value("SELECT inbound_line_id FROM inbound_line").to_s
    db = SQLite3::Database.new(ActiveRecord::Base.connection_db_config.database)
    db.execute("UPDATE inbound_order SET owner_id=2")
    db.close
    [other, "999999", "x"].each do |line|
      page("/ui/inbound?line=#{line}")
      assert_response :ok
      assert_select "#inbound_panel", 0
      assert_select "#inbound_status_title ~ * tbody tr", 0
    end
  end

end
