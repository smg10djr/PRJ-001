require "test_helper"
require_relative "exceptions_screen_test"

# SHORT-01 R16 (ADR-DEV-032): releasing a reservation that had resolved a shortage shows the case again.
class Ui::ShortageReopenScreenTest < Ui::ExceptionsScreenTest
  def self.runnable_methods = super.select { |name| public_instance_methods(false).map(&:to_s).include?(name) }

  def case_id = Wms::Sql.value("SELECT max(case_id) FROM shortage_entry").to_i
  def reserved_id = Wms::Sql.value("SELECT max(commitment_id) FROM stock_commitment WHERE commitment_stage='UNALLOCATED'").to_i
  def cells(section) = css_select("#exceptions_#{section}_section ~ * tbody tr").map { |tr| tr.css("th,td").map { |c| c.text.strip } }

  test "R16 the screen names the reopened case and lists it again, on the exception screen and the home screen" do
    shortage!
    approved_count!("20") # all found: the slice is free again
    xdo!("count_confirm", { evidence_id: evidence_id }, source_id: "CC1")
    do!("reserve", "10", "RS-9")
    xpage
    assert_empty cells("cases")
    xdo!("unreserve", { commitment_id: reserved_id }, source_id: "U1", release_qty: "4")
    assert_match(/예약을 해제했습니다.*해소했던 부족 건 #{case_id}번을 다시 열었습니다/, notice)
    assert_equal [[case_id.to_s, "10.000", "4.000"]], cells("cases").map { |row| row.values_at(0, 4, 5) }
    get "/ui", headers: MODERN
    assert_match(/4개 미해결/, response.body)
    assert_invariants_clean
  end
end
