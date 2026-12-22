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
    assert_select "#proposal_actions form[action$='/confirm'][method=post] input[type=checkbox][name=rechecked][value='1'][required]:not([checked])", 1
    assert_equal ["도착 등록 확정", "제안 취소"], css_select("#proposal_actions button").map(&:text)

    before = snapshot
    [{}, { rechecked: "0" }, { rechecked: "" }, { rechecked: ["1"] }].each do |params|
      press("confirm", row[:proposal_id], params: params)
      assert_equal [422, "RECHECK_REQUIRED"], [response.status, code], params.inspect
      assert_equal 2, history.size
    end
    assert_equal before, snapshot
    assert_equal ["PENDING", nil], state(row)

    2.times do
      press("confirm", row[:proposal_id], params: { rechecked: "1" })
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
    arrive_directly("LATER", 1)
    press("confirm", second[:proposal_id]) # a page opened before the change, without the box
    assert_equal [422, "RECHECK_REQUIRED"], [response.status, code]
    assert_select "#proposal_error", /등록하지 않았습니다. 아래 상태를 확인하세요/
    press("confirm", second[:proposal_id], params: { rechecked: "1" })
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
end
