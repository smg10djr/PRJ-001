require "minitest/autorun"
require_relative "../full_setup"

class Test05SequentialReleaseTest < Minitest::Test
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

  def release(key, qty)
    @lab.issue("STOCK_UNRESERVE", {request_key: key, source_id: key, effective_date: "2026-12-15", outbound_line_id: @line, release_qty: qty})
  end

  def assert_state(label, reserved, avail)
    assert_equal 90, StockSlice.sum(:on_hand_qty), "#{label}: on_hand"
    assert_equal reserved, StockCommitment.where(outbound_line_id: @line).sum(:open_qty), "#{label}: reserved"
    assert_equal reserved, StockAvailCtrl.first.unalloc_reserved_qty, "#{label}: unalloc_reserved_qty"
    assert_equal avail, VAvailability.first.raw_available, "#{label}: available"
    assert_equal 0, OutboundLine.find(@line).cancelled_qty, "#{label}: cancelled_qty"
  end

  def test_sequential_release_and_over_release_rejected
    assert_state("initial", 80, 10)

    release("T05-A", 50)
    assert_state("after A", 30, 60)

    error = assert_raises(BusinessEngine::Error) { release("T05-B", 31) }
    assert_equal "POOL", error.message
    assert_state("after B rejected", 30, 60)

    release("T05-C", 30)
    assert_state("after C", 0, 90)
  end
end
