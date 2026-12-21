require "minitest/autorun"
require_relative "../full_setup"

class Test04FullReleaseTest < Minitest::Test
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

  def values
    [
      StockSlice.sum(:on_hand_qty),
      StockCommitment.where(outbound_line_id: @line).sum(:open_qty),
      StockAvailCtrl.first.unalloc_reserved_qty,
      VAvailability.first.raw_available,
      OutboundLine.find(@line).cancelled_qty
    ]
  end

  def snapshot
    @db.tables.sort.each_with_object({}) do |name, memo|
      memo[name] = @db.select_rows("SELECT * FROM #{@db.quote_table_name(name)} ORDER BY rowid")
    end
  end

  def release(key, qty)
    @lab.issue("STOCK_UNRESERVE", {
      request_key: key,
      source_id: key,
      effective_date: "2026-12-15",
      outbound_line_id: @line,
      release_qty: qty
    })
  end

  def test_full_release_resend_and_over_release_rejected
    assert_equal [90, 80, 80, 10, 0], values

    first = release("T04-A", 80)
    refute_nil first["event_id"]
    assert_equal [90, 0, 0, 90, 0], values
    after_first = snapshot

    second = release("T04-A", 80)
    assert_equal first, second
    assert_equal after_first, snapshot
    assert_equal [90, 0, 0, 90, 0], values

    error = assert_raises(BusinessEngine::Error) { release("T04-B", 1) }
    assert_equal "POOL", error.message
    assert_equal after_first, snapshot
    assert_equal [90, 0, 0, 90, 0], values
  end
end
