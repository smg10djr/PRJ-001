require "test_helper"
require_relative "exceptions_screen_test"

# SCN-02 (ADR-DEV-030): the commands added to the exception screen. Same stock as EXC-01: 90 in the storage slice, one
# order of 80. Expected values are written by hand. quantities: [on hand, allocated, available, storage, staging, issued].
class Ui::ExceptionsReleaseScreenTest < Ui::ExceptionsScreenTest
  def self.runnable_methods = super.select { |name| public_instance_methods(false).map(&:to_s).include?(name) }

  def check_id = Wms::Sql.value("SELECT max(check_id) FROM outbound_check").to_i
  def case_id = Wms::Sql.value("SELECT max(case_id) FROM shortage_entry").to_i
  def allocated_id = Wms::Sql.value("SELECT max(commitment_id) FROM stock_commitment WHERE commitment_stage='ALLOCATED'").to_i
  def reserved_id = Wms::Sql.value("SELECT max(commitment_id) FROM stock_commitment WHERE commitment_stage='UNALLOCATED'").to_i
  def failed_left = sum_of("SELECT coalesce(sum(fail_qty),0) FROM v_check_remaining WHERE status='ACTIVE'")
  def cells(section) = css_select("#exceptions_#{section}_section ~ * tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }

  # 50 of 80 picked, 45 passed, 5 failed. The operator is signed in.
  def failed!
    picking!("50")
    do!("check", "45", "5")
  end

  # Sends the same request twice, then the same key with other content.
  def once!(step, pick, change, **fields)
    xpage(**pick)
    form = css_select("#exceptions_#{step} input[type=text]").to_h { |input| [input["name"], input["value"]] }.merge(fields.stringify_keys)
    key = "R-#{step}"
    send_it = ->(extra = {}) { post "/ui/exceptions/#{XPATHS.fetch(step)}", params: form.merge(extra.stringify_keys).merge("request_key" => key), headers: MODERN }
    send_it.call
    assert_response :see_other, "#{step} #{alert_text}"
    before = business
    send_it.call
    assert_response :see_other, "#{step} again #{alert_text}"
    assert_equal before, business, step
    send_it.call(change)
    assert_response :conflict, step
    assert_equal before, business, step
    xpage
  end

  test "R-01 cancel the pick task, release the allocation, release the reservation: the stock is free, the order stays" do
    picking!("50")
    xpage(commitment_id: allocated_id)
    assert_equal [allocated_id.to_s, order_line.to_s, nil], %w[commitment_id outbound_line_id release_qty].map { |f| xvalue("deallocate", f) }, "all 30 are still in a pick task"
    refused!("deallocate", 422, "TASK_ASSIGNED", { commitment_id: allocated_id }, source_id: "D0", release_qty: "1")
    refused!("task_cancel", 422, "CLAIM_LIMIT", { task_line_id: pick_line }, source_id: "T0", cancel_qty: "30.001")
    xdo!("task_cancel", { task_line_id: pick_line }, source_id: "T1", cancel_qty: "10")
    assert_match(/수량 10\.000\).*할당은 남아 있습니다/, notice)
    refused!("task_cancel", 422, "CANCEL_LIMIT", { task_line_id: pick_line }, source_id: "T0", cancel_qty: "20.001")
    assert_equal [[allocated_id, order_line, 1, slice_id, "30.000", "20.000", "10.000"].map(&:to_s)], cells("allocated")
    refused!("deallocate", 422, "TASK_ASSIGNED", { commitment_id: allocated_id }, source_id: "D0", release_qty: "10.001")
    xdo!("deallocate", { commitment_id: allocated_id }, source_id: "D1")
    assert_equal [90, 70, 10, 40, 50, 0], quantities, "reserved again, not yet available"
    assert_equal [[reserved_id, order_line, 1, "10.000"].map(&:to_s)], cells("reserved")
    refused!("unreserve", 422, "POOL", { commitment_id: reserved_id }, source_id: "U0", release_qty: "10.001")
    xdo!("unreserve", { commitment_id: reserved_id }, source_id: "U1")
    assert_equal [90, 70, 20, 40, 50, 0], quantities
    assert_equal [80, 0, "REQUESTED"], Wms::Sql.one("SELECT l.request_qty, l.cancelled_qty, o.status FROM outbound_line l JOIN outbound_order o ON o.outbound_id=l.outbound_id").values.then { |a, b, c| [a.to_i, b.to_i, c] }
    xdo!("task_cancel", { task_line_id: pick_line }, source_id: "T2")
    assert_equal "CANCELLED", Wms::Sql.value("SELECT status FROM warehouse_task_line WHERE task_line_id=?", pick_line)
    refused!("task_cancel", 422, "TASK_STATUS", {}, source_id: "T3", effective_date: "2026-12-15", task_line_id: pick_line, outbound_line_id: order_line, cancel_qty: "1")
    assert_invariants_clean
  end

  test "R-02 a failed quantity is held until the manager settles it: found good, it can be shipped" do
    failed!
    assert_equal 5, failed_left
    post_step("ship", "46")
    assert_equal "PASS_SHORTAGE", error_code("ship")
    xpage(commitment_id: picked_id)
    assert_equal "45.000", xvalue("pick_return", "return_qty"), "the failed 5 are not offered for the return"
    refused!("pick_return", 422, "FAIL_QUARANTINE", { commitment_id: picked_id }, source_id: "PR0", return_qty: "46")
    login_as "demo-manager"
    xpage(check_id: check_id)
    assert_equal [check_id.to_s, order_line.to_s, "5.000"], %w[check_id outbound_line_id dispose_qty].map { |f| xvalue("dispose", f) }
    refused!("dispose", 400, "DISPOSITION", { check_id: check_id }, source_id: "Q0")
    refused!("dispose", 400, "DISPOSITION", { check_id: check_id }, source_id: "Q0", disposition: "MISSING")
    refused!("dispose", 422, "FAIL_LIMIT", { check_id: check_id }, source_id: "Q0", disposition: "PASS", dispose_qty: "5.001")
    assert_select "#exceptions_dispose_disposition option[selected][value=PASS]"
    refused!("dispose", 404, "NOT_FOUND", { check_id: check_id }, source_id: "Q0", disposition: "PASS", check_id: "999999")
    refused!("dispose", 400, "FIELDS", { check_id: check_id }, source_id: "Q0", disposition: "PASS", check_id: "")
    ledger = count("stock_ledger")
    xdo!("dispose", { check_id: check_id }, source_id: "Q1", disposition: "PASS", manager_id: "1", evidence_id: "77")
    assert_match(/정상으로 처분했습니다/, notice)
    refute_includes notice, "부족 건"
    row = Wms::Sql.one("SELECT action, qty, evidence_id, manager_id FROM check_action")
    assert_equal ["PASS", 5, check_id, @users["demo-manager"]], [row[:action], row[:qty].to_i, row[:evidence_id], row[:manager_id]]
    assert_equal "CHECK_DISPOSE:PASS", Wms::Sql.value("SELECT action_code FROM auth_audit WHERE kind='COMMAND_COMMITTED' ORDER BY audit_id DESC LIMIT 1")
    assert_equal [0, ledger], [failed_left, count("stock_ledger")]
    login_as "demo-operator"
    post_step("ship", "50", commitment_id: picked_id)
    assert_response :see_other, alert_text
    assert_equal [40, 30, 10, 40, 0, 50], quantities
    assert_invariants_clean
  end

  test "R-03 damaged stock leaves the usable stock, wrongly picked stock goes back, and the order is short by both" do
    failed!
    login_as "demo-manager"
    xdo!("dispose", { check_id: check_id }, source_id: "Q1", disposition: "DAMAGE", dispose_qty: "2")
    damaged = Wms::Sql.one("SELECT slice_id, on_hand_qty FROM stock_slice WHERE stock_status='DAMAGED'")
    assert_equal 2, damaged[:on_hand_qty].to_i
    assert_match(/파손 재고 구획 #{damaged[:slice_id]}로.*부족 건 #{case_id}로 남았습니다/, notice)
    assert_equal [90, 78, 10], quantities.first(3)
    xdo!("dispose", { check_id: check_id }, source_id: "Q2", disposition: "WRONG_PICK")
    assert_match(/저장 구획 #{slice_id}로 되돌렸습니다/, notice)
    assert_equal [90, 75, 13], quantities.first(3)
    assert_equal 0, failed_left
    assert_empty cells("failed")
    assert_equal [%w[오피킹 3.000 3.000], %w[파손 2.000 2.000]], cells("cases").map { |row| row.values_at(1, 4, 5) }
    login_as "demo-operator"
    do!("reserve", "5", "RS-9")
    xpage
    assert_empty cells("cases"), "the new reservation covers both"
    assert_invariants_clean
  end

  test "R-04 a loss needs a count, another person's approval and then the confirmation; only what is missing is posted" do
    failed!
    refused!("loss_register", 422, "EVIDENCE_QTY", { check_id: check_id }, source_ref: "L0", counted_qty: "5")
    assert_includes xerror("loss_register"), "모두 찾았으면 분실이 아닙니다"
    refused!("loss_register", 404, "NOT_FOUND", {}, source_ref: "L0", check_id: "999999", counted_qty: "1")
    xdo!("loss_register", { check_id: check_id }, source_ref: "L1", counted_qty: "2")
    assert_equal ["승인 대기", "분실 처분 (검수 #{check_id})"], cells("counts").first.values_at(1, 10)
    refused!("loss_confirm", :conflict, "EVIDENCE_STATE", { evidence_id: evidence_id }, source_id: "M0")
    login_as "demo-manager"
    xpage(evidence_id: evidence_id)
    assert_equal "불합격 5.000, 센 수량 2.000. 승인하면 재고를 3.000까지 줄일 수 있습니다.", css_select("#exceptions_count_approve_evidence_id_hint").text.squish
    xdo!("count_approve", { evidence_id: evidence_id })
    login_as "demo-operator"
    xpage(evidence_id: evidence_id)
    assert_equal [nil, evidence_id.to_s], [xvalue("count_confirm", "evidence_id"), xvalue("loss_confirm", "evidence_id")], "each kind of count fills its own form"
    refused!("count_confirm", 404, "NOT_FOUND", {}, source_id: "M0", effective_date: "2026-12-15", evidence_id: evidence_id)
    xdo!("loss_confirm", { evidence_id: evidence_id }, source_id: "M1", dispose_qty: "5", check_id: "1")
    assert_match(/보유 재고가 3\.000 줄었습니다.*부족 건 #{case_id}/, notice)
    assert_equal [87, 77, 10, 40, 47, 0], quantities
    assert_equal [2, "CONSUMED"], [failed_left, Wms::Sql.value("SELECT status FROM count_evidence")]
    assert_equal @users["demo-manager"], Wms::Sql.value("SELECT manager_id FROM check_action")
    refused!("loss_confirm", 422, "FAIL_LIMIT", {}, source_id: "M2", effective_date: "2026-12-15", evidence_id: evidence_id)
    assert_invariants_clean
  end

  test "R-05 a loss count is stale after a disposition of the same check, and its approver cannot confirm it" do
    failed!
    xdo!("loss_register", { check_id: check_id }, source_ref: "L1", counted_qty: "2")
    login_as "demo-manager"
    xdo!("count_approve", { evidence_id: evidence_id })
    admin = Wms::Sql.value("SELECT user_id FROM wms_user WHERE subject='demo-admin'").to_i
    Rails.configuration.x.wms.account_admins = [[Wms::DevLogin::ISSUER, "demo-admin"]]
    Wms::UserAdmin.grant!(admin, user_id: @users["demo-manager"], warehouse_id: 1, owner_id: 1, role: "LOSS_EXECUTOR")
    refused!("loss_confirm", 422, "MANAGER_REQUIRED", { evidence_id: evidence_id }, source_id: "M0")
    xdo!("dispose", { check_id: check_id }, source_id: "Q1", disposition: "PASS", dispose_qty: "1") # no ledger row, but 4 are left
    assert_equal "다시 세기 필요", cells("counts").first[1]
    login_as "demo-operator"
    refused!("loss_confirm", 422, "EVIDENCE_QTY", { evidence_id: evidence_id }, source_id: "M1")
    refused!("loss_register", 422, "EVIDENCE_STALE", { check_id: check_id }, source_ref: "L1", counted_qty: "2")
  end

  test "R-06 the manager names who looks into a shortage; a number that is no user of the pair is refused" do
    shortage!
    login_as "demo-manager"
    xpage(case_id: case_id)
    assert_equal [case_id.to_s, order_line.to_s], %w[case_id outbound_line_id].map { |f| xvalue("assign", f) }
    assert_includes css_select("#exceptions_assign_assignee_id_hint").text, "#{@users['demo-operator']} demo-operator"
    refused!("assign", 422, "ASSIGNEE", { case_id: case_id }, source_id: "A0", assignee_id: "999999")
    refused!("assign", 400, "ID", { case_id: case_id }, source_id: "A0", assignee_id: "kim")
    refused!("assign", 422, "CASE_CLOSED", { case_id: case_id }, source_id: "A0", assignee_id: @users["demo-operator"], case_id: "999999")
    xdo!("assign", { case_id: case_id }, source_id: "A1", assignee_id: @users["demo-operator"])
    assert_equal ["피킹 부족", "10.000", "10.000", "대기", @users["demo-operator"].to_s, "demo-operator"], cells("cases").first.values_at(1, 4, 5, 6, 7, 8)
    xdo!("assign", { case_id: case_id }, source_id: "A2", assignee_id: @users["demo-viewer"])
    assert_equal ["demo-viewer"], cells("cases").map(&:last)
  end

  test "R-07 the same request again changes nothing; the same key with other content is refused" do
    failed!
    once!("task_cancel", { task_line_id: pick_line }, { cancel_qty: "9" }, source_id: "T1", cancel_qty: "10")
    once!("deallocate", { commitment_id: allocated_id }, { release_qty: "1" }, source_id: "D1")
    once!("unreserve", { commitment_id: reserved_id }, { release_qty: "1" }, source_id: "U1")
    once!("loss_register", { check_id: check_id }, { counted_qty: "1" }, source_ref: "L1", counted_qty: "3")
    login_as "demo-manager"
    xdo!("count_approve", { evidence_id: evidence_id })
    login_as "demo-operator"
    once!("loss_confirm", { evidence_id: evidence_id }, { source_id: "M2" }, source_id: "M1")
    login_as "demo-manager"
    once!("dispose", { check_id: check_id }, { disposition: "PASS" }, source_id: "Q1", disposition: "DAMAGE")
    once!("assign", { case_id: case_id }, { assignee_id: @users["demo-viewer"] }, source_id: "A1", assignee_id: @users["demo-operator"])
    assert_invariants_clean
  end

  test "R-08 a check number of an owner without a role answers like a missing one" do
    failed!
    xdo!("loss_register", { check_id: check_id }, source_ref: "L1", counted_qty: "2")
    check, evidence = check_id, evidence_id
    db = ActiveRecord::Base.connection
    db.execute("INSERT OR IGNORE INTO party (party_id) VALUES (2)")
    Rails.configuration.x.wms.account_admins = [[Wms::DevLogin::ISSUER, "demo-admin"]]
    admin = Wms::Sql.value("SELECT user_id FROM wms_user WHERE subject='demo-admin'").to_i
    eve = Wms::UserAdmin.create_user!(admin, issuer: Wms::DevLogin::ISSUER, subject: "eve")
    db.execute("INSERT INTO scope_grant(user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) SELECT #{eve},1,2,role_code,valid_from,granted_by FROM scope_grant WHERE user_id=#{@users['demo-operator']} AND role_code IN ('COUNTER','LOSS_EXECUTOR')")
    login_as "eve"
    [999_999, check].each { |id| refused!("loss_register", 404, "NOT_FOUND", {}, source_ref: "E1", check_id: id, counted_qty: "1") }
    [999_999, evidence].each { |id| refused!("loss_confirm", 404, "NOT_FOUND", {}, source_id: "E2", effective_date: "2026-12-15", evidence_id: id) }
  end

  # The demo masters have one storage location; the second one is added here.
  test "R-09 stock collected from two storage slices cannot be settled as wrongly picked; the way the message names works" do
    ActiveRecord::Base.connection.execute("INSERT INTO location (location_id,warehouse_id,location_type) VALUES (4,1,'STORAGE')")
    login_as "demo-operator"
    step_01_to_05!
    [["TP1", "2", "60"], ["TP2", "4", "30"]].each do |no, location, amount|
      get putaway_form_path("task"), headers: MODERN
      from, line, user = %w[from_slice_id receipt_line_id assigned_user_id].map { |f| css_select("#putaway_task_#{f}").first["value"] }
      putaway("task", { warehouse_id: "1", owner_id: "1", task_no: no, assigned_user_id: user, receipt_line_id: line, from_slice_id: from, to_location_id: location, request_qty: amount })
      putaway("execute", { source_id: "PA-#{no}", effective_date: "2026-12-15", task_line_id: Wms::Sql.value("SELECT max(task_line_id) FROM warehouse_task_line"), move_qty: amount })
    end
    storage = [2, 4].map { |l| Wms::Sql.value("SELECT slice_id FROM stock_slice WHERE location_id=? AND on_hand_qty>0", l) }
    do!("order")
    do!("reserve", "80")
    storage.zip(%w[60 20], %w[1 2]).each do |slice, amount, n|
      post_step("allocate", amount, "AL-#{n}", slice_id: slice)
      assert_response :see_other, alert_text
      post_step("pick_task", amount, "TK#{n}", from_slice_id: slice, commitment_id: Wms::Sql.value("SELECT commitment_id FROM stock_commitment WHERE slice_id=? AND commitment_stage='ALLOCATED'", slice))
      assert_response :see_other, alert_text
      post_step("pick_execute", amount, "PK-#{n}", task_line_id: pick_line)
      assert_response :see_other, alert_text
    end
    do!("check", "75", "5")
    login_as "demo-manager"
    refused!("dispose", 422, "AMBIGUOUS_ORIGIN", { check_id: check_id }, source_id: "Q1", disposition: "WRONG_PICK")
    xdo!("dispose", { check_id: check_id }, source_id: "Q2", disposition: "PASS")
    xdo!("pick_return", { commitment_id: picked_id }, source_id: "PR1", slice_id: storage.last, return_qty: "5")
    assert_equal [0, 15, 75], storage.map { |s| Wms::Sql.value("SELECT on_hand_qty FROM stock_slice WHERE slice_id=?", s).to_i } << location_qty("STAGING")
    assert_invariants_clean
  end
end
