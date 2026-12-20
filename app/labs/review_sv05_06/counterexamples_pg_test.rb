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

  # CX-02 (review finding R-02) SV-06 resolve_diffs! re-checks a discrepancy with the :keys scope, which only visits keys that have an event.
  # A NO_HISTORY difference (a current value no history explains) belongs to a key with no event, so the re-check can never see it and
  # the difference is RESOLVED as soon as any correction event id is passed, with the quantity still wrong. The close gate OPEN_DISCREPANCY
  # then opens and the day closes over a known-bad key. T14-09 only exercises a key that has events.
  # Expected (what the documented rule says): 0 resolved while the independent full check still reports the key.
  # Observed: 1 resolved, full check still reports NO_HISTORY, close succeeds.
  def test_cx_02_resolve_diffs_resolves_a_no_history_key_without_any_fix
    run_to(20)
    Product.create!(product_id: 2)
    # a current value no history explains, on a key that has no event at all: a direct insert with a non-zero quantity
    @db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id,unalloc_reserved_qty) VALUES (1,1,2,2)")
    full = Sv06.reconcile(@db, nil, scope: :full)
    mine = full.select { |r| r[0] == "U" && r[2] == 1 && r[3] == 2 }
    assert_equal ["NO_HISTORY"], mine.map(&:last)
    Sv06.record_diffs(@db, full, nil, "review")
    open_before = Sv06.open_diffs(@db)
    resolved = Sv06.resolve_diffs!(@db, correction_event_id: 1)
    still_full = Sv06.reconcile(@db, nil, scope: :full).select { |r| r[0] == "U" && r[3] == 2 }.map(&:last)
    puts "OPEN before=#{open_before} resolved=#{resolved} full_still=#{still_full.inspect} open_after=#{Sv06.open_diffs(@db)}" if ENV["DISCOVER"] == "1"
    assert_equal 1, resolved, "OBSERVED: resolved with no fix (the documented rule says it must stay OPEN)"
    assert_equal ["NO_HISTORY"], still_full, "the independent full check still reports the key"
    assert_equal :closed, Close.close!(@db, D1).first, "OBSERVED: with the gate lifted the day closes over the unexplained key (close visits only keys with events)"
  end
end
