# SV-05 B (SV-T09, SQL-11): WHEN does each detector see a tampered stock state? Direct-SQL injections on an EX-007 state (STEP 1~14 on
# business day D1, closed and baselined; STEP 15-style shipment of 1 unit on D2 is the probing business call). Five detectors, none
# of them changed or switched off:
#   RT   real-time check inside the engine (verify, STAGE_DRIFT, CLAIM_HISTORY ...) -> the probing call is rejected or not
#   VIEW the five invariant error views (v_invariant_errors ...)                     -> readable at any time
#   CHG  SV-03 changed-set check over the keys the probing call registered           -> only after a COMMITTED probe, only its keys
#   P34  P03-04 daily full reconcile (closing balance + day deltas)
#   FULL independent cumulative SQL (ledger sum vs current, per key)
# SQLite lab (function and timing of detection, no performance claim). Existing app/labs files are required, not edited.
#   cd app/prj001; ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/detection_matrix_test.rb --seed 1234
#   DISCOVER=1 prints the observed matrix (for the result document) instead of asserting it.
require "minitest/autorun"
require_relative "../../../prj001/test/full_setup"
require_relative "../../p03_04/verify"
require_relative "../sv03_lab"

class Sv05DetectionMatrixTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  include DailyReconcile
  DISCOVER = ENV["DISCOVER"] == "1"
  D1 = "2026-12-14"
  D2 = "2026-12-15"
  NOW = "2026-12-18 09:00:00"
  VIEWS = %w[v_invariant_errors v_inbound_errors v_restriction_errors v_ship_errors].freeze # v_auth_errors is not in the SQLite lab schema

  def setup
    boot_lab
    install_lab_tables # P03-04 lab tables
    Sv03.install(@db)
    (1..14).each { |i| @lab.results[i] = @lab.execute_step(i) }
    WorkEvent.update_all(effective_date: D1, posted_at: "2026-12-14 18:00:00")
    BePeriod.create!(business_day: D1, status: "CLOSED")
    close_day(D1, "2026-12-14 23:59:59", initial: true) # P03-04 baseline
    Sv03.build_baseline(@db, D1)                          # SV-03 baseline
    @ol = @lab.results[9]["line_ids"].first
    @cid = @lab.results[13]["commitment_id"]
    @pick_event = @db.select_value("SELECT l.event_id FROM stock_ledger l JOIN work_event e ON e.event_id = l.event_id WHERE l.slice_id = 3 AND l.on_hand_delta = 50 AND e.event_type = 'PICK'").to_i
    @reserve_event = @db.select_value("SELECT l.event_id FROM stock_ledger l WHERE l.commitment_delta > 0 AND l.slice_id IS NULL ORDER BY l.event_id LIMIT 1").to_i
  end

  def teardown = refresh_models

  # name => SQL applied outside the engine after the baselines were taken.
  def injections
    {
      "I1 past ledger 50->49 (slice 3, touched by the probe)" => "UPDATE stock_ledger SET on_hand_delta = 49 WHERE event_id = #{@pick_event} AND slice_id = 3",
      "I2 reservation history edit (claim ledger leg)" => "UPDATE stock_ledger SET commitment_delta = commitment_delta - 1 WHERE event_id = #{@pick_event} AND commitment_id = #{@cid} AND commitment_delta > 0",
      "I3 current stock +1, touched slice 3" => "UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 3",
      "I4 current stock +1, untouched slice 2" => "UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 2",
      "I5 claim open_qty +1 (touched)" => "UPDATE stock_commitment SET open_qty = open_qty + 1 WHERE commitment_id = #{@cid}",
      "I6 allocated_qty +1, untouched slice 2" => "UPDATE stock_slice SET allocated_qty = allocated_qty + 1 WHERE slice_id = 2",
      "I7 stock_avail_ctrl unalloc_reserved_qty +1" => "UPDATE stock_avail_ctrl SET unalloc_reserved_qty = unalloc_reserved_qty + 1",
      "I8 offsetting legs in one event (+1/-1)" => "INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{@pick_event},90,3,1),(#{@pick_event},91,3,-1)"
    }
  end

  def probe
    allow = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 && s.fetch(:product_id, 1) == 1 }
    policy = Sv03::CapturePolicy.new(@db, allow, now: -> { NOW })
    c = PickLab::DATA_SET.fetch("15_ship")
    Executor.call(c["code"], c["input"].merge({ outbound_line_id: @ol, commitment_id: @cid, ship_qty: 1, request_key: "SV05-PROBE", source_id: "SV05-PROBE" }.stringify_keys),
                  authorize: policy, business_day: D2)
    "COMMITTED"
  rescue BusinessEngine::Error => e
    "REJECTED:#{e.message}"
  end

  def label(r) = r.is_a?(Array) ? r.sort_by(&:to_s).join(",") : r

  def detectors(sql)
    @db.execute(sql)
    rt_view = VIEWS.to_h { |v| [v, @db.select_value("SELECT COUNT(*) FROM #{v}").to_i] }.select { |_, n| n.positive? }.keys
    full = Sv03.cumulative_errors(@db)
    p34 = reconcile(D2, D1)
    p34_s = [p34[:status], *p34[:findings].map { |k, key, cause| "#{k}#{key}:#{cause}" }.first(3)].join(" ")
    rt = probe
    chg = if rt == "COMMITTED"
            keys = Sv03.pending_keys(@db).group_by(&:first).transform_values { |l| l.map(&:last) }
            f = Sv03.check_keys(@db, D1, keys)
            f.empty? ? "none" : f.map { |k, key, cause| "#{k}#{key}:#{cause}" }.join(",")
          else
            "not run (rejected call registers no key)"
          end
    { "RT" => rt, "VIEW" => rt_view.empty? ? "none" : rt_view.join("+"), "CHG" => chg, "P34" => p34_s, "FULL" => full.zero? ? "none" : "#{full} keys" }
  end


  def run_all
    injections.map do |name, sql|
      setup_again if @used
      @used = true
      [name, detectors(sql)]
    end
  end

  def setup_again
    refresh_models
    setup
  end

  def test_sv_t09_detection_matrix
    got = run_all
    if DISCOVER
      got.each { |name, d| puts "#{name}\n  #{d.map { |k, v| "#{k}=#{v}" }.join("\n  ")}" }
    else
      pinned = PINNED
      got.each { |name, d| assert_equal pinned.fetch(name[/\AI\d/]), d, name }
    end
  end

  # Observed 2026-12-19, SQLite, engine at the commit of this file. A change means a detector changed: report it, do not edit the table.
  # RT=COMMITTED while VIEW or FULL is non-empty means the business call went through on a bad state (detected later, not at the call).
  PINNED = {
    "I1" => {"RT" => "REJECTED:STAGE_DRIFT", "VIEW" => "v_invariant_errors", "CHG" => "not run (rejected call registers no key)", "P34" => "BASELINE_STALE", "FULL" => "1 keys"},
    "I2" => {"RT" => "REJECTED:CLAIM_HISTORY", "VIEW" => "v_invariant_errors", "CHG" => "not run (rejected call registers no key)", "P34" => "BASELINE_STALE", "FULL" => "1 keys"},
    "I3" => {"RT" => "REJECTED:STAGE_DRIFT", "VIEW" => "v_invariant_errors", "CHG" => "not run (rejected call registers no key)", "P34" => "MISMATCH SLICE3:MISMATCH", "FULL" => "1 keys"},
    "I4" => {"RT" => "COMMITTED", "VIEW" => "v_invariant_errors", "CHG" => "none", "P34" => "MISMATCH SLICE2:MISMATCH", "FULL" => "1 keys"},
    "I5" => {"RT" => "REJECTED:STAGE_DRIFT", "VIEW" => "v_invariant_errors", "CHG" => "not run (rejected call registers no key)", "P34" => "MISMATCH COMMIT1037:MISMATCH", "FULL" => "1 keys"},
    "I6" => {"RT" => "COMMITTED", "VIEW" => "v_invariant_errors", "CHG" => "none", "P34" => "OK", "FULL" => "none"},
    "I7" => {"RT" => "COMMITTED", "VIEW" => "v_invariant_errors", "CHG" => "none", "P34" => "OK", "FULL" => "none"},
    "I8" => {"RT" => "COMMITTED", "VIEW" => "none", "CHG" => "none", "P34" => "BASELINE_STALE", "FULL" => "none"}
  }.freeze
end
