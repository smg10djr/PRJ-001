require "minitest/autorun"
require_relative "../full_setup"

class Pilot06UnreserveConflictTest < Minitest::Test
  include FullSetup
  include BusinessEngine

  def setup
    boot_lab
    sql("15_count_evidence")
    sql("16_auth")
    @lab.run(10)
    @line = @lab.results[9]["line_ids"].first
  end

  def teardown
    refresh_models
  end

  def unreserve(key, qty)
    @lab.issue("STOCK_UNRESERVE", {
      request_key: key,
      source_id: key,
      effective_date: "2026-12-15",
      outbound_line_id: @line,
      release_qty: qty
    })
  end

  def check_state(reserved, available)
    assert_equal 90, StockSlice.sum(:on_hand_qty)
    assert_equal reserved, StockCommitment.where(outbound_line_id: @line).sum(:open_qty)
    assert_equal reserved, StockAvailCtrl.first.unalloc_reserved_qty
    assert_equal available, VAvailability.first.raw_available
    assert_equal 0, OutboundLine.find(@line).cancelled_qty
  end

  def snapshot
    @db.tables.sort.map do |t|
      [t, @db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]
    end
  end

  def test_same_key_different_qty_conflicts_and_other_key_still_works
    check_state(80, 10)

    response = unreserve("P06-A", 30)
    refute_nil response["event_id"]
    check_state(50, 40)

    before = snapshot

    error = assert_raises(BusinessEngine::Error) { unreserve("P06-A", 31) }
    assert_equal "REQUEST_CONFLICT", error.message
    check_state(50, 40)
    assert_equal before, snapshot

    unreserve("P06-B", 20)
    check_state(30, 60)
  end
end
