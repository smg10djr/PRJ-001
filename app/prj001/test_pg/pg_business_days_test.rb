# DAY-01 (ADR-DEV-026) on PostgreSQL: the close command against a running stock command and against another close.
require "minitest"
require_relative "pg_concurrency_support"
require_relative "../test/full_lab"

class PgBusinessDaysTest < Minitest::Test
  include PgTestDatabase
  include PgConcurrency
  include BusinessEngine
  DAY = "2026-12-15"
  ALLOW = ->(*) { true }

  def setup
    super
    @db.execute("ALTER DATABASE #{@pg_db} SET lock_timeout = '#{TIMEOUT}s'")
    ActiveRecord::Base.connection_pool.disconnect!
    @db = ActiveRecord::Base.connection
    @lab = FullLab.new
    (1..9).each { |i| @lab.results[i] = @lab.execute_step(i) }
  end

  def close(key, policy = ALLOW, confirm: 0)
    Executor.call("DAY_CLOSE", { request_key: key, expected_day: DAY, confirm_open_work: confirm }, authorize: policy)
  end

  def reserve(key, policy)
    Executor.call("STOCK_RESERVE", { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: @lab.results[9]["line_ids"].first, reserve_qty: 80 },
                  authorize: policy, business_day: DAY)
  end

  def days = BePeriod.order(:business_day).pluck(:business_day, :status).map { |d, s| [d.to_s, s] }

  # The close waits for the reservation and then counts it: work that started before the close is never missed.
  def test_close_waits_and_sees_the_command_it_waited_for
    gate = GatePolicy.new
    s1 = session { reserve("R1", gate) }
    gate.wait_at_gate
    s2 = session { close("C1") }
    assert_match(/be_period/, wait_blocked(s2.pid, by: s1.pid))
    gate.release!
    assert_equal :ok, reason(s1.result)
    assert_equal "OPEN_WORK", reason(s2.result)
    assert_equal [[DAY, "OPEN"]], days
    assert_equal 1, close("C2", confirm: 1)["open_work"]["outbound"]
  end

  def test_two_closes_and_a_command_behind_the_close
    gate = GatePolicy.new
    s1 = session { close("C1", gate) }
    gate.wait_at_gate
    s2 = session { close("C2") }
    wait_blocked(s2.pid, by: s1.pid)
    s3 = session { reserve("R1", ALLOW) }
    wait_blocked(s3.pid, by: [s1.pid, s2.pid])
    gate.release!
    assert_equal :ok, reason(s1.result)
    assert_equal "DAY_CHANGED", reason(s2.result)
    assert_equal "CLOSED", reason(s3.result)
    assert_equal [[DAY, "CLOSED"], ["2026-12-16", "OPEN"]], days
  end

  def test_same_key_sent_twice_at_once_closes_one_day
    gate = GatePolicy.new
    s1 = session { close("C1", gate) }
    gate.wait_at_gate
    s2 = session { close("C1") }
    wait_blocked(s2.pid, by: s1.pid)
    gate.release!
    assert_equal s1.result, s2.result
    assert_equal :ok, reason(s2.result)
    assert_equal [[DAY, "CLOSED"], ["2026-12-16", "OPEN"]], days
  end

  def test_two_openings_of_the_first_day_open_it_once
    BePeriod.delete_all
    today = Date.current.iso8601
    gate = GatePolicy.new
    open = ->(key, policy) { Executor.call("DAY_OPEN", { request_key: key, open_until: today }, authorize: policy) }
    s1 = session { open.call("O1", gate) }
    gate.wait_at_gate
    s2 = session { open.call("O2", ALLOW) }
    wait_blocked(s2.pid, by: s1.pid)
    gate.release!
    assert_equal :ok, reason(s1.result)
    assert_equal "DAY_CHANGED", reason(s2.result)
    assert_equal [[today, "OPEN"]], days
  end
end
