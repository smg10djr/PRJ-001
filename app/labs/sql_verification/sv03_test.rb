# SV-03 (SQLite, in-memory): SV-T04 capture completeness, SV-T05 claim/lease/retry logic (single session),
# SV-T06 P03-04-A R1~R6 and misses of the changed-set check. Run from app/prj001:
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv03_test.rb --seed 1234
# Multi-session verdicts are NOT made here: SV-T05 two-session tests are in sv03_pg_test.rb (PostgreSQL only).
# SV03_REPORT=1 prints the case tables used in docs/50-results/PRJ-001-SV-03-result.md.
require "minitest/autorun"
require_relative "../p03_04/verify"
require_relative "sv03_lab"
require_relative "leg_diagnostics"

REPORT = ENV["SV03_REPORT"] == "1"
ALLOW = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 && s.fetch(:product_id, 1) == 1 }
NOW = "2026-12-18 09:00:00"

# FullLab whose every command goes through the capture policy (engine untouched: only the authorize: argument differs).
class CapLab < FullLab
  attr_reader :policies

  def initialize(db, capture: true, transform: nil, business_day: nil)
    super()
    @cdb = db
    @capture = capture
    @transform = transform
    @bday = business_day
    @policies = []
  end

  def scale(v)
    return v unless @transform
    case v
    when Hash then v.to_h { |k, x| [k, k.to_s.end_with?("_qty") ? @transform.call(BigDecimal(x.to_s)).to_s("F") : scale(x)] }
    when Array then v.map { |x| scale(x) }
    else v
    end
  end

  def issue(code, input)
    policy = Sv03::CapturePolicy.new(@cdb, ALLOW, now: -> { NOW }, capture: @capture)
    @policies << policy
    BusinessEngine::Executor.call(code, scale(input), authorize: policy, business_day: @bday)
  end
end

module Sv03Helpers
  def pairs(rows) = rows.map { |k, i| [k, i.to_i] }.sort
  def changes = @db.select_rows("SELECT change_id, key_type, key_id, command_id FROM lab_change ORDER BY change_id")
  def count(t) = @db.select_value("SELECT COUNT(*) FROM #{t}").to_i
  def view_errors = %w[v_invariant_errors v_ship_errors v_inbound_errors v_restriction_errors].sum { |v| @db.select_value("SELECT COUNT(*) FROM #{v}").to_i }
  def now(plus = 0) = Time.utc(2026, 12, 18, 9, 0, 0).+(plus).strftime("%Y-%m-%d %H:%M:%S")

  # Run one command, return [expected keys from the ledger rows themselves, keys the register got for this command].
  def watch
    legs = Sv03.ledger_snapshot(@db)
    events = Sv03.event_ids(@db)
    last = @db.select_value("SELECT COALESCE(MAX(change_id),0) FROM lab_change").to_i
    yield
    expected = Sv03.keys_of_new_rows(@db, legs, events).to_a.sort
    got = @db.select_rows("SELECT key_type, key_id FROM lab_change WHERE change_id > #{last} ORDER BY change_id").map { |k, i| [k, i.to_i] }.sort
    [expected, got]
  end
end

# ---------------------------------------------------------------- SV-T04
class Sv03CaptureTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  include Sv03Helpers
  DAY = "2026-12-15"
  K = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze

  def setup
    boot_lab
    sql("15_count_evidence")
    sql("16_auth")
    Sv03.install(@db)
  end

  def teardown = refresh_models

  def cap_lab(**opts) = CapLab.new(@db, **opts)

  def run_each(lab, compare: true)
    lab.run(0) if compare
    (1..20).map do |n|
      exp, got = watch { compare ? lab.run(n) : (lab.results[n] = lab.execute_step(n)) }
      [n, exp, got]
    end
  end

  def command(code, key, **params)
    input = { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: @lab_ref.results[9]["line_ids"].first }.merge(params)
    policy = Sv03::CapturePolicy.new(@db, ALLOW, now: -> { NOW })
    Executor.call(code, input, authorize: policy)
  end

  def test_t04_01_every_ex007_step_captured_exactly_once
    rows = run_each(cap_lab)
    rows.each do |n, exp, got|
      assert_equal exp, got, "STEP #{n}: captured keys differ from the keys of the new ledger/hold rows"
      assert_equal got.uniq, got, "STEP #{n}: a key was registered twice for one command"
    end
    puts "SV-T04-01 per step: " + rows.map { |n, e, _| "#{n}:#{e.size}" }.join(" ") if REPORT
    assert_equal 0, view_errors
  end

  def test_t04_02_move_registers_both_sides
    lab = cap_lab
    lab.run(0)
    (1..7).each { |n| lab.run(n) }
    exp, got = watch { lab.run(8) }
    assert_equal exp, got
    assert_equal 2, got.count { |k, _| k == "SLICE" }, "putaway move: source and destination slices"
  end

  def test_t04_03_allocation_transition_and_hold_without_ledger_legs
    lab = cap_lab
    lab.run(0)
    (1..10).each { |n| lab.run(n) }
    exp, got = watch { lab.run(11) }
    assert_equal exp, got
    assert_includes got.map(&:first), "COMMIT"
    (12..15).each { |n| lab.run(n) }
    exp, got = watch { lab.run(16) }
    assert_equal [["HOLD", 2]], got, "STOCK_HOLD writes no ledger leg; the hold target is still registered"
    assert_equal exp, got
    exp, got = watch { (17..19).each { |n| lab.run(n) }; lab.run(20) }
    assert_equal exp, got.uniq
    assert_includes got, ["HOLD", 2], "RELEASE_HOLD registers the hold target again (new command, new row)"
  end

  def test_t04_04_cancel_family
    lab = cap_lab
    lab.run(0)
    (1..11).each { |n| lab.run(n) }
    @lab_ref = lab
    exp, got = watch { command("STOCK_DEALLOCATE", "D", commitment_id: lab.results[11]["commitment_id"], release_qty: 30) }
    assert_equal exp, got
    refute_empty got
    exp, got = watch { command("STOCK_UNRESERVE", "U", release_qty: 30) }
    assert_equal exp, got
    refute_empty got, "unreserve changes the unallocated commitment"
    assert_equal 0, view_errors
  end

  def test_t04_05_order_cancel_after_ship
    lab2 = cap_lab
    lab2.run(0)
    (1..12).each { |n| lab2.run(n) }
    lab2.results[13] = lab2.step(13, task_line_id: lab2.results[12]["line_ids"].first, pick_qty: 30)
    lab2.issue("OUTBOUND_CHECK", { warehouse_id: 1, owner_id: 1, request_key: "Q",
                                   lines: [{ commitment_id: lab2.results[13]["commitment_id"], pass_qty: 30, fail_qty: 0 }] })
    lab2.execute_step(15)
    @lab_ref = lab2
    exp, got = watch { command("OUTBOUND_CANCEL", "C", cancel_qty: 50) }
    assert_equal exp, got
    refute_empty got
  end

  def reset_db
    boot_lab
    sql("15_count_evidence")
    sql("16_auth")
    Sv03.install(@db)
  end

  def test_t04_06_retroactive_business_day
    lab = cap_lab
    lab.run(0)
    (1..15).each { |n| lab.run(n) }
    BePeriod.create!(business_day: "2026-12-14", status: "OPEN")
    policy = Sv03::CapturePolicy.new(@db, ALLOW, now: -> { NOW })
    exp, got = watch do
      Executor.call("STOCK_HOLD", { request_key: "RETRO", source_id: "RETRO", effective_date: "2026-12-14", slice_id: 2, hold_qty: 1,
                                    hold_reason: "RETRO" }, authorize: policy, business_day: "2026-12-14")
    end
    assert_equal [["HOLD", 2]], got
    assert_equal exp, got
    assert_equal "2026-12-14", @db.select_value("SELECT effective_date FROM work_event WHERE source_key='WMS:RETRO'")
  end

  def test_t04_07_decimal_quantities
    [0.001, 0.125].each do |factor|
      reset_db
      lab = cap_lab(transform: ->(q) { (q * BigDecimal(factor.to_s)).round(3) })
      rows = run_each(lab, compare: false)
      rows.each { |n, exp, got| assert_equal exp, got, "factor #{factor} STEP #{n}" }
      assert_equal 0, view_errors
    end
  end

  def test_t04_08_rejected_command_leaves_no_work
    lab = cap_lab
    lab.run(0)
    (1..11).each { |n| lab.run(n) }
    @lab_ref = lab
    before = [count("lab_change"), Sv03.stock_digest(@db)]
    assert_raises(Error) { command("STOCK_DEALLOCATE", "BAD", commitment_id: lab.results[11]["commitment_id"], release_qty: 1000) }
    assert_equal before, [count("lab_change"), Sv03.stock_digest(@db)]
  end

  def test_t04_09_resend_same_request_key_adds_nothing
    lab = cap_lab
    lab.run(0)
    (1..11).each { |n| lab.run(n) }
    @lab_ref = lab
    cid = lab.results[11]["commitment_id"]
    first = command("STOCK_DEALLOCATE", "U1", commitment_id: cid, release_qty: 10)
    rows = count("lab_change")
    again = command("STOCK_DEALLOCATE", "U1", commitment_id: cid, release_qty: 10)
    assert_equal first, again
    assert_equal rows, count("lab_change"), "replay writes no capture row"
    assert_equal 1, @db.select_value("SELECT COUNT(*) FROM work_event WHERE source_key='WMS:U1'")
  end

  def test_t04_10_capture_failure_rolls_back_the_business_command
    lab = cap_lab
    lab.run(0)
    (1..11).each { |n| lab.run(n) }
    @lab_ref = lab
    digest = Sv03.stock_digest(@db)
    rows = count("lab_change")
    boom = Sv03::CapturePolicy.new(@db, ALLOW, now: -> { NOW }, after: ->(_) { raise Error, "INJECTED_CAPTURE_FAILURE" })
    input = { request_key: "F", source_id: "F", effective_date: DAY, outbound_line_id: lab.results[9]["line_ids"].first, commitment_id: lab.results[11]["commitment_id"], release_qty: 10 }
    assert_equal "INJECTED_CAPTURE_FAILURE", assert_raises(Error) { Executor.call("STOCK_DEALLOCATE", input, authorize: boom) }.message
    assert_equal [rows, digest], [count("lab_change"), Sv03.stock_digest(@db)]
    assert_nil CommandReceipt.find_by(request_key: "F")
  end

  # Mutation: with the capture hook left out the same comparison must fail (shows SV-T04 can fail).
  def test_t04_11_missing_capture_is_detected
    lab = cap_lab(capture: false)
    lab.run(0)
    (1..7).each { |n| lab.run(n) }
    exp, got = watch { lab.run(8) }
    refute_empty exp
    assert_empty got
    refute_equal exp, got
  end
end

# ---------------------------------------------------------------- SV-T05 (single session logic) and SV-T06
class Sv03Audit < DailyAudit
  include Sv03Helpers

  attr_reader :db

  # Same fixture as DailyAudit#setup_ex007, except the D2 commands go through the capture policy.
  def setup_two_days
    boot_lab
    install_lab_tables
    Sv03.install(@db)
    @lab.run(14)
    WorkEvent.update_all(effective_date: D1, posted_at: "2026-12-14 18:00:00")
    BePeriod.create!(business_day: D1, status: "CLOSED")
    close_day(D1, CLOSED_AT, initial: true)
    Sv03.copy_baseline(@db, D1, "lab_close_slice", "lab_close_commit")
    lab = @lab
    cdb = @db
    lab.define_singleton_method(:issue) do |code, input|
      BusinessEngine::Executor.call(code, input, business_day: DailyAudit::D2,
                                    authorize: Sv03::CapturePolicy.new(cdb, ALLOW, now: -> { NOW }))
    end
    lab.run(19)
    lab.results[20] = lab.execute_step(20)
    lab.compare_step(20)
    r = lab.results
    @ev = r.select { |_, v| v.is_a?(Hash) && v["event_id"] }.transform_values { |v| v["event_id"].to_i }
    @names = { "SLICE" => { 1 => "S1", 2 => "S2", 3 => "S3" },
               "COMMIT" => { r[10]["commitment_id"].to_i => "C0", r[11]["commitment_id"].to_i => "C1", r[13]["commitment_id"].to_i => "C2" } }
    @c2 = r[13]["commitment_id"].to_i
    self
  end

  def keys_hash = Sv03.pending_keys(@db).group_by(&:first).transform_values { |l| l.map(&:last) }
  def name_of(kind, key) = (@names[kind] || {})[key] || "#{kind[0]}#{key}"

  def changed_label(keys = keys_hash)
    f = Sv03.check_keys(@db, D1, keys)
    ["MISMATCH_OR_OK", f.map { |k, key, cause| "#{name_of(k, key)}:#{cause}" }]
  end

  def full_label(scope: :full) = label(reconcile(D2, D1, scope: scope))
end

class Sv03MissTest < Minitest::Test
  include BusinessEngine
  include Sv03Helpers
  CASES = []

  def setup
    @a = Sv03Audit.new.setup_two_days
    @db = @a.db
  end

  def teardown = @a.refresh_models

  def probe(name, sql = nil, &block)
    digest = Sv03.stock_digest(@db)
    out = nil
    @db.transaction do
      @db.raw_connection.execute_batch(sql) if sql
      @a.instance_eval(&block) if block
      changed = @a.changed_label[1]
      full = @a.full_label
      views = view_errors
      out = [name, changed, full, views]
      raise ActiveRecord::Rollback
    end
    assert_equal digest, Sv03.stock_digest(@db), "#{name}: probe leaked changes"
    CASES << out
    out
  end

  def test_t06_00_pending_keys_after_d2
    keys = @a.keys_hash
    assert_equal({ "SLICE" => [2, 3], "COMMIT" => keys["COMMIT"], "HOLD" => [2] }, keys)
    assert_equal 2, keys["COMMIT"].size
    assert_equal ["OK", []], @a.full_label
    assert_empty @a.changed_label[1]
  end

  def test_t06_01_changes_inside_the_list_are_caught_by_both
    _, changed, full, = probe("current_tamper_S2", "UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=2")
    assert_equal ["S2:MISMATCH"], changed
    assert_equal ["MISMATCH", ["S2:MISMATCH"]], full
    _, ch, fu = probe("commit_tamper_C2", "UPDATE stock_commitment SET open_qty=open_qty+1 WHERE commitment_id=#{@a.instance_variable_get(:@c2)}")
    assert_equal ["C2:MISMATCH"], ch
    assert_equal ["MISMATCH", ["C2:MISMATCH"]], fu
    _, ch, fu = probe("ledger_missing_ship", "DELETE FROM stock_ledger WHERE event_id=#{@a.instance_variable_get(:@ev)[19]}")
    assert_equal ["S3:MISMATCH", "C2:MISMATCH"], ch
    assert_equal ["MISMATCH", ["S3:MISMATCH", "C2:MISMATCH"]], fu
  end

  def test_t06_02_tamper_outside_the_list_is_missed_but_full_catches
    _, changed, full, views = probe("untouched_tamper_S1", "UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=1")
    assert_empty changed, "changed-set check cannot see a key that no command registered"
    assert_equal ["MISMATCH", ["S1:MISMATCH"]], full
    assert_operator views, :>, 0, "the real-time error view (v_invariant_errors) also reports it, but only when a view is read"
  end

  def test_t06_03_offsetting_tamper_sum_is_equal
    sql = "UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=1; UPDATE stock_slice SET on_hand_qty=on_hand_qty-1 WHERE slice_id=2"
    _, changed, full, = probe("offset_S1_S2", sql)
    assert_equal ["S2:MISMATCH"], changed, "per-key comparison sees S2 only; S1 is outside the list"
    assert_equal ["MISMATCH", ["S1:MISMATCH", "S2:MISMATCH"]], full
  end

  def test_t06_04_offset_legs_in_one_event_are_missed_by_both
    ev = @a.instance_variable_get(:@ev)[15]
    sql = "INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{ev},2,3,1),(#{ev},3,3,-1)"
    _, changed, full, = probe("offset_legs", sql)
    assert_empty changed
    assert_equal ["OK", []], full
  end

  def test_t06_r1_balanced_rewrite_of_a_closed_day
    move = WorkEvent.find_by!(event_type: "PUTAWAY", source_key: "WMS:E02").id
    sql = "UPDATE stock_ledger SET on_hand_delta=CASE slice_id WHEN 1 THEN -61 ELSE 61 END WHERE event_id=#{move}"
    _, changed, full, = probe("R1_balanced_rewrite", sql)
    assert_empty changed, "the rewritten event is before the baseline day: not in the delta window"
    assert_equal ["BASELINE_STALE", []], full
  end

  def test_t06_r2_future_events_probe
    _, changed, full, = probe("R2_future_event", nil) { lab_event(-1, "2026-12-16", "2026-12-16 10:00:00", [[2, 1]]) }
    assert_empty changed, "open-ended window: a later effective date is part of the delta, balance still agrees"
    assert_equal ["LATER_EVENTS", []], full
  end

  def test_t06_r3_retry_and_conflict_on_register
    finding = ["SLICE", 2, "MISMATCH", 0, 1, 1.0, 2]
    assert_equal :registered, Sv03.register(@db, "2026-12-14", finding, NOW, "w1")
    assert_equal :replayed, Sv03.register(@db, "2026-12-14", finding, NOW, "w2")
    assert_equal 1, count("lab_sv_diff")
    assert_equal 1, count("lab_control")
    assert Sv03.controlled?(@db, "SLICE", 2)
    assert_raises(Sv03::Conflict) { Sv03.register(@db, "2026-12-14", ["SLICE", 2, "MISMATCH", 0, 1, 1.0, 3], NOW, "w3") }
    assert_equal 1, count("lab_sv_diff")
  end

  def test_t06_r4_status_without_findings
    move = WorkEvent.find_by!(event_type: "PUTAWAY", source_key: "WMS:E02").id
    _, changed, full, = probe("R4_stale_no_findings", "UPDATE stock_ledger SET on_hand_delta=61 WHERE event_id=#{move} AND slice_id=2")
    assert_empty changed
    assert_equal ["BASELINE_STALE", []], full
  end

  def test_t06_r5_older_history_after_the_chain_advanced
    BePeriod.where(business_day: DailyAudit::D2).update_all(status: "CLOSED")
    @a.close_day(DailyAudit::D2, "2026-12-15 23:59:59")
    Sv03.copy_baseline(@db, DailyAudit::D2, "lab_close_slice", "lab_close_commit")
    move = WorkEvent.find_by!(event_type: "PUTAWAY", source_key: "WMS:E02").id
    @db.execute("UPDATE stock_ledger SET on_hand_delta=CASE slice_id WHEN 1 THEN -61 ELSE 61 END WHERE event_id=#{move}")
    full = @a.label(@a.reconcile("2026-12-16", DailyAudit::D2))
    assert_equal ["BASELINE_STALE", []], full
    # changed-set check on the D2 baseline: nothing changed after D2, no key registered -> nothing to check
    assert_empty Sv03.check_keys(@db, DailyAudit::D2, "SLICE" => [1, 2, 3]), "even asked about every key the rewrite is before the baseline day"
  end

  def test_t06_r6_zero_balance_key_without_history_row
    _, changed, full, = probe("R6_zero_baseline_row", "DELETE FROM lab_baseline WHERE key_type='SLICE' AND key_id=1; DELETE FROM lab_close_slice WHERE slice_id=1")
    assert_empty changed, "S1 is not in the pending list"
    assert_equal "BASELINE_STALE", full[0]
    found = Sv03.check_keys(@db, DailyAudit::D1, "SLICE" => [1]) # when S1 IS asked about (after the probe rolled back: baseline present)
    assert_empty found
    @db.execute("DELETE FROM lab_baseline WHERE key_type='SLICE' AND key_id=1")
    assert_equal [["SLICE", 1, "BASELINE_MISSING"]], Sv03.check_keys(@db, DailyAudit::D1, "SLICE" => [1]).map { |k, i, c| [k, i, c] }
  end

  def test_t06_baseline_loss
    _, changed, full, = probe("baseline_loss_all", "DELETE FROM lab_baseline; DELETE FROM lab_close")
    assert_equal 4, changed.size, "every pending slice/commitment is reported as BASELINE_MISSING, none passes silently"
    assert(changed.all? { |c| c.end_with?("BASELINE_MISSING") })
    assert_equal ["CLOSE_MISSING", []], full
  end

  def test_t06_hold_tamper
    _, changed, full, views = probe("hold_reopened", "UPDATE stock_hold SET released_at=NULL")
    assert_equal ["H2:MISMATCH"], changed
    assert_equal ["OK", []], full, "P03-04 reconcile compares on-hand/commitment only"
    assert_operator views, :>, 0
  end

  # Review item: allocation and control-key columns are outside both checks (on-hand, commitment open_qty, hold only).
  def test_t06_allocated_qty_tamper_only_views_catch
    _, changed, full, views = probe("allocated_qty_tamper", "UPDATE stock_slice SET allocated_qty=allocated_qty+1 WHERE slice_id=2")
    assert_empty changed, "changed-set check does not read allocated_qty"
    assert_equal ["OK", []], full, "P03-04 reconcile does not read allocated_qty"
    assert_operator views, :>, 0, "v_invariant_errors R2_ALLOCATION reports it"
  end

  def test_t06_avail_ctrl_tamper_only_views_catch
    _, changed, full, views = probe("avail_ctrl_tamper", "UPDATE stock_avail_ctrl SET unalloc_reserved_qty=unalloc_reserved_qty+1")
    assert_empty changed, "stock_avail_ctrl is not a changed-set key kind"
    assert_equal ["OK", []], full
    assert_operator views, :>, 0, "v_invariant_errors R4_UNALLOC reports it"
  end

  # Review item: diagnostic SQL for offsetting legs inside one event (SQL lives in leg_diagnostics.rb, no DDL).
  def test_t06_diag_offset_legs_normal_data_has_no_false_positive
    assert_empty @db.select_rows(Sv03Diag::OPPOSITE_LEGS), "EX-007 normal data, check 1"
    assert_empty @db.select_rows(Sv03Diag::LEG_CONTRACT), "EX-007 normal data, check 2"
    puts "diag normal EX-007: opposite_legs=0 leg_contract=0 (events #{count('work_event')}, legs #{count('stock_ledger')})" if REPORT
  end

  def test_t06_diag_offset_legs_found
    ship = @a.instance_variable_get(:@ev)[15]
    put = WorkEvent.find_by!(event_type: "PUTAWAY", source_key: "WMS:E02").id
    @db.transaction do
      @db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{ship},2,3,1),(#{ship},3,3,-1)")
      one = @db.select_rows(Sv03Diag::OPPOSITE_LEGS)
      assert_equal [[ship, "SLICE", 3]], one.map { |e, k, i| [e.to_i, k, i.to_i] }.uniq
      assert_empty @db.select_rows(Sv03Diag::LEG_CONTRACT), "check 2 has no contract for SHIP events"
      @db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{put},3,3,1),(#{put},4,3,-1)")
      two = @db.select_rows(Sv03Diag::LEG_CONTRACT)
      assert_equal [[put, "PUTAWAY", 4]], two.map { |e, t, n, _| [e.to_i, t, n.to_i] }
      puts "diag offset legs: SHIP event found by check 1 only, PUTAWAY event found by checks 1 and 2" if REPORT
      raise ActiveRecord::Rollback
    end
  end

  def test_t06_late_posting_before_baseline
    _, changed, full, = probe("late_posting_S2", nil) { lab_event(-1, DailyAudit::D1, "2026-12-15 10:00:00", [[2, 1]]) }
    assert_equal ["S2:MISMATCH"], changed, "an event dated at the baseline day is outside the delta window; the stock it moved shows as a mismatch"
    assert_equal ["BASELINE_STALE", ["S2:LATE_POSTING"]], full
  end

  # ---- SV-T05 logic (one session, injected clock) ----
  def worker(id, lease = 60) = Sv03::Worker.new(@db, id, DailyAudit::D1, lease_secs: lease)

  def test_t05_claim_is_exclusive_while_the_lease_is_alive
    a = worker("w1").claim(now, limit: 100)
    assert_equal 5, a.size, "S2, S3, two commitments and the hold target (HOLD kind)"
    assert_empty worker("w2").claim(now(30), limit: 100)
    again = worker("w1").claim(now(30), limit: 100)
    assert_empty again, "a live claim is not claimed twice, not even by its owner"
  end

  def test_t05_expired_claim_is_taken_over_and_stale_worker_is_fenced
    first = worker("w1").claim(now, limit: 100)
    second = worker("w2").claim(now(61), limit: 100)
    assert_equal first.map { |k, i, _| [k, i] }, second.map { |k, i, _| [k, i] }
    assert(second.all? { |_, _, att| att == 2 })
    late = worker("w1").complete(first, now(62))
    assert_equal :lost, late[:status]
    assert_equal first.size, late[:lost].size
    assert_equal [0, 0], [count("lab_sv_diff"), @db.select_value("SELECT COUNT(*) FROM lab_change WHERE done_at IS NOT NULL").to_i], "stale worker left no trace"
    done = worker("w2").complete(second, now(63))
    assert_equal :done, done[:status]
    assert_equal 0, Sv03.pending_count(@db)
  end

  # Review item: a worker whose own lease expired, with nobody having taken over, must not complete (fencing by time).
  def test_t05_own_expired_lease_cannot_complete
    claimed = worker("w1").claim(now)
    late = worker("w1").complete(claimed, now(61))
    assert_equal :lost, late[:status]
    assert_equal claimed.size, late[:lost].size
    assert_equal [claimed.size, 0, 0], [count("lab_claim"), count("lab_sv_diff"), @db.select_value("SELECT COUNT(*) FROM lab_change WHERE done_at IS NOT NULL").to_i]
    again = worker("w1").claim(now(62))
    assert(again.all? { |_, _, att| att == 2 })
    assert_equal :done, worker("w1").complete(again, now(63))[:status]
    assert_equal 0, Sv03.pending_count(@db)
  end

  def test_t05_failure_while_saving_results_loses_nothing
    @db.execute("UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=2") # a finding to register
    claimed = worker("w1").claim(now, limit: 100)
    pending = Sv03.pending_count(@db)
    digest = Sv03.stock_digest(@db)
    assert_raises(RuntimeError) { worker("w1").complete(claimed, now(1), before_commit: -> { raise "STORE_FAILURE" }) }
    assert_equal [pending, 0, 0], [Sv03.pending_count(@db), count("lab_sv_diff"), count("lab_control")], "nothing half-saved"
    assert_equal claimed.size, count("lab_claim"), "claim rows survive the rollback; lease expiry lets another worker retry"
    retry_claim = worker("w2").claim(now(61), limit: 100)
    res = worker("w2").complete(retry_claim, now(62))
    assert_equal :done, res[:status]
    assert_equal [0, 1, 1], [Sv03.pending_count(@db), count("lab_sv_diff"), count("lab_control")]
    assert_equal digest, Sv03.stock_digest(@db), "stock tables untouched by the failure and the retry"
  end

  def test_t05_change_arriving_during_the_check_stays_pending
    claimed = worker("w1").claim(now, limit: 100)
    seen = Sv03.pending_count(@db)
    res = worker("w1").complete(claimed, now(1), after_check: -> { @db.execute("INSERT INTO lab_change(key_type,key_id,command_id,captured_at) VALUES ('SLICE',2,777,'x')") })
    assert_equal :done, res[:status]
    assert_equal 1, Sv03.pending_count(@db), "the row inserted after the worker read its list is not marked done"
    assert_operator seen, :>, 1
  end

  def test_t05_nothing_is_processed_twice
    c = worker("w1").claim(now, limit: 100)
    worker("w1").complete(c, now(1))
    assert_empty worker("w2").claim(now(120), limit: 100)
    assert_equal 0, Sv03.pending_count(@db)
  end

  def test_t05_full_cycle_with_discrepancy_never_changes_stock
    @db.execute("UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=2")
    digest = Sv03.stock_digest(@db)
    c = worker("w1").claim(now, limit: 100)
    res = worker("w1").complete(c, now(1))
    assert_equal [["SLICE", 2, "MISMATCH"]], res[:findings].map { |k, i, cause| [k, i, cause] }
    assert Sv03.controlled?(@db, "SLICE", 2)
    refute Sv03.controlled?(@db, "SLICE", 3)
    assert_equal digest, Sv03.stock_digest(@db)
  end

  Minitest.after_run do
    if REPORT && !CASES.empty?
      puts "\nSV-T06 cases: name | changed-set | full(P03-04 reconcile) | error views rows"
      CASES.each { |n, c, f, v| puts "| #{n} | #{c.empty? ? 'OK' : c.join(' ')} | #{f[0]} #{f[1].join(' ')} | #{v} |" }
    end
  end
end
