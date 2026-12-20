require "minitest/autorun"
require_relative "../full_setup"

class Pilot03UnreserveTest < Minitest::Test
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
    @lab.issue(
      "STOCK_UNRESERVE",
      {
        request_key: key,
        source_id: key,
        effective_date: "2026-12-15",
        outbound_line_id: @line,
        release_qty: qty
      }
    )
  end

  def snapshot_all
    @db.tables.sort.map do |t|
      [t, @db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]
    end
  end

  def assert_state(step, reserved, available)
    assert_equal 90, StockSlice.sum(:on_hand_qty), "#{step}: on_hand"
    assert_equal reserved, StockCommitment.where(outbound_line_id: @line).sum(:open_qty), "#{step}: commitment open_qty"
    assert_equal reserved, StockAvailCtrl.first.unalloc_reserved_qty, "#{step}: unalloc_reserved_qty"
    assert_equal available, VAvailability.first.raw_available, "#{step}: raw_available"
    assert_equal 0, OutboundLine.find(@line).cancelled_qty, "#{step}: cancelled_qty"
  end

  def test_partial_unreserve_resend_over_release_and_full_release
    assert_state("initial", 80, 10)

    first = unreserve("P03-A", 30)
    refute_nil first["event_id"]
    assert_state("partial release", 50, 40)
    baseline = snapshot_all

    resend = unreserve("P03-A", 30)
    assert_equal first, resend
    assert_state("resend", 50, 40)
    assert_equal baseline, snapshot_all

    error = assert_raises(BusinessEngine::Error) { unreserve("P03-B", 51) }
    assert_equal "POOL", error.message
    assert_state("over release rejected", 50, 40)
    assert_equal baseline, snapshot_all

    unreserve("P03-C", 50)
    assert_state("full remaining release", 0, 90)
  end
end
