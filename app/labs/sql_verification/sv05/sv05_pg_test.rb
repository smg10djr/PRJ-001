# SV-05 on PostgreSQL: D3 (candidate (c) xmin and the oldest open transaction), D4 (baseline creation overlapping open business-day commands,
# ADR-DEV-022 D4 "remaining check"). Needs DATABASE_URL (superuser; creates and drops test databases like test_pg/). Run from app/prj001:
#   DATABASE_URL=postgres://postgres@localhost:5433/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/sv05_pg_test.rb --seed 1234
# No sleep decides a verdict: ordering uses the engine's record_success! gate and pg_blocking_pids (test_pg/pg_concurrency_support.rb).
# Everything created here is lab_* (Sv03.install); engine, DDL and existing tests are unchanged.
require "minitest/autorun"
require_relative "../../../prj001/test_pg/pg_concurrency_support"
require_relative "../../../prj001/test/full_lab"
require_relative "../sv03_lab"

class Sv05PgTest < Minitest::Test
  include PgTestDatabase
  include PgConcurrency
  include BusinessEngine
  DAY = "2026-12-15"
  BASE = "2026-12-14"
  NOW = "2026-12-18 09:00:00"
  OWNER = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 }
  COMMON = { warehouse_id: 1, owner_id: 1 }.freeze

  class CaptureGate < PgConcurrency::GatePolicy
    def record_success!(resource, row, scopes)
      Sv03.capture(ActiveRecord::Base.connection, row.command_id, NOW) if resource == :command
      super
    end
  end

  def setup
    super
    @db.execute("ALTER DATABASE #{@pg_db} SET lock_timeout = '#{TIMEOUT}s'")
    @db.execute("ALTER DATABASE #{@pg_db} SET deadlock_timeout = '200ms'")
    ActiveRecord::Base.connection_pool.disconnect!
    @db = ActiveRecord::Base.connection
    Sv03.install(@db)
    @old_lock = ENV["PRJ001_PERIOD_LOCK"]
  end

  def teardown
    ENV["PRJ001_PERIOD_LOCK"] = @old_lock
    super
  end

  def lab = @lab ||= FullLab.new
  def run_to(n) = (1..n).each { |i| lab.results[i] = lab.execute_step(i) }
  def so1 = lab.results[9]["line_ids"].first
  def plain = CaptureGate.new(allow: OWNER, gate: false)
  def gated = CaptureGate.new(allow: OWNER)

  def reserve(key, qty, policy, day: DAY)
    Executor.call("STOCK_RESERVE", { request_key: key, source_id: key, effective_date: day, outbound_line_id: so1, reserve_qty: qty }, authorize: policy)
  end

  # ---------- D3: how far does the oldest open transaction push the safe horizon of candidate (c)? ----------
  # Session A is a business command held open at the gate (it has taken its xid and its locks). B runs further commands that commit.
  # While A is open: pg_snapshot_xmin stays at A's xid, so the range [h0, horizon) contains none of B's rows (they are above the horizon).
  # After A ends the horizon jumps past everything. The measured "lag" is the number of committed commands that candidate (c) cannot
  # yet return and the wall time A stayed open.
  def test_t12_01_long_open_transaction_holds_back_the_xmin_horizon
    holders = Sv03.horizon_holders(@db)
    flunk Sv03.horizon_message(holders) unless holders.empty? # pre-check (review R-02): a foreign open transaction pins the cluster-wide horizon
    ENV["PRJ001_PERIOD_LOCK"] = "share"
    run_to(9)
    Sv03.build_baseline(@db, BASE)
    h0 = Sv03.pg_horizon(@db)
    a = gated
    t_open = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    sa = session(:a) { reserve("LONG", 10, a) }
    a.wait_at_gate
    a_xid = @db.select_value("SELECT backend_xid::text::bigint FROM pg_stat_activity WHERE pid = #{sa.pid}").to_i
    refute_equal 0, a_xid, "a business command that has written holds an xid"
  # B: five committed synthetic events (autocommit, net-zero legs on slices 1 and 2) while A is still open
  cmd = @db.select_value("SELECT MIN(command_id) FROM command_receipt")
  5.times do |i|
    ev = -900_000 - i
    @db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) VALUES (#{ev},#{cmd},'b#{i}','lab','LAB','#{DAY}',now())")
    @db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{ev},1,1,1),(#{ev},2,2,-1)")
  end
  horizon = Sv03.pg_horizon(@db)
  assert_equal a_xid, horizon, "the horizon is pinned at the oldest open transaction"
  deferred = @db.select_value("SELECT COUNT(*) FROM stock_ledger WHERE event_id <= -900000 AND xmin::text::bigint > #{a_xid}").to_i
  assert_equal 10, deferred, "all ten legs of B committed after A's xid and lie above the horizon"
  assert_empty Sv03.keys_by_xmin(@db, h0, horizon) & [["SLICE", 1], ["SLICE", 2]], "candidate (c) cannot return B's keys while A is open"
  open_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t_open) * 1000).round
  a.release!
  assert_equal :ok, reason(wait_finished(sa).first)
  h1 = Sv03.pg_horizon(@db)
  assert_operator h1, :>, horizon, "once A ended the horizon moves past every committed row"
  assert_equal [["SLICE", 1], ["SLICE", 2]], Sv03.keys_by_xmin(@db, h0, h1) & [["SLICE", 1], ["SLICE", 2]], "after A ended B's keys are returned"
  puts "SV05-D3 horizon pinned at xid #{a_xid} while A stayed open #{open_ms} ms; #{deferred} later committed ledger legs (5 events) deferred; after A the horizon moved by #{h1 - horizon} xids"
end

  # ---------- D4: baseline creation overlapping an open business-day command ----------
  # Baseline = one statement that copies current balances (Sv03.build_baseline) after the cumulative check, for CLOSED days only.
  # If a command of the OPEN day is still running, its uncommitted rows are invisible to the baseline statement (READ COMMITTED) and
  # its keys are registered at its own commit: the day delta check uses effective_date > base day, so the late commit is counted once.
  def test_t12_02_baseline_while_an_open_day_command_is_in_flight
    ENV["PRJ001_PERIOD_LOCK"] = "share"
    run_to(9)
    @db.execute("UPDATE work_event SET effective_date = '#{BASE}'")
    a = gated
    sa = session(:a) { reserve("OPEN1", 25, a) } # open-day command (effective DAY) holding the gate
    a.wait_at_gate
    # baseline for BASE is built by another session while A is in flight
    sb = session(:b) { Sv03.build_baseline(ActiveRecord::Base.connection, BASE); :built }
    assert_equal :ok, reason(wait_finished(sb).first), "the baseline statement is not blocked by the open command (no lock on the stock rows it reads)"
    refute_equal 0, @db.select_value("SELECT COUNT(*) FROM lab_baseline").to_i
    a.release!
    assert_equal :ok, reason(wait_finished(sa).first)
    keys = Sv03.pending_keys(@db).group_by(&:first).transform_values { |l| l.map(&:last) }
    refute_empty keys, "A registered its keys at its own commit, after the baseline"
    assert_empty Sv03.check_keys(@db, BASE, keys), "baseline (without A) + day delta (with A) = current: A is counted exactly once"
  end

  # ---------- D4b: the same overlap when the command commits BEFORE the baseline reads but its rows are dated on the closed day ----------
  # A late-dated command (effective_date <= base day) arriving after the baseline is exactly the LATE_POSTING class of P03-04: the day
  # delta check ignores it (<= base day), the key check reports BASELINE/MISMATCH. The test pins that this is reported, not silently counted.
  def test_t12_03_late_dated_command_after_the_baseline_is_reported
    ENV["PRJ001_PERIOD_LOCK"] = "share"
    run_to(9)
    @db.execute("UPDATE work_event SET effective_date = '#{BASE}'")
    Sv03.build_baseline(@db, BASE)
    # a command dated on the closed day is refused by the engine (period CLOSED/mismatch); emulate the data-correction path with direct SQL
    @db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
                "SELECT -777000, command_id, 'late', 'lab', 'LAB', '#{BASE}', now() FROM command_receipt LIMIT 1")
    @db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (-777000,1,1,1)")
    @db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 1")
    f = Sv03.check_keys(@db, BASE, "SLICE" => [1])
    assert_equal [["SLICE", 1]], f.map { |k, i, _| [k, i] }
    assert_equal "MISMATCH", f.first[2]
  end
end
