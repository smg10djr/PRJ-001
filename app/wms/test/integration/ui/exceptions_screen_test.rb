require "test_helper"
require_relative "holds_screen_test"

# EXC-01 (ADR-DEV-027): the exception screen. Stock is made through the inbound, putaway and outbound forms: 90 in the
# storage slice, an order of 80 with a pick task of 80. Expected values are written by hand.
class Ui::ExceptionsScreenTest < Ui::HoldsScreenTest
  def self.runnable_methods = super.select { |name| public_instance_methods(false).map(&:to_s).include?(name) }

  XPATHS = { "shortage" => "shortage", "count_register" => "count", "count_approve" => "count-approve", "count_cancel" => "count-cancel",
             "count_confirm" => "count-confirm", "pick_return" => "return", "order_cancel" => "cancel", "task_cancel" => "task-cancel",
             "deallocate" => "deallocate", "unreserve" => "unreserve", "dispose" => "dispose", "loss_register" => "loss-count", "loss_confirm" => "loss-confirm", "assign" => "assign" }.freeze
  OPERATOR = %w[shortage count_register count_confirm pick_return task_cancel deallocate unreserve loss_register loss_confirm].freeze
  MANAGER = %w[shortage count_approve count_cancel pick_return order_cancel task_cancel deallocate unreserve dispose assign].freeze

  # UI-DESIGN-08: the forms are in the panel of a line. pick: one number the command is about.
  def xpage(step = nil, **pick) = get(exceptions_form_path(step, pick), headers: MODERN)
  def xvalue(step, field) = form_value("exceptions_#{step}", field)
  # The rows of a tab as texts, in the order of the columns.
  def xlist(tab = "all")
    get "/ui/exceptions", params: { tab: tab }, headers: MODERN
    css_select(".board table tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }
  end
  # The code and then the message. On the screen the message comes first and the code is a small label after it (U-06).
  def xerror(step) = css_select("#exceptions_#{step}_error").map { |box| [box.at(".badge")&.text, box.at("span:not(.badge)")&.text].compact.join(" ") }.join.squish
  def notice = css_select("#exceptions_notice").text.squish
  def xforms = XPATHS.keys.select { |step| css_select("#exceptions_#{step}").any? }
  # What the panel of the current page offers: the open form and the buttons of the others.
  def xoffered = XPATHS.keys.select { |step| css_select("#exceptions_#{step}, #exceptions_panel a[data-act=#{step}]").any? }
  def business = table_snapshot.except("auth_audit")
  def order_line = Wms::Sql.value("SELECT max(outbound_line_id) FROM outbound_line").to_i
  def pick_line = Wms::Sql.value("SELECT max(task_line_id) FROM warehouse_task_line").to_i
  def hold_id = Wms::Sql.value("SELECT max(hold_id) FROM stock_hold").to_i
  def evidence_id = Wms::Sql.value("SELECT max(evidence_id) FROM count_evidence").to_i
  def picked_id = Wms::Sql.value("SELECT max(commitment_id) FROM stock_commitment WHERE commitment_stage='PICKED'").to_i

  # What the open form sends. A form that is not offered gives the numbers a form opened earlier would have had.
  def xfilled(step, pick)
    xpage(step, **pick)
    names = css_select("#exceptions_#{step} input[id], #exceptions_#{step} select").map { |input| input["name"] } - ["request_key"]
    return names.to_h { |name| [name, xvalue(step, name)] } if names.any?

    day = { "effective_date" => WmsTestDatabase::BUSINESS_DAY }
    pick.empty? ? day : day.merge("outbound_line_id" => order_line).merge(pick.stringify_keys)
  end

  # Opens the line, as a click on the list does, and posts the filled form.
  def xpost(step, pick = {}, key: nil, **fields)
    form = xfilled(step, pick)
    post "/ui/exceptions/#{XPATHS.fetch(step)}", params: form.merge(fields.stringify_keys).merge("request_key" => key || xvalue(step, "request_key") || "K#{SecureRandom.hex(4)}"), headers: MODERN
  end

  def xdo!(step, pick = {}, **fields)
    xpost(step, pick, **fields)
    assert_response :see_other, alert_text
    follow_redirect!(headers: MODERN.dup)
    assert_response :ok
  end

  def refused!(step, status, code, pick = {}, key: nil, **fields)
    before = business
    xpost(step, pick, key: key, **fields)
    assert_response status, "#{step} #{code} #{alert_text}"
    assert_match(/\A#{code}(?![A-Z_])/, xerror(step))
    refute_includes xerror(step), "업무 규칙에 맞지 않아", "#{code} needs its own message"
    assert_equal before, business, "#{code} changes no row"
  end

  def picking!(picked)
    login_as "demo-operator"
    stock_ready!
    do!("order")
    do!("reserve", "80")
    do!("allocate", "80")
    do!("pick_task", "80")
    do!("pick_execute", picked)
  end

  # 70 of 80 picked, the last 10 are not there.
  def shortage!
    picking!("70")
    xdo!("shortage", { task_line_id: pick_line }, source_id: "PS1")
  end

  def approved_count!(qty, ref: "CNT1")
    login_as "demo-operator"
    xdo!("count_register", { hold_id: hold_id }, source_ref: ref, counted_qty: qty)
    login_as "demo-manager"
    xdo!("count_approve", { evidence_id: evidence_id })
    login_as "demo-operator"
  end

  test "X-01 shortage, count, approval and confirmation: the count becomes the stock, the hold ends, the loss is posted once" do
    picking!("70")
    assert_equal [20, 10, 0, 10], slice_quantities.first(4)
    xpage
    assert_select "nav a[href='/ui/exceptions']"
    assert_empty xforms, "nothing is open before a line is chosen"
    get "/ui/exceptions?line=o#{order_line}", headers: MODERN
    assert_empty xforms, "a command that takes something back opens on its button only"
    xpage("shortage", task_line_id: pick_line)
    assert_equal [pick_line.to_s, order_line.to_s, "10"], %w[task_line_id outbound_line_id short_qty].map { |f| xvalue("shortage", f) }
    xdo!("shortage", { task_line_id: pick_line }, source_id: "PS1")
    assert_match(/부족 신고를 마쳤습니다\(수량 10, 보류 번호 #{hold_id}\).*대신 할당할 수 있는 구획이 없습니다/, notice)
    assert_equal [20, 0, 10, 0], slice_quantities.first(4), "the whole slice is out of the available quantity"
    assert_equal hold_id.to_s, xvalue("count_register", "hold_id"), "the screen goes on to the count"
    assert_includes css_select("#exceptions_count_register_counted_qty_hint").text, "0부터 20까지"

    xdo!("count_register", { hold_id: hold_id }, source_ref: "CNT1", counted_qty: "12")
    assert_equal ["PENDING", "WMS-UI", @users["demo-operator"]], Wms::Sql.one("SELECT status, issuer, counted_by FROM count_evidence").values
    assert_equal ["부족 실사", "위치 2", "승인 대기", "20", "10", "12", "8"], xlist("count").first.values_at(0, 1, 5, 6, 7, 8, 9)
    refused!("count_confirm", :conflict, "EVIDENCE_STATE", { evidence_id: evidence_id }, source_id: "CC0")

    login_as "demo-manager"
    xdo!("count_approve", { evidence_id: evidence_id })
    login_as "demo-operator"
    ledger = count("stock_ledger")
    xdo!("count_confirm", { evidence_id: evidence_id }, source_id: "CC1", hold_id: "999999", counted_qty: "20", approver_id: "1") # E1: only the listed fields count
    assert_match(/구획 수량 12, 감모 8/, notice)
    assert_equal [12, 0, 0, 12, ledger + 1], slice_quantities
    assert_equal "CONSUMED", Wms::Sql.value("SELECT status FROM count_evidence")
    assert_equal %w[UI], Wms::Sql.all("SELECT DISTINCT channel FROM auth_audit WHERE kind IN ('REGISTERED','APPROVAL_COMMITTED','APPROVER_RECHECK','COMMAND_COMMITTED')").map { |r| r[:channel] }
    refused!("count_confirm", :unprocessable_entity, "NOT_OPEN_SHORTAGE", {}, source_id: "CC2", evidence_id: evidence_id)
    # the open 10 of the order can be reserved again from what was found
    do!("reserve", "10", "RS-002")
    assert_equal 2, available
    assert_invariants_clean
  end

  test "X-02 a count equal to the book releases the hold without a loss; more than the book is refused with the range" do
    shortage!
    { "20.001" => 422 }.each do |qty, status|
      refused!("count_register", status, "COUNT_VARIANCE", { hold_id: hold_id }, source_ref: "R#{qty}", counted_qty: qty)
      assert_includes xerror("count_register"), "0 ~ 20"
      assert_equal qty, xvalue("count_register", "counted_qty")
    end
    refused!("count_register", 400, "PRECISION", { hold_id: hold_id }, source_ref: "R1", counted_qty: "-1")
    refused!("count_register", 400, "EVIDENCE_REF", { hold_id: hold_id }, source_ref: "전표", counted_qty: "20")
    refused!("count_register", 400, "FIELDS", { hold_id: hold_id }, source_ref: "", counted_qty: "20")
    refused!("count_register", 404, "NOT_FOUND", {}, hold_id: "999999", source_ref: "R1", counted_qty: "20")
    ledger = count("stock_ledger")
    approved_count!("20")
    xdo!("count_confirm", { evidence_id: evidence_id }, source_id: "CC1")
    assert_match(/감모 0\./, notice)
    assert_equal [20, 0, 0, 20, ledger], slice_quantities
    refused!("count_register", 422, "NOT_OPEN_SHORTAGE", {}, hold_id: hold_id, source_ref: "R2", counted_qty: "20")
    assert_invariants_clean
  end

  test "X-03 a loss equal to the reported shortage is posted without a note about more" do
    shortage!
    xdo!("count_register", { hold_id: hold_id }, source_ref: "CNT1", counted_qty: "10")
    refute_includes notice, "더 모자랍니다"
    login_as "demo-manager"
    xdo!("count_approve", { evidence_id: evidence_id })
    login_as "demo-operator"
    xdo!("count_confirm", { evidence_id: evidence_id }, source_id: "CC1")
    assert_equal [10, 0, 0, 10], slice_quantities.first(4)
    assert_invariants_clean
  end

  test "X-04 with stock for all of it in another slice the shortage is allocated there" do
    picking!("70")
    BusinessEngine::Location.create!(location_id: 4, warehouse_id: 1, location_type: "STORAGE")
    s1("plan", { warehouse_id: "1", owner_id: "1", doc_no: "PO-2", product_id: "1", plan_base_qty: "15" })
    s1("arrival", { warehouse_id: "1", owner_id: "1", doc_no: "ARR-2", dock_location_id: "1", inbound_line_id: inbound_value("arrival", "inbound_line_id"), actual_product_id: "1", lot_id: "", arrived_base_qty: "15" })
    s1("inspection", { warehouse_id: "1", owner_id: "1", arrival_line_id: inbound_value("inspection", "arrival_line_id"), portion_no: "1", pass_qty: "15", fail_qty: "0" })
    s1("receipt", { source_id: "RCPT-2", effective_date: inbound_value("receipt", "effective_date"), arrival_line_id: inbound_value("receipt", "arrival_line_id"), inspection_id: inbound_value("receipt", "inspection_id"), confirmed_qty: "15" })
    get putaway_form_path("task"), headers: MODERN
    v = ->(field) { form_value("putaway_task", field) }
    putaway("task", { warehouse_id: "1", owner_id: "1", task_no: "TP2", assigned_user_id: v.("assigned_user_id"), receipt_line_id: v.("receipt_line_id"), from_slice_id: v.("from_slice_id"), to_location_id: "4", request_qty: "15" })
    putaway("execute", { source_id: "PA-3", effective_date: css_select("#putaway_execute_effective_date").first["value"], task_line_id: css_select("#putaway_execute_task_line_id").first["value"], move_qty: "15" })
    pick = Wms::Sql.value("SELECT task_line_id FROM warehouse_task_line t JOIN warehouse_task w ON w.task_id=t.task_id WHERE w.task_type='PICK'").to_i
    xdo!("shortage", { task_line_id: pick }, source_id: "PS1")
    other = Wms::Sql.value("SELECT slice_id FROM stock_slice WHERE location_id=4").to_i
    assert_match(/구획 #{other}에서 대신 할당했습니다/, notice)
    assert_equal 10, sum_of("SELECT allocated_qty FROM stock_slice WHERE slice_id=#{other}")
    xpage("pick_return", commitment_id: picked_id)
    assert_equal [other.to_s], css_select("#exceptions_pick_return_slice_id option").map { |o| o["value"] }.compact_blank, "a slice that waits for a count is not offered as the destination"
    assert_equal other.to_s, xvalue("pick_return", "slice_id")
    assert_equal 5, available
    assert_invariants_clean
  end

  test "X-05 pick return voids the passed check and frees the order to be cancelled whole" do
    picking!("50")
    do!("check", "50")
    login_as "demo-manager"
    refused!("order_cancel", 422, "RETURN_REQUIRED", {}, source_id: "OC0", outbound_line_id: order_line, cancel_qty: "80")
    xpage("order_cancel", outbound_line_id: order_line)
    assert_equal "30", xvalue("order_cancel", "cancel_qty")
    login_as "demo-operator"
    refused!("pick_return", 422, "RETURN_LIMIT", { commitment_id: picked_id }, source_id: "PR0", return_qty: "50.001")
    refused!("pick_return", 422, "RETURN_DESTINATION", { commitment_id: picked_id }, source_id: "PR0", slice_id: "1")
    refused!("pick_return", 422, "RETURN_DESTINATION", { commitment_id: picked_id }, source_id: "PR0", slice_id: "999999")
    refused!("pick_return", 404, "NOT_FOUND", {}, source_id: "PR0", commitment_id: picked_id, outbound_line_id: "999999", slice_id: slice_id, return_qty: "1")
    xdo!("pick_return", { commitment_id: picked_id }, source_id: "PR1")
    assert_match(/되돌렸습니다.*검수 합격은 되돌린 만큼 무효/, notice)
    assert_equal [90, 80, 10, 90, 0, 0], quantities
    login_as "demo-manager"
    xdo!("order_cancel", { outbound_line_id: order_line }, source_id: "OC1")
    assert_match(/수량 80\)/, notice)
    assert_equal [90, 0, 90, 90, 0, 0], quantities
    assert_equal "CANCELLED", Wms::Sql.value("SELECT status FROM outbound_order")
    assert_equal 0, count("warehouse_task_line t JOIN warehouse_task w ON w.task_id=t.task_id WHERE w.task_type='PICK' AND t.status IN ('READY','IN_PROGRESS')")
    refused!("order_cancel", 422, "ORDER_CLOSED", {}, source_id: "OC2", outbound_line_id: order_line, cancel_qty: "1")
    assert_invariants_clean
  end

  test "X-06 cancelling the rest of a partly shipped order closes it; more than the rest is refused" do
    login_as "demo-operator"
    stock_to_step_15! # 30 shipped, 20 picked, 30 allocated
    xdo!("pick_return", { commitment_id: picked_id }, source_id: "PR1")
    login_as "demo-manager"
    refused!("order_cancel", 422, "CANCEL_LIMIT", { outbound_line_id: order_line }, source_id: "OC0", cancel_qty: "50.001")
    xdo!("order_cancel", { outbound_line_id: order_line }, source_id: "OC1")
    assert_equal [60, 0, 60, 60, 0, 30], quantities
    assert_equal "CLOSED", Wms::Sql.value("SELECT status FROM outbound_order")
    assert_invariants_clean
  end

  test "X-07 each user sees the forms of the own roles, and a direct request for the others is 403 with one DENIED row" do
    shortage!
    do!("check", "65", "5")
    check_id = Wms::Sql.value("SELECT max(check_id) FROM outbound_check").to_i
    xdo!("loss_register", { check_id: check_id }, source_ref: "LC1", counted_qty: "0")
    lost = evidence_id
    xdo!("count_register", { hold_id: hold_id }, source_ref: "CNT1", counted_qty: "15")
    number = evidence_id
    case_id = Wms::Sql.value("SELECT max(case_id) FROM shortage_entry").to_i
    common = { effective_date: "2026-12-15", outbound_line_id: order_line }
    fields = { "shortage" => { source_id: "A", effective_date: "2026-12-15", task_line_id: pick_line, outbound_line_id: order_line, short_qty: "10" },
               "count_register" => { source_ref: "Z", hold_id: hold_id, counted_qty: "1" }, "count_approve" => { evidence_id: number },
               "count_cancel" => { evidence_id: number, reason: "RECOUNT" }, "count_confirm" => { source_id: "B", effective_date: "2026-12-15", evidence_id: number },
               "pick_return" => { source_id: "C", effective_date: "2026-12-15", commitment_id: picked_id, outbound_line_id: order_line, slice_id: slice_id, return_qty: "1" },
               "order_cancel" => { source_id: "D", effective_date: "2026-12-15", outbound_line_id: order_line, cancel_qty: "1" },
               "task_cancel" => common.merge(source_id: "E", task_line_id: pick_line, cancel_qty: "1"), "deallocate" => common.merge(source_id: "F", commitment_id: picked_id, release_qty: "1"),
               "unreserve" => common.merge(source_id: "G", release_qty: "1"), "dispose" => common.merge(source_id: "H", check_id: check_id, disposition: "PASS", dispose_qty: "1"),
               "loss_register" => { source_ref: "I", check_id: check_id, counted_qty: "1" }, "loss_confirm" => { source_id: "J", effective_date: "2026-12-15", evidence_id: lost },
               "assign" => common.merge(source_id: "K", case_id: case_id, assignee_id: @users["demo-operator"]) }
    before = business
    # What is open now: the order has 10 left to cancel and 65 to return, both counts wait for the approval.
    panels = { "c#{case_id}" => %w[count_register count_approve count_cancel assign], "f#{check_id}" => %w[count_approve count_cancel dispose loss_register], "o#{order_line}" => %w[pick_return order_cancel] }
    { "demo-operator" => OPERATOR, "demo-manager" => MANAGER, "demo-viewer" => [] }.each do |name, allowed|
      login_as name
      panels.each do |line, open|
        get "/ui/exceptions?line=#{line}", headers: MODERN
        assert_equal (allowed & open).sort, xoffered.sort, "#{name} #{line}"
      end
      (XPATHS.keys - allowed).each do |step|
        denied = count("auth_audit WHERE kind='DENIED' AND channel='UI'")
        post "/ui/exceptions/#{XPATHS[step]}", params: fields.fetch(step).merge(request_key: "D#{SecureRandom.hex(3)}"), headers: MODERN
        assert_response :forbidden, "#{name} #{step}"
        assert_match(/\ADENIED/, xerror(step))
        assert_equal denied + 1, count("auth_audit WHERE kind='DENIED' AND channel='UI'"), "#{name} #{step}"
      end
    end
    get "/ui/exceptions?line=c#{case_id}", headers: MODERN
    assert_select "#exceptions_no_role"
    assert_select "#exceptions_panel form", 0
    assert_equal [["승인 대기", "-", "-", "-"]], xlist("count").map { |row| row.values_at(5, 8, 9, 10) }, "the viewer sees the step, not the counted quantity or who counted"
    get "/ui/exceptions?line=c#{case_id}&view=log", headers: MODERN
    refute_includes css_select("#exceptions_panel ol").text, "실사"
    assert_equal before, business
  end

  test "X-08 the approver cannot be the one who counted or the one who confirms" do
    shortage!
    admin = Wms::Sql.value("SELECT user_id FROM wms_user WHERE subject='demo-admin'").to_i
    Rails.configuration.x.wms.account_admins = [[Wms::DevLogin::ISSUER, "demo-admin"]]
    %w[COUNTER COUNT_EXECUTOR].each { |role| Wms::UserAdmin.grant!(admin, user_id: @users["demo-manager"], warehouse_id: 1, owner_id: 1, role: role) }
    login_as "demo-manager"
    xdo!("count_register", { hold_id: hold_id }, source_ref: "CNT1", counted_qty: "15")
    refused!("count_approve", 403, "SELF_APPROVAL", { evidence_id: evidence_id })
    approved_count!("15", ref: "CNT2")
    login_as "demo-manager"
    refused!("count_confirm", 422, "MANAGER_REQUIRED", { evidence_id: evidence_id }, source_id: "CC1")
    assert_equal "SELF_APPROVAL", Wms::Sql.value("SELECT reason_code FROM auth_audit WHERE kind='DENIED' ORDER BY audit_id DESC LIMIT 1")
  end

  test "X-09 stock that moved after the count makes it stale; the manager cancels it and a new count works" do
    picking!("70")
    first = order_line
    do!("order", "5", "SO2")
    do!("reserve", "5", "RS-2")
    do!("allocate", "5", "AL-2") # from the same slice: 20 on hand, 10 + 5 allocated
    xdo!("shortage", { task_line_id: pick_line }, source_id: "PS1")
    refused!("pick_return", 422, "COUNT_REQUIRED", {}, source_id: "PR0", effective_date: "2026-12-15", commitment_id: picked_id, outbound_line_id: first, slice_id: slice_id, return_qty: "1")
    approved_count!("15")
    login_as "demo-manager"
    xdo!("order_cancel", { outbound_line_id: order_line }, source_id: "OC1") # frees 5 of the counted slice
    login_as "demo-operator"
    refused!("count_confirm", 422, "EVIDENCE_STALE", { evidence_id: evidence_id }, source_id: "CC1")
    assert_equal "다시 세기 필요", xlist("count").first[5]
    refused!("count_register", 422, "EVIDENCE_STALE", { hold_id: hold_id }, source_ref: "CNT1", counted_qty: "15")
    login_as "demo-manager"
    refused!("count_cancel", 400, "REASON", { evidence_id: evidence_id }, reason: "다시")
    xdo!("count_cancel", { evidence_id: evidence_id })
    assert_equal "CANCELLED", Wms::Sql.value("SELECT status FROM count_evidence")
    assert_equal 1, count("stock_hold WHERE released_at IS NULL"), "the shortage stays open"
    assert_nil xvalue("count_approve", "evidence_id")
    assert_equal "등록 대기", xlist("count").first[5]
    login_as "demo-operator"
    refused!("count_register", :conflict, "EVIDENCE_STATE", { hold_id: hold_id }, source_ref: "CNT1", counted_qty: "15") # same slip again: not a new count
    assert_includes xerror("count_register"), "새 전표 번호"
    xdo!("count_register", { hold_id: hold_id }, source_ref: "CNT2", counted_qty: "15")
    login_as "demo-manager"
    xdo!("count_approve", { evidence_id: evidence_id })
    login_as "demo-operator"
    xdo!("count_confirm", { evidence_id: evidence_id }, source_id: "CC2")
    assert_equal [15, 0, 0, 15], slice_quantities.first(4)
    assert_invariants_clean
  end

  test "X-10 the same request again changes nothing; the same key with other content is refused" do
    picking!("70")
    again = lambda do |step, fields, change|
      xpage
      key = "R-#{step}"
      send_it = ->(extra = {}) { post "/ui/exceptions/#{XPATHS[step]}", params: fields.merge(extra).merge(request_key: key), headers: MODERN }
      send_it.call
      assert_response :see_other, "#{step} #{alert_text}"
      follow_redirect!(headers: MODERN.dup)
      first = notice
      before = business
      send_it.call
      assert_response :see_other, "#{step} again #{alert_text}"
      follow_redirect!(headers: MODERN.dup)
      assert_equal [first, before], [notice, business], step
      next unless change

      send_it.call(change)
      assert_response :conflict, step
      assert_match(/\A(REQUEST_CONFLICT|EVIDENCE_SOURCE_CONFLICT|EVIDENCE_STATE)/, xerror(step))
      assert_equal key, xvalue(step, "request_key")
      assert_equal before, business, step
    end
    day = { effective_date: "2026-12-15" }
    again.("shortage", day.merge(source_id: "PS1", task_line_id: pick_line, outbound_line_id: order_line, short_qty: "10"), { source_id: "PS2" })
    again.("count_register", { source_ref: "CNT1", hold_id: hold_id, counted_qty: "15" }, { counted_qty: "16" })
    login_as "demo-manager"
    again.("count_approve", { evidence_id: evidence_id }, nil)
    login_as "demo-operator"
    again.("count_confirm", day.merge(source_id: "CC1", evidence_id: evidence_id), { source_id: "CC2" })
    again.("pick_return", day.merge(source_id: "PR1", commitment_id: picked_id, outbound_line_id: order_line, slice_id: slice_id, return_qty: "5"), { return_qty: "6" })
    login_as "demo-manager"
    again.("order_cancel", day.merge(source_id: "OC1", outbound_line_id: order_line, cancel_qty: "15"), { cancel_qty: "14" })
    assert_invariants_clean
  end

  test "X-11 a short quantity that is not the whole rest, a number of another line and a finished task are refused" do
    picking!("70")
    refused!("shortage", 422, "SHORT_BASIS", { task_line_id: pick_line }, source_id: "PS0", short_qty: "9")
    refused!("shortage", 422, "CLAIM_LIMIT", { task_line_id: pick_line }, source_id: "PS0", short_qty: "11")
    refused!("shortage", 404, "NOT_FOUND", { task_line_id: pick_line }, source_id: "PS0", task_line_id: "999999")
    refused!("shortage", 400, "ID", { task_line_id: pick_line }, source_id: "PS0", task_line_id: "abc")
    refused!("shortage", 422, "PERIOD_MISMATCH", { task_line_id: pick_line }, source_id: "PS0", effective_date: "2026-12-16")
  end

  test "X-12 a number of an owner without a role answers like a missing one, also on the count forms" do
    shortage!
    xdo!("count_register", { hold_id: hold_id }, source_ref: "CNT1", counted_qty: "15")
    hold, evidence = hold_id, evidence_id
    db = ActiveRecord::Base.connection
    db.execute("INSERT OR IGNORE INTO party (party_id) VALUES (2)")
    Rails.configuration.x.wms.account_admins = [[Wms::DevLogin::ISSUER, "demo-admin"]]
    admin = Wms::Sql.value("SELECT user_id FROM wms_user WHERE subject='demo-admin'").to_i
    eve = Wms::UserAdmin.create_user!(admin, issuer: Wms::DevLogin::ISSUER, subject: "eve")
    db.execute("INSERT INTO scope_grant(user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) SELECT #{eve},1,2,role_code,valid_from,granted_by FROM scope_grant WHERE user_id IN (#{@users.values_at('demo-operator', 'demo-manager').join(',')}) AND role_code IN ('COUNTER','SUPERVISOR','CANCELLER','COUNT_EXECUTOR')")
    login_as "eve"
    xpage
    assert_equal %w[count_register count_approve count_cancel count_confirm loss_register], xforms
    assert_select "table", 0
    { "count_register" => [:hold_id, hold, { source_ref: "E1", counted_qty: "1" }], "count_approve" => [:evidence_id, evidence, {}],
      "count_cancel" => [:evidence_id, evidence, {}], "count_confirm" => [:evidence_id, evidence, { source_id: "E2" }] }.each do |step, (field, id, rest)|
      [999_999, id].each { |number| refused!(step, 404, "NOT_FOUND", {}, **rest, field => number) }
    end
    # a malformed request must not tell the two apart either: the engine checks the form before the role
    [{ source_id: "" }, { source_id: "E3", effective_date: "x" }].each do |bad|
      [999_999, evidence].each { |number| refused!("count_confirm", 404, "NOT_FOUND", {}, **bad, evidence_id: number) }
    end
  end

  test "X-13 without a login the screen and every command go to the login" do
    get "/ui/exceptions", headers: MODERN
    assert_redirected_to "/ui/login"
    XPATHS.each_value do |path|
      post "/ui/exceptions/#{path}", params: { request_key: "k" }, headers: MODERN
      assert_redirected_to "/ui/login", path
    end
  end

  test "X-14 every reason of the commands has a status, and every refusal of the user's input has a message" do
    lib = Rails.root.join("..", "prj001", "lib")
    source = File.read(lib.join("outbound_changes.rb"), encoding: "UTF-8") + File.read(lib.join("restrictions.rb"), encoding: "UTF-8").split("class CountResolution").last
    codes = source.scan(/"([A-Z][A-Z_]+)"\)/).flatten.uniq & source.scan(/guard\(.*?"([A-Z][A-Z_]+)"\)/m).flatten.uniq
    assert_includes codes, "RETURN_REQUIRED"
    drift = %w[CHECK_DRIFT TASK_LIMIT ORDER_LIMIT STAGE] # also input refusals of the outbound screen, so they keep 422
    codes += File.read(lib.join("shortage_history.rb"), encoding: "UTF-8").scan(/guard\(.*?"([A-Z][A-Z_]+)"\)/m).flatten + %w[DISPOSITION ASSIGNEE]
    assert_includes codes, "CASE_CLOSED"
    assert_empty codes - Wms::ErrorMapper::STATUS.keys - Wms::ErrorMapper::INTERNAL
    assert_empty codes - Wms::ErrorMapper::INTERNAL - drift - Ui::ExceptionsController::MESSAGES.keys
  end

  test "X-15 when all of the rest is picked the cancel form is not offered" do
    picking!("80")
    login_as "demo-manager"
    xpage("order_cancel", outbound_line_id: order_line)
    refute_includes xoffered, "order_cancel"
    refused!("order_cancel", 422, "RETURN_REQUIRED", { outbound_line_id: order_line }, source_id: "OC1", cancel_qty: "1")
  end

  test "X-16 more is missing than was reported: the screen says so, the manager approves, the real quantity becomes the stock" do
    shortage!
    xdo!("count_register", { hold_id: hold_id }, source_ref: "CNT1", counted_qty: "9")
    assert_includes notice, "신고한 부족보다 1 더 모자랍니다."
    assert_equal %w[9 11], xlist("count").first.values_at(8, 9)
    refused!("count_confirm", :conflict, "EVIDENCE_STATE", { evidence_id: evidence_id }, source_id: "CC0")
    login_as "demo-manager"
    xpage("count_approve", evidence_id: evidence_id)
    assert_includes css_select("#exceptions_panel li p").map { |p| p.text.squish }, "장부 20, 센 수량 9. 승인하면 재고를 최대 11만큼 줄일 수 있습니다. 신고한 부족보다 1 더 모자랍니다.", "the approver sees it before the approval"
    assert_equal "감모 11 승인", css_select("#exceptions_count_approve button[type=submit]").text
    xdo!("count_approve", { evidence_id: evidence_id })
    assert_includes notice, "신고한 부족보다 1 더 모자랍니다."
    login_as "demo-operator"
    xdo!("count_confirm", { evidence_id: evidence_id }, source_id: "CC1")
    assert_match(/구획 수량 9, 감모 11/, notice)
    assert_equal [9, 0, 0, 9], slice_quantities.first(4)
    assert_invariants_clean
  end

  test "X-17 a count below what another order holds in the slice is refused until that order is cancelled" do
    picking!("70")
    do!("order", "5", "SO2")
    do!("reserve", "5", "RS-2")
    do!("allocate", "5", "AL-2")
    xdo!("shortage", { task_line_id: pick_line }, source_id: "PS1")
    refused!("count_register", 422, "COUNT_VARIANCE", { hold_id: hold_id }, source_ref: "CNT1", counted_qty: "4.999")
    assert_includes xerror("count_register"), "5 ~ 20"
    login_as "demo-manager"
    xdo!("order_cancel", { outbound_line_id: order_line }, source_id: "OC1")
    approved_count!("0")
    xdo!("count_confirm", { evidence_id: evidence_id }, source_id: "CC1")
    assert_equal [0, 0], Wms::Sql.one("SELECT on_hand_qty, allocated_qty FROM stock_slice WHERE slice_id=(SELECT slice_id FROM count_evidence)").values.map(&:to_i)
    assert_invariants_clean
  end

  test "BOARD-12 the tabs, the search conditions and the links from the alerts and the outbound panel" do
    shortage!
    do!("check", "65", "5")
    check = Wms::Sql.value("SELECT max(check_id) FROM outbound_check").to_i
    case_id = Wms::Sql.value("SELECT max(case_id) FROM shortage_entry").to_i
    tabs = lambda do |**query|
      get "/ui/exceptions", params: query, headers: MODERN
      css_select("a[data-tab]").to_h { |a| [a["data-tab"], a.css("span").text.to_i] }.reject { |_tab, n| n.zero? }
    end
    everything = { "all" => 2, "count" => 1, "fail" => 1, "undo" => 1 }
    assert_equal everything, tabs.call
    assert_equal everything, tabs.call(doc: "so1")
    assert_equal everything, tabs.call(product: "노트북")
    assert_equal({ "all" => 1, "count" => 1 }, tabs.call(location: "2"), "the slice to count")
    assert_equal({ "all" => 1, "fail" => 1, "undo" => 1 }, tabs.call(location: "3"), "the staged stock")
    [{ doc: "SO2" }, { location: "x" }, { location: "9" }, { product: "%" }].each { |none| assert_empty tabs.call(**none), none.to_s }
    get "/ui", headers: MODERN
    assert_equal ["/ui/exceptions?line=c#{case_id}", "/ui/exceptions?line=f#{check}"], css_select("[data-role=alerts] a[data-alert=count], [data-role=alerts] a[data-alert=failed]").map { |a| a["href"] }
    get "/ui/exceptions?line=c#{case_id}&doc=SO1&tab=count", headers: MODERN
    assert_select "#exceptions_count_register form[action='/ui/exceptions/count?doc=SO1']"
    assert_select "#exceptions_panel h2", text: "위치 2 부족 실사"
    get "/ui/exceptions?line=o#{order_line}&view=stock", headers: MODERN
    assert_select "#exceptions_panel tbody tr", /보관 2/
    %w[c999999 f999999 o999999 7 x1 c c1x].each do |line|
      get "/ui/exceptions", params: { line: line }, headers: MODERN
      assert_response :ok
      assert_select "#exceptions_panel", 0
    end
  end

  test "BOARD-13 a refusal keeps the line, the typed values and the key; the history keeps the counts; a line of another owner is not opened" do
    shortage!
    %w[A B].each { |ref| xdo!("count_register", { hold_id: hold_id }, source_ref: ref, counted_qty: ref == "A" ? "12" : "11") }
    first, second = evidence_id - 1, evidence_id
    login_as "demo-manager"
    xpage("count_approve", evidence_id: first)
    assert_equal [first.to_s, "감모 8 승인"], [xvalue("count_approve", "evidence_id"), css_select("#exceptions_count_approve button[type=submit]").text]
    assert_includes css_select("#exceptions_panel li p").map { |p| p.text.squish }, "장부 20, 센 수량 12. 승인하면 재고를 최대 8만큼 줄일 수 있습니다.", "the text is about the chosen count"
    assert_equal ["실사 #{second}", "실사 #{first}"], css_select("#exceptions_panel ul[aria-label='처리할 대상'] a").map(&:text)
    refused!("count_cancel", 400, "REASON", { evidence_id: first }, reason: "다시")
    assert_equal [first.to_s, "다시"], [xvalue("count_cancel", "evidence_id"), xvalue("count_cancel", "reason")]
    xdo!("count_cancel", { evidence_id: first })
    get "/ui/exceptions?line=c#{Wms::Sql.value('SELECT max(case_id) FROM shortage_entry')}&view=log", headers: MODERN
    assert_equal ["실사 #{second} 승인 대기 11", "실사 #{first} 취소됨 12", "피킹 부족 10"], css_select("#exceptions_panel ol li").map { |li| li.text.squish[/\A(실사 \d+ \D+ \d+|\D+ \d+)/] }

    login_as "demo-operator"
    xpage("pick_return", commitment_id: picked_id)
    key = xvalue("pick_return", "request_key")
    assert_match(/되돌릴 수 있는 저장 구획이 없습니다/, css_select("#exceptions_panel").text)
    refused!("pick_return", 422, "COUNT_REQUIRED", { commitment_id: picked_id }, source_id: "PR0", slice_id: slice_id, return_qty: "1", key: key)
    assert_equal [key, "PR0", "1", picked_id.to_s, slice_id], %w[request_key source_id return_qty commitment_id slice_id].map { |f| xvalue("pick_return", f) }
    assert_select "#exceptions_panel #exceptions_pick_return"

    line = "c#{Wms::Sql.value('SELECT max(case_id) FROM shortage_entry')}"
    detail = ->(owner) { [line, "o#{order_line}"].map { |id| Wms::ExceptionBoardQuery.detail(warehouse_id: 1, owner_id: owner, line_id: id)&.fetch(:line_id) } }
    assert_equal [[line, "o#{order_line}"], [nil, nil]], [detail.call(1), detail.call(2)]
    assert_empty Wms::ExceptionBoardQuery.rows(warehouse_id: 1, owner_id: 2)
  end
end
