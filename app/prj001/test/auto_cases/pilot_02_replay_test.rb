require "minitest/autorun"
require_relative "../full_setup"

class Pilot02ReplayTest < Minitest::Test
  include FullSetup
  include BusinessEngine

  def setup
    boot_lab
    sql("15_count_evidence")
    sql("16_auth")
    @lab.run(9)
    @line_id = @lab.results[9]["line_ids"].first
  end

  def teardown
    refresh_models
  end

  def assert_state(reserved, available, label)
    assert_equal 90, StockSlice.sum(:on_hand_qty), "#{label}: on hand"
    assert_equal reserved, StockCommitment.sum(:open_qty), "#{label}: total reserved"
    assert_equal reserved,
                 StockCommitment.where(outbound_line_id: @line_id).sum(:open_qty),
                 "#{label}: line reserved"
    assert_equal available,
                 VAvailability.find_by!(warehouse_id: 1, owner_id: 1, product_id: 1).raw_available,
                 "#{label}: available"
  end

  def reserve(qty, key, source)
    @lab.step(10, outbound_line_id: @line_id, reserve_qty: qty,
                  request_key: key, source_id: source)
  end

  def snapshot
    @db.tables.sort.map do |t|
      [t, @db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]
    end
  end

  def test_late_replay_and_key_conflict
    assert_state(0, 90, "initial")

    first = reserve(30, "P02-A", "P02-S1")
    refute_nil first
    assert_state(30, 60, "after A")

    reserve(20, "P02-B", "P02-S2")
    assert_state(50, 40, "after B")

    before = snapshot

    replay = reserve(30, "P02-A", "P02-S1")
    assert_equal first, replay
    assert_state(50, 40, "after replay")
    assert_equal before, snapshot, "replay must not change any table"

    error = assert_raises(BusinessEngine::Error) do
      reserve(31, "P02-A", "P02-S1")
    end
    assert_equal "REQUEST_CONFLICT", error.message
    assert_state(50, 40, "after conflict")
    assert_equal before, snapshot, "conflict must not change any table"
  end
end
