# SHORT-01 (ADR-DEV-032) on PostgreSQL: reopen after a release (R01, R03) and the REOPEN constraints (R17).
require "minitest"
require_relative "pg_support"
require_relative "../test/full_lab"

class PgShortageReopenTest < Minitest::Test
  include PgTestDatabase
  include BusinessEngine
  DAY = "2026-12-15"
  K = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze
  ALLOW = ->(_, s) { s == K }

  def lab = @lab ||= FullLab.new
  def order_id = lab.results[9]["line_ids"].first

  def command(code, key, policy: nil, **params)
    Executor.call(code, { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: order_id }.merge(params),
                  authorize: ALLOW, partial_policy: policy)
  end

  def test_release_reopens_the_case_and_the_row_is_constrained
    (1..9).each { |i| lab.results[i] = lab.execute_step(i) }
    hold = lab.issue("STOCK_HOLD", { request_key: "h", source_id: "h", effective_date: DAY, slice_id: 2, hold_qty: 20, hold_reason: "QA" })
    id = command("STOCK_RESERVE", "partial", policy: ->(s, line) { s[:owner_id] == 1 && line > 0 }, reserve_qty: 80).fetch("case_id")
    lab.issue("RELEASE_HOLD", { request_key: "rel", source_id: "rel", effective_date: DAY, hold_id: hold["hold_id"] })
    command("STOCK_RESERVE", "secure", reserve_qty: 10)
    result = command("STOCK_UNRESERVE", "un", release_qty: 4)
    assert_equal [id], result["reopened_case_ids"]
    row = VShortageStatus.find(id)
    assert_equal [BigDecimal("4"), BigDecimal("4")], [row.unresolved_qty, row.reopened_qty]
    assert_clean_views

    spare = WorkEvent.where.not(event_id: ShortageEntry.select(:event_id)).minimum(:event_id)
    insert = lambda do |case_id, qty|
      @db.execute("INSERT INTO shortage_entry(case_id,event_id,outbound_line_id,action,qty) VALUES (#{case_id},#{spare},#{order_id},'REOPEN',#{qty})")
    end
    assert_raises(ActiveRecord::StatementInvalid) { insert.call(spare, 1) }
    assert_raises(ActiveRecord::StatementInvalid) { insert.call(id, 0) }
    insert.call(id, 1)
  end
end
