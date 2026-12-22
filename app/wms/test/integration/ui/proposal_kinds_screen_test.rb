require "test_helper"
require_relative "../../support/proposal_support"

# LLM-04 screens of the inbound order, inspection and receipt proposals: LLM-T08 (what is compared) and T16 (the button
# registers once). Expected quantities are written by hand.
class Ui::ProposalKindsScreenTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }

  def open_page(row = nil) = get(row ? "/ui/proposals/#{row[:proposal_id]}" : "/ui/proposals", headers: MODERN)
  def cells(caption) = css_select("table").find { |t| t.at_css("caption").text.start_with?(caption) }.css("tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }
  def facts = css_select("#proposal_facts div").to_h { |d| [d.at_css("dt").text, d.at_css("dd").text] }
  def buttons = css_select("#proposal_actions button").map(&:text)
  def exec(sql) = ActiveRecord::Base.connection.execute(sql)

  test "T08 T16 inbound order: supplier, day and lines, then the registration" do
    exec("INSERT INTO product(product_id,product_code,base_uom,name) VALUES (2,'BX2','BOX','<script>alert(1)</script>')")
    exec("INSERT INTO be_period VALUES ('2026-12-20','OPEN')")
    row = publish("INBOUND_REGISTER", inbound_input(source_party_id: 3, effective_date: "2026-12-20", lines: [{ "product_id" => 1, "plan_base_qty" => "2.5" }, { "product_id" => 2, "plan_base_qty" => 4 }]))
    login_as "demo-operator"
    open_page(row)
    assert_response :ok
    assert_select "h1", /예정 등록 제안/
    assert_equal ["ASN-NEW", "2026-12-20", "3 공급업체", "1 W1", "1 A사(화주)"], facts.values_at("예정 문서 번호", "예정일", "거래처", "창고", "화주")
    assert_equal [["1", "NB01", "노트북", "2.500", "EA"], ["2", "BX2", "<script>alert(1)</script>", "4.000", "BOX"]], cells("예정 행")
    assert_select "[data-role=totals]", "2.500 EA · 4.000 BOX"
    refute_includes response.body, "<script>alert"
    refute_includes response.body, row[:request_key]
    assert_equal ["예정 등록 확정", "제안 취소"], buttons
    press("confirm", row[:proposal_id])
    follow_redirect!
    assert_select "#proposal_notice", /예정 등록이 완료됐습니다/
    order = Wms::Sql.one("SELECT inbound_id FROM inbound_order WHERE doc_no='ASN-NEW'")
    assert_select "#proposal_result", /예정 번호 #{order[:inbound_id]} · 예정 줄 번호 \d+, \d+ · 예정일 2026-12-20/
  end

  test "T08 an inbound order without a supplier or a day says so" do
    login_as "demo-operator"
    open_page(publish("INBOUND_REGISTER", inbound_input))
    assert_equal ["지정하지 않음", "지정하지 않음 (업무일 적용)"], facts.values_at("거래처", "예정일")
  end

  test "T04 a user with one role sees the values of that role's proposals only, and still has the menu" do
    mine = publish("RECEIPT_CONFIRM", receipt_input(prepare_receipt_basis("R", arrived_qty: 10)))
    hidden = publish("INBOUND_REGISTER", inbound_input)
    revoke!("demo-operator", "INBOUND")
    assert_equal ["AI 제안"], Wms::MenuFinder.call(@users["demo-operator"], name: "AI").pluck(:name)
    login_as "demo-operator"
    open_page
    rows = css_select("table tbody tr").map(&:text)
    assert_equal [1, 1, 0], ["SLIP-1", "권한 없음", "ASN-NEW"].map { |value| rows.count { |row| row.include?(value) } }
    open_page(mine)
    assert_equal ["입고 확정하기", "제안 취소"], buttons
    open_page(hidden)
    assert_response :forbidden
    refute_includes response.body, "ASN-NEW"
  end

  test "T08 T16 inspection: passed and failed beside what arrived, then the registration" do
    line = arrived_line("I", 10)
    engine_issue("INSPECTION_REGISTER", "PRE", [{ arrival_line_id: line, portion_no: 1, pass_qty: 2, fail_qty: 1 }])
    row = publish("INSPECTION_REGISTER", inspection_input(line, pass: "4", fail: "0.5", portion: 2))
    login_as "demo-operator"
    open_page(row)
    assert_equal [["1", "AL-I 1행", "NB01", "노트북", "LOT001", "2", "4.000", "0.500", "EA"]], cells("검수 행")
    assert_equal [["AL-I 1행", line.to_s, "10.000", "2.000", "1.000", "4.500", "2.500", "EA"]], cells("도착 대비 수량")
    assert_select "[data-role=totals]", "합격 4.000 · 불합격 0.500 EA"
    assert_equal ["검수 등록 확정", "제안 취소"], buttons
    press("confirm", row[:proposal_id])
    follow_redirect!
    assert_select "#proposal_notice", /검수 등록이 완료됐습니다/
    assert_select "#proposal_result", /검수 번호 \d+ · 업무일/
  end

  test "T08 T16 receipt: says how much stock is added, and a second press adds nothing" do
    basis = prepare_receipt_basis("R", arrived_qty: 10, pass_qty: 7)
    row = publish("RECEIPT_CONFIRM", receipt_input(basis))
    login_as "demo-operator"
    open_page(row)
    assert_equal ["SLIP-1", BUSINESS_DAY, "PR", "1"], facts.values_at("전표 번호", "적용일", "예정 문서", "입고장")
    assert_equal [["1", "AR 1행", "NB01", "노트북", "없음", "1", "4.000", "EA"]], cells("입고 확정 행")
    assert_equal [["AR 1행", basis[:inspection_id].to_s, "1", "7.000", "0.000", "4.000", "3.000", "10.000", "EA"]], cells("검수 합격 대비 수량")
    assert_select "#proposal_effect", "확정하면 입고장의 보유 재고가 4.000 EA 늘어납니다."
    assert_equal ["입고 확정하기", "제안 취소"], buttons
    2.times { press("confirm", row[:proposal_id]) }
    follow_redirect!
    assert_select "#proposal_notice", /입고 확정이 완료됐습니다/
    assert_select "#proposal_result", /입고 번호 \d+ · 입고 줄 번호 \d+/
    assert_equal 4, Wms::Sql.value("SELECT SUM(on_hand_qty) FROM stock_slice")
    assert_invariants_clean
  end

  test "T08 the list names the command and its document or slip" do
    publish("INBOUND_REGISTER", inbound_input)
    publish("INSPECTION_REGISTER", inspection_input(arrived_line("I", 10)))
    publish("RECEIPT_CONFIRM", receipt_input(prepare_receipt_basis("R", arrived_qty: 10)))
    login_as "demo-operator"
    open_page
    text = css_select("table tbody tr").map(&:text).join("\n")
    ["예정 등록", "검수 등록", "입고 확정", "ASN-NEW", "AL-I", "SLIP-1"].each { |value| assert_includes text, value }
  end

  test "T15 a used slip and a changed inspection are shown before the button is pressed" do
    basis, other = prepare_receipt_basis("R", arrived_qty: 10), prepare_receipt_basis("S", arrived_qty: 10)
    row = publish("RECEIPT_CONFIRM", receipt_input(basis))
    changed = publish("RECEIPT_CONFIRM", receipt_input(other, source_id: "SLIP-3"))
    confirm(publish("RECEIPT_CONFIRM", receipt_input(other)))
    login_as "demo-operator"
    open_page(row)
    assert_select "#proposal_blocked", /같은 전표 번호로 이미 입고를 확정했습니다/
    assert_equal ["제안 취소"], buttons
    press("confirm", row[:proposal_id])
    assert_response :conflict
    assert_select "#proposal_error", /같은 전표 번호/
    open_page(changed)
    assert_equal [["기존 확정", "검수 #{other[:inspection_id]}", "0.000", "4.000"], ["인수 전 보관", "도착 줄 #{other[:arrival_line_id]}", "10.000", "6.000"]], cells("바뀐 값")
    press("cancel", changed[:proposal_id])
    follow_redirect!
    assert_select "#proposal_notice", /등록된 내용은 없습니다/
  end
end
