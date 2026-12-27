require "test_helper"
require_relative "exceptions_screen_test"

# SHORT-01 R16 (ADR-DEV-032): releasing a reservation that had resolved a shortage shows the case again.
class Ui::ShortageReopenScreenTest < Ui::ExceptionsScreenTest
  def self.runnable_methods = super.select { |name| public_instance_methods(false).map(&:to_s).include?(name) }

  def case_id = Wms::Sql.value("SELECT max(case_id) FROM shortage_entry").to_i

  test "R16 the screen names the reopened case and lists it again, on the exception screen and the home screen" do
    shortage!
    approved_count!("20") # all found: the slice is free again
    xdo!("count_confirm", { evidence_id: evidence_id }, source_id: "CC1")
    do!("reserve", "10", "RS-9")
    assert_empty xlist("short")
    xdo!("unreserve", { outbound_line_id: order_line }, source_id: "U1", release_qty: "4")
    assert_match(/예약을 해제했습니다.*해소했던 부족 건 #{case_id}번을 다시 열었습니다/, notice)
    assert_equal [["피킹 부족", "미해결", "10"]], xlist("short").map { |row| row.values_at(0, 5, 7) }, "the list shows the reported quantity"
    get "/ui/exceptions?line=c#{case_id}", headers: MODERN
    assert_includes css_select("#exceptions_panel").text.squish, "미해결 4", "the panel shows what is left"
    get "/ui/exceptions?line=c#{case_id}&view=log", headers: MODERN
    assert_equal ["실사 #{evidence_id} 확정됨", "부족 다시 열림", "다시 예약", "피킹 부족"], css_select("#exceptions_panel ol li span.font-medium").map { |verb| verb.text.strip }, "the history tab names every action"
    get "/ui", headers: MODERN
    assert_match(/4개 미해결/, response.body)
    assert_invariants_clean
  end
end
