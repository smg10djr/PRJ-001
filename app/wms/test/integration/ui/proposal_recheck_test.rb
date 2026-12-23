require "test_helper"
require_relative "../../support/proposal_support"

# LLM-05 follow-up: a notice sent again under another document number looks like a partial arrival to the server, so the
# screen shows what is already registered and the person confirms a second time.
class Ui::ProposalRecheckTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include ProposalSupport

  setup do
    setup_proposals!
    login_as "demo-operator"
  end

  def open_page(row) = get("/ui/proposals/#{row[:proposal_id]}", headers: MODERN)
  def code = css_select("#proposal_error .badge").first&.text
  def history = css_select("#proposal_recheck tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }

  test "the first arrival of a plan line needs no second look" do
    row = propose
    open_page(row)
    assert_select "#proposal_recheck", 0
    assert_select "#proposal_actions input[type=checkbox]", 0
    press("confirm", row[:proposal_id])
    assert_response :see_other
    assert_equal 30, arrived
  end

  test "a repeated notice shows the earlier arrivals and registers only with the box checked" do
    arrive_directly("A", 30)
    engine_issue("ARRIVAL_REGISTER", "NOLOT", [{ inbound_line_id: @plan_line, actual_product_id: 1, lot_id: nil, arrived_base_qty: "2.5" }], doc_no: "DIR-B", dock_location_id: 1)
    other = engine_issue("INBOUND_REGISTER", "PLAN2", [{ product_id: 1, plan_base_qty: 9 }], doc_no: "ASN-2").first
    engine_issue("ARRIVAL_REGISTER", "OTHER", [{ inbound_line_id: other, actual_product_id: 1, lot_id: 1, arrived_base_qty: 7 }], doc_no: "DIR-OTHER", dock_location_id: 1)
    row = propose("AGAIN")
    open_page(row)
    assert_equal [["ASN-DEMO-01 1행", "DIR-B 1행", "없음", "2.500", "EA"], ["ASN-DEMO-01 1행", "DIR-A 1행", "LOT001", "30.000", "EA"]], history.map { |r| r.values_at(0, 1, 3, 4, 5) }
    # stored in UTC, shown in the zone of the other times of the page
    stored = Wms::Sql.value("SELECT arrived_at FROM arrival WHERE doc_no='DIR-A'")
    assert_equal ActiveSupport::TimeZone["UTC"].parse(stored.to_s).in_time_zone.strftime("%Y-%m-%d %H:%M"), history.last[2]
    assert_select "#proposal_recheck .alert-warning", /제안을 취소하세요/
    assert_select "#proposal_actions form[action$='/confirm'][method=post] input[type=checkbox][name=rechecked][value='#{box_of(row)}'][required]:not([checked])", 1
    assert_equal ["도착 등록 확정", "제안 취소"], css_select("#proposal_actions button").map(&:text)

    before = snapshot
    [{}, { rechecked: "0" }, { rechecked: "" }, { rechecked: "1" }, { rechecked: [box_of(row)] }, { rechecked: Wms::Proposals.recheck_code({}) }].each do |params|
      press("confirm", row[:proposal_id], params: params)
      assert_equal [422, "RECHECK_REQUIRED"], [response.status, code], params.inspect
      assert_equal 2, history.size
    end
    assert_equal before, snapshot
    assert_equal ["PENDING", nil], state(row)

    box = box_of(row)
    2.times do
      press("confirm", row[:proposal_id], params: { rechecked: box })
      assert_response :see_other
    end
    assert_equal ["CONFIRMED", nil], state(row)
    assert_equal BigDecimal("69.5"), arrived
    open_page(row)
    assert_select "#proposal_recheck", 0
    press("confirm", row[:proposal_id]) # the replay of a finished proposal registers nothing and asks nothing
    assert_response :see_other
    assert_equal BigDecimal("69.5"), arrived
    assert_invariants_clean
  end

  test "an arrival after the proposal is a changed basis, checked or not, never a silent second registration" do
    first = propose
    arrive_directly("LATE", 30)
    open_page(first)
    assert_select "#proposal_recheck", 0
    assert_select "#proposal_changes", 1
    press("confirm", first[:proposal_id])
    assert_equal [409, "PROPOSAL_CHANGED"], [response.status, code]

    second = propose("002", qty: "5")
    box = box_of(second)
    arrive_directly("LATER", 1)
    press("confirm", second[:proposal_id]) # a page opened before the change, without the box
    assert_equal [422, "RECHECK_REQUIRED"], [response.status, code]
    assert_select "#proposal_error", /등록하지 않았습니다. 아래 상태를 확인하세요/
    press("confirm", second[:proposal_id], params: { rechecked: box })
    assert_equal [409, "PROPOSAL_CHANGED"], [response.status, code]
    assert_equal %w[CANCELLED BASIS_CHANGED], state(second)
    assert_equal 31, arrived
  end

  test "an ended proposal keeps its own reason and a lost permission is a refusal with nothing shown" do
    arrive_directly("A", 10)
    late, gone, denied = %w[1 2 3].map { |tag| propose(tag, qty: "1") }
    cancel(gone)
    press("confirm", gone[:proposal_id])
    assert_equal [409, "PROPOSAL_CANCELLED"], [response.status, code]
    at_ms(late[:expires_at]) { press("confirm", late[:proposal_id]) }
    assert_equal [410, "PROPOSAL_EXPIRED"], [response.status, code]
    revoke!("demo-operator", "INBOUND")
    press("confirm", denied[:proposal_id])
    assert_equal [403, "DENIED"], [response.status, code]
    refute_includes response.body, "DIR-A"
    assert_equal 10, arrived
  end

  test "a plan line with many arrivals does not push out those of another line, and the cut is named" do
    busy = engine_issue("INBOUND_REGISTER", "PLAN2", [{ product_id: 1, plan_base_qty: 90 }], doc_no: "ASN-2").first
    arrive_directly("SAME", 30)
    12.times { |i| engine_issue("ARRIVAL_REGISTER", "B#{i}", [{ inbound_line_id: busy, actual_product_id: 1, lot_id: 1, arrived_base_qty: 1 }], doc_no: format("BUSY-%02d", i), dock_location_id: 1) }
    line = ->(plan, qty) { { "inbound_line_id" => plan, "actual_product_id" => 1, "lot_id" => 1, "arrived_base_qty" => qty } }
    row = propose("AGAIN", lines: [line.(busy, "1"), line.(@plan_line, "30")])
    reads = 0
    count = ->(*, payload) { reads += 1 if payload[:sql].include?("ROW_NUMBER()") }
    ActiveSupport::Notifications.subscribed(count, "sql.active_record") { open_page(row) }
    assert_equal 1, reads
    assert_equal ["DIR-SAME 1행", *11.downto(2).map { |i| format("BUSY-%02d 1행", i) }].sort, history.map { |r| r[1] }.sort
    assert_equal "BUSY-11 1행", history.find { |r| r[0] == "ASN-2 1행" }[1]
    assert_select "#proposal_recheck caption", "이미 등록된 도착 (예정 줄마다 최근 10건만 표시: ASN-2 1행 모두 12건)"
  end

  def reasons = css_select("#proposal_recheck [data-recheck]").map { |div| div["data-recheck"] }
  def warning(reason) = css_select("#proposal_recheck [data-recheck=#{reason}]").text.squish

  # Without the box nothing is registered, with it the proposal is.
  def assert_needs_box(row)
    before = snapshot
    box = box_of(row)
    press("confirm", row[:proposal_id])
    assert_equal [422, "RECHECK_REQUIRED"], [response.status, code]
    assert_select "#proposal_actions input[name=rechecked][required][value='#{box}']", 1
    assert_equal before, snapshot
    press("confirm", row[:proposal_id], params: { rechecked: box })
    assert_response :see_other
    assert_equal ["CONFIRMED", nil], state(row)
  end

  test "equal lines are named by number; a line that differs in one field is not one of them" do
    line = arrival_input["lines"].first
    row = propose(lines: [line, line.merge("arrived_base_qty" => "5"), line.merge("arrived_base_qty" => 30), line.merge("arrived_base_qty" => "5.0"), line.merge("arrived_base_qty" => "1")])
    open_page(row)
    assert_equal ["same_line"], reasons
    assert_match "똑같은 행이 있습니다: 1, 3행 / 2, 4행.", warning("same_line")
    assert_needs_box(row)
    assert_equal 71, arrived
  end

  test "equal lines of an order and of a receipt ask as well" do
    order = publish("INBOUND_REGISTER", inbound_input(lines: inbound_input["lines"] * 2))
    open_page(order)
    assert_equal ["same_line"], reasons
    assert_needs_box(order)
    basis = prepare_receipt_basis("R", arrived_qty: 10, pass_qty: 8)
    receipt = publish("RECEIPT_CONFIRM", receipt_input(basis, lines: receipt_input(basis)["lines"] * 2))
    open_page(receipt)
    assert_equal ["same_line"], reasons
    assert_needs_box(receipt)
    assert_invariants_clean
  end

  test "a line without a lot asks only when its product has a registered lot" do
    ActiveRecord::Base.connection.execute("INSERT INTO product(product_id,product_code,base_uom,name) VALUES (2,'PLAIN','EA','LOT 없는 상품')")
    plain = engine_issue("INBOUND_REGISTER", "PLAN2", [{ product_id: 2, plan_base_qty: 5 }], doc_no: "ASN-2").first
    line = arrival_input["lines"].first
    other = { "inbound_line_id" => plain, "actual_product_id" => 2, "lot_id" => nil, "arrived_base_qty" => "2" }
    free = propose("FREE", lines: [line, other])
    open_page(free)
    assert_empty reasons
    row = propose("NOLOT", lines: [line, other, line.merge("lot_id" => nil)])
    open_page(row)
    assert_equal ["no_lot"], reasons
    assert_match(/\A.*3행은 LOT 없이 제안되었지만/, warning("no_lot"))
    refute_match(/2행|LOT001/, warning("no_lot"))
    assert_needs_box(row)
  end

  test "an order equal to a registered one shows it, whatever the line order; a partial match does not" do
    orders = { "SAME" => [[1, 5], [1, 7]], "TURNED" => [[1, 7], [1, 5]], "MORE" => [[1, 5], [1, 7], [1, 1]], "LESS" => [[1, 5]], "TWICE" => [[1, 5], [1, 5]], "QTY" => [[1, 5], [1, "7.001"]] }
    orders.each { |doc, lines| engine_issue("INBOUND_REGISTER", doc, lines.map { |product, qty| { product_id: product, plan_base_qty: qty } }, doc_no: doc) }
    engine_issue("INBOUND_REGISTER", "PARTY", [{ product_id: 1, plan_base_qty: 5 }, { product_id: 1, plan_base_qty: 7 }], doc_no: "PARTY", source_party_id: 3)
    db = ActiveRecord::Base.connection # the same content of another owner is never shown
    db.execute("INSERT OR IGNORE INTO party(party_id) VALUES (2)")
    db.execute("INSERT INTO inbound_order(inbound_id,warehouse_id,owner_id,doc_no,inbound_type) VALUES (9001,1,2,'THEIRS','PURCHASE')")
    db.execute("INSERT INTO inbound_line(inbound_line_id,inbound_id,line_no,product_id,plan_base_qty) VALUES (9002,9001,1,1,5),(9003,9001,2,1,7)")
    lines = [5, 7].map { |qty| { "product_id" => 1, "plan_base_qty" => qty } }
    found = ->(row) { open_page(row).then { css_select("#proposal_recheck tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } } } }
    row = publish("INBOUND_REGISTER", inbound_input(lines: lines))
    assert_equal [%w[PARTY 공급업체], ["TURNED", "지정하지 않음"], ["SAME", "지정하지 않음"]], found.(row)
    assert_equal ["same_order"], reasons
    db.execute("UPDATE inbound_order SET source_party_id=1 WHERE doc_no='SAME'") # another supplier is another order
    supplied = publish("INBOUND_REGISTER", inbound_input(doc_no: "ASN-S", lines: lines, source_party_id: 3))
    assert_equal %w[PARTY TURNED], found.(supplied).map(&:first)
    assert_needs_box(supplied)
    db.execute("INSERT OR IGNORE INTO warehouse(warehouse_id) VALUES (2)")
    db.execute("UPDATE inbound_order SET warehouse_id=2 WHERE doc_no IN ('SAME','TURNED','PARTY')") # another warehouse
    db.execute("UPDATE inbound_line SET plan_base_qty=0.1+0.2 WHERE inbound_id=(SELECT inbound_id FROM inbound_order WHERE doc_no='LESS')") # 0.30000000000000004
    assert_equal ["ASN-S"], found.(publish("INBOUND_REGISTER", inbound_input(doc_no: "ASN-W", lines: lines))).map(&:first)
    assert_equal ["LESS"], found.(publish("INBOUND_REGISTER", inbound_input(doc_no: "ASN-D", lines: [{ "product_id" => 1, "plan_base_qty" => "0.3" }]))).map(&:first)
    assert_empty found.(publish("INBOUND_REGISTER", inbound_input(doc_no: "ASN-N", lines: [{ "product_id" => 1, "plan_base_qty" => "5.001" }])))
  end

  test "two waiting orders with the same content: the second asks once the first is registered, also from an old page" do
    first, second = %w[ASN-A ASN-B].map { |doc| publish("INBOUND_REGISTER", inbound_input(doc_no: doc)) }
    open_page(second)
    assert_empty reasons
    confirm(first)
    press("confirm", second[:proposal_id])
    assert_equal [422, "RECHECK_REQUIRED", ["same_order"]], [response.status, code, reasons]
    assert_equal ["PENDING", nil], state(second)
  end

  test "the box covers only the warnings of its page: one that came up later is shown first" do
    row = publish("INBOUND_REGISTER", inbound_input(lines: inbound_input["lines"] * 2))
    open_page(row)
    old_box = css_select("input[name=rechecked]").first["value"]
    2.times do |i|
      engine_issue("INBOUND_REGISTER", "S#{i}", [{ product_id: 1, plan_base_qty: 5 }] * 2, doc_no: "S#{i}")
      press("confirm", row[:proposal_id], params: { rechecked: old_box })
      assert_equal [422, "RECHECK_REQUIRED", %w[same_order same_line]], [response.status, code, reasons]
      old_box = css_select("input[name=rechecked]").first["value"]
    end
    press("confirm", row[:proposal_id], params: { rechecked: old_box })
    assert_equal ["CONFIRMED", nil], state(row)
  end

  test "a second press during the first does not take the order it just made for an earlier one" do
    row = publish("INBOUND_REGISTER", inbound_input)
    real = Wms::InboundPreview.method(:rechecks)
    raced = false
    late = lambda do |*args|
      unless raced
        raced = true
        confirm(row) # the first press commits after the second one has read the proposal as pending
      end
      real.call(*args)
    end
    Wms::InboundPreview.stub(:rechecks, late) { press("confirm", row[:proposal_id]) }
    assert_response :see_other
    assert_equal [["CONFIRMED", nil], 1], [state(row), Wms::Sql.value("SELECT count(*) FROM inbound_order WHERE doc_no='ASN-NEW'")]
  end

  test "a document number taken in the meantime is named, not hidden behind the missing box" do
    row = publish("INBOUND_REGISTER", inbound_input)
    engine_issue("INBOUND_REGISTER", "TAKEN", [{ product_id: 1, plan_base_qty: 5 }], doc_no: "ASN-NEW")
    press("confirm", row[:proposal_id])
    assert_equal [422, "DOCUMENT_CONFLICT"], [response.status, code]
    assert_select "#proposal_error", /같은 문서 번호/
    assert_equal ["PENDING", nil], state(row)
  end

  test "an inspection line repeated under the next portion asks; another quantity does not" do
    line = arrived_line("I", 10)
    lines = [[1, 3], [2, 3]].map { |portion, pass| { "arrival_line_id" => line, "portion_no" => portion, "pass_qty" => pass, "fail_qty" => 0 } }
    other = publish("INSPECTION_REGISTER", inspection_input(line, lines: [lines.first, lines.last.merge("pass_qty" => 4)]))
    open_page(other)
    assert_empty reasons
    row = publish("INSPECTION_REGISTER", inspection_input(line, lines: lines))
    open_page(row)
    assert_match "검수 회차를 빼면 내용이 똑같은 행이 있습니다: 1, 2행.", warning("same_line")
    assert_needs_box(row)
  end

  test "the list of equal orders is cut at ten and says so" do
    11.times { |i| engine_issue("INBOUND_REGISTER", "S#{i}", [{ product_id: 1, plan_base_qty: 5 }], doc_no: "S#{i}") }
    open_page(publish("INBOUND_REGISTER", inbound_input))
    assert_equal ["S10", 10], [history.first.first, history.size]
    assert_select "#proposal_recheck caption", "내용이 같은 기존 예정 (최근 10건만 표시, 모두 11건)"
  end

  test "a line whose source had no unit asks on every kind of proposal, and the engine never sees the mark" do
    with = ->(input, *units) { input.merge("lines" => units.map { |unit| input["lines"].first.merge("source_unit" => unit) }) }
    order = publish("INBOUND_REGISTER", with.(inbound_input, "EA"))
    open_page(order)
    assert_empty reasons
    lines = with.(arrival_input(qty: "5"), "EA", nil)["lines"]
    lines.last["arrived_base_qty"] = "6"
    row = propose(lines: lines)
    open_page(row)
    assert_equal ["no_unit"], reasons
    assert_match(/\A.*2행은 원문에 단위가 없어/, warning("no_unit"))
    assert_needs_box(row)
    assert_equal 11, arrived
    line = arrived_line("I", 10)
    basis = prepare_receipt_basis("R", arrived_qty: 10, pass_qty: 7)
    { "INBOUND_REGISTER" => inbound_input(doc_no: "N"), "INSPECTION_REGISTER" => inspection_input(line), "RECEIPT_CONFIRM" => receipt_input(basis) }.each do |action, input|
      proposal = publish(action, with.(input, nil))
      open_page(proposal)
      assert_equal ["no_unit"], reasons, action
      assert_needs_box(proposal)
    end
    assert_invariants_clean
  end

  test "several reasons are listed with one box" do
    arrive_directly("A", 10)
    line = arrival_input(qty: "5")["lines"].first.merge("lot_id" => nil)
    row = propose(lines: [line, line])
    open_page(row)
    assert_equal %w[prior_arrival no_lot same_line], reasons
    assert_needs_box(row)
  end
end
