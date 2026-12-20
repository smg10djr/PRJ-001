# SV-05/SV-06 independent review (Claude): PostgreSQL counterexamples. Needs DATABASE_URL (superuser; creates and drops prj001_t_* databases).
#   cd app/prj001; DATABASE_URL=postgres://postgres@localhost:5433/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/review_sv05_06/counterexamples_pg_test.rb --seed 1234
# Lab objects only (lab_sv06_*). Nothing here edits the engine, DDL or the SV-06 lab code. Not part of bin/check.rb (cx_* pins a problem).
require "minitest/autorun"
require_relative "../../prj001/test_pg/pg_concurrency_support"
require_relative "../../prj001/test/full_lab"
require_relative "../sql_verification/sv06/close06"

class ReviewSv0506PgTest < Minitest::Test
  include PgTestDatabase
  include BusinessEngine
  Close = Sv06::Close
  D1 = "2026-12-15"

  def setup
    super
    Sv06.install(@db)
  end

  def lab = @lab ||= FullLab.new
  def run_to(n) = (1..n).each { |i| lab.results[i] = lab.execute_step(i) }

  # FIXED-02 (review R-01, fixed in sv06/recon06.rb resolve_diffs!). The re-check used the :keys scope, which only visits keys that have an
  # event, so a NO_HISTORY difference was "resolved" without any fix and the day then closed over the unexplained key. It now re-checks with
  # the :full scope. Before the fix this test observed resolved=1, open_after=0 and Close.close! => :closed.
  def test_fixed_02_resolve_diffs_keeps_a_no_history_key_open_until_it_is_really_fixed
    run_to(20)
    Product.create!(product_id: 2)
    # a current value no history explains, on a key that has no event at all: a direct insert with a non-zero quantity
    @db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id,unalloc_reserved_qty) VALUES (1,1,2,2)")
    full = Sv06.reconcile(@db, nil, scope: :full)
    assert_equal ["NO_HISTORY"], full.select { |r| r[0] == "U" && r[3] == 2 }.map(&:last)
    Sv06.record_diffs(@db, full, nil, "review")
    assert_equal 0, Sv06.resolve_diffs!(@db, correction_event_id: 1), "not fixed: must stay OPEN even with an event id"
    assert_equal 1, Sv06.open_diffs(@db)
    assert_equal "OPEN_DISCREPANCY", assert_raises(Close::Refused) { Close.close!(@db, D1) }.reason
    @db.execute("UPDATE stock_avail_ctrl SET unalloc_reserved_qty = 0 WHERE product_id = 2") # stands for the approved correction taking effect
    assert_equal 1, Sv06.resolve_diffs!(@db, correction_event_id: 1)
    assert_equal :closed, Close.close!(@db, D1).first
  end
end
