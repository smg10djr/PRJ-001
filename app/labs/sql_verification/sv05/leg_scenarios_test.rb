# SV-05 D1/D2 (SV-03 open item): run the SV-03 "offsetting legs in one event" diagnostics on engine flows OUTSIDE EX-007 and look for
# false alarms. Diagnostic (1) = Sv03Diag::OPPOSITE_LEGS (same event, same key, +q and -q). Diagnostic (2) = Sv03Diag::LEG_CONTRACT
# (RECEIPT: one positive leg; PUTAWAY: a -q/+q pair). Diagnostic (3) (leg quantity vs document quantity) is drafted below as a
# per-event-type table from code reading and executed SELECT-only where a table can be written (see DOC_QTY).
# SQLite, plain SELECTs, nothing changes stock tables. Scenarios: EX-007 as is, milli quantities, return and cancel flows,
# deallocate/unreserve, a second owner, hold/release.
#   cd app/prj001; ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/leg_scenarios_test.rb --seed 1234
#   DISCOVER=1 prints what each scenario flags.
require "minitest/autorun"
require_relative "../../../prj001/test/full_setup"
require_relative "../leg_diagnostics"

class Sv05LegScenariosTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  DISCOVER = ENV["DISCOVER"] == "1"
  DAY = "2026-12-15"
  K = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze
  ALLOW_ALL = ->(_, s) { s[:warehouse_id] == 1 && [1, 2].include?(s[:owner_id]) }

  # Draft table for diagnostic (3): event type -> SQL that returns events whose ledger quantity differs from the business document.
  # Only the types whose document table is a single quantity column are written; the rest are listed with the reason.
  DOC_QTY = {
    "RECEIPT" => "SELECT e.event_id FROM work_event e JOIN receipt_line r ON r.event_id = e.event_id JOIN stock_ledger l ON l.event_id = e.event_id " \
                 "WHERE e.event_type = 'RECEIPT' AND l.on_hand_delta > 0 GROUP BY e.event_id, r.confirmed_qty HAVING ROUND(SUM(l.on_hand_delta) - r.confirmed_qty, 3) <> 0",
    "SHIP" => "SELECT e.event_id FROM work_event e JOIN shipment s ON s.event_id = e.event_id JOIN shipment_line sl ON sl.shipment_id = s.shipment_id " \
              "JOIN stock_ledger l ON l.event_id = e.event_id WHERE e.event_type = 'SHIP' GROUP BY e.event_id, sl.ship_qty HAVING ROUND(-SUM(l.on_hand_delta) - sl.ship_qty, 3) <> 0"
  }.freeze
  NO_DOC_TABLE = {
    "PUTAWAY/PICK" => "the quantity lives on warehouse_task_line.completed_qty, a running total across events, not per event",
    "RESERVE/ALLOCATE/DEALLOCATE/UNRESERVE" => "commitment legs only; the order line holds request/issued/cancelled totals, not per event",
    "HOLD/RELEASE_HOLD" => "no ledger legs (stock_hold + work_event.hold_qty_delta); covered by the SV-03 HOLD key check",
    "PICK_RETURN/OUTBOUND_CANCEL/CHECK_DISPOSE" => "document rows are status changes (outbound_check) without a quantity per event"
  }.freeze

  def setup = boot_lab
  def teardown = refresh_models

  def run_to(n) = (1..n).each { |i| @lab.results[i] = @lab.execute_step(i) }
  def order_id = @lab.results[9]["line_ids"].first
  def claim_id = @lab.results[11]["commitment_id"]
  def command(code, key, **params)
    Executor.call(code, { request_key: key, source_id: key, effective_date: DAY, outbound_line_id: order_id }.merge(params), authorize: ->(_, s) { s == K })
  end

  def diagnostics
    opp = @db.select_rows(Sv03Diag::OPPOSITE_LEGS).map { |e, t, k| [e.to_i, t, k.to_i] }
    con = @db.select_rows(Sv03Diag::LEG_CONTRACT).map { |r| r.first(2) }
    doc = DOC_QTY.to_h { |type, sql| [type, @db.select_values(sql).map(&:to_i)] }
    types = @db.select_rows("SELECT event_id, event_type FROM work_event").to_h { |e, t| [e.to_i, t] }
    { events: types.size, legs: @db.select_value("SELECT COUNT(*) FROM stock_ledger").to_i,
      opposite: opp.map { |e, t, k| "#{types[e]}:#{t}#{k}" }.tally, contract: con.map { |e, t| "#{t}##{e}" }, doc_qty: doc.reject { |_, v| v.empty? } }
  end

  def scale_lab(factor)
    lab = FullLab.new
    scale = lambda do |v|
      case v
      when Hash then v.to_h { |k, x| [k, k.to_s.end_with?("_qty") ? (BigDecimal(x.to_s) * factor).to_s("F") : scale.call(x)] }
      when Array then v.map { |x| scale.call(x) }
      else v
      end
    end
    lab.define_singleton_method(:issue) { |code, input| super(code, scale.call(input)) }
    lab
  end

  def scenarios
    {
      "S1 EX-007 as is (STEP 1-20)" => -> { run_to(20) },
      "S2 EX-007 with 0.125 quantities (milli)" => -> { @lab = scale_lab(BigDecimal("0.125")); run_to(20) },
      "S3 pick return after check (PICK_RETURN)" => lambda {
        run_to(14)
        command("PICK_RETURN", "BACK", commitment_id: @lab.results[13]["commitment_id"], slice_id: 2, return_qty: 50)
      },
      "S4 ship then cancel (OUTBOUND_CANCEL)" => lambda {
        run_to(12)
        @lab.results[13] = @lab.step(13, task_line_id: @lab.results[12]["line_ids"].first, pick_qty: 30)
        @lab.issue("OUTBOUND_CHECK", { request_key: "Q", warehouse_id: 1, owner_id: 1, lines: [{ commitment_id: @lab.results[13]["commitment_id"], pass_qty: 30, fail_qty: 0 }] })
        @lab.execute_step(15)
        command("OUTBOUND_CANCEL", "C", cancel_qty: 50)
      },
      "S5 deallocate and unreserve" => lambda {
        run_to(11)
        command("STOCK_DEALLOCATE", "D", commitment_id: claim_id, release_qty: 30)
        command("STOCK_UNRESERVE", "U", release_qty: 30)
      },
      "S6 second owner: receipt, putaway, hold" => lambda {
        run_to(8)
        @db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id) VALUES (1,2,1)") unless StockAvailCtrl.exists?(warehouse_id: 1, owner_id: 2, product_id: 1)
        c = { warehouse_id: 1, owner_id: 2 }
        call = ->(code, input) { Executor.call(code, input, authorize: ALLOW_ALL) }
        plan = call.("INBOUND_REGISTER", c.merge(request_key: "O2P", doc_no: "O2P", source_party_id: 3, lines: [{ product_id: 1, plan_base_qty: 40 }]))["line_ids"].first
        arr = call.("ARRIVAL_REGISTER", c.merge(request_key: "O2A", doc_no: "O2A", dock_location_id: 1, lines: [{ inbound_line_id: plan, actual_product_id: 1, lot_id: 1, arrived_base_qty: 40 }]))["line_ids"].first
        chk = call.("INSPECTION_REGISTER", c.merge(request_key: "O2I", lines: [{ arrival_line_id: arr, portion_no: 1, pass_qty: 40, fail_qty: 0 }]))["line_ids"].first
        rc = call.("RECEIPT_CONFIRM", { request_key: "O2R", source_id: "O2R", effective_date: DAY, arrival_line_id: arr, inspection_id: chk, confirmed_qty: 40 })
        line = ReceiptLine.find(rc["receipt_line_id"])
        tk = call.("PUTAWAY_TASK_CREATE", c.merge(request_key: "O2T", assigned_user_id: 1, task_no: "O2T", lines: [{ "receipt_line_id" => line.id, "from_slice_id" => line.slice_id, "to_location_id" => 2, "request_qty" => 40 }]))["line_ids"].first
        call.("PUTAWAY_EXECUTE", { request_key: "O2E", source_id: "O2E", effective_date: DAY, task_line_id: tk, move_qty: 40 })
        slice = StockSlice.where(owner_id: 2, location_id: 2).first
        call.("STOCK_HOLD", { request_key: "O2H", source_id: "O2H", effective_date: DAY, slice_id: slice.id, hold_qty: 5, hold_reason: "RECALL_REVIEW" })
      }
    }
  end

  def test_sv_t11_offsetting_leg_diagnostics_on_non_ex007_flows
    got = {}
    scenarios.each do |name, flow|
      setup if got.any?
      begin
        flow.call
      rescue StandardError => e
        got[name] = { error: "#{e.class}: #{e.message[0, 120]}" }
        next
      end
      got[name] = diagnostics
    end
    if DISCOVER
      got.each { |n, d| puts "#{n}: #{d.inspect}" }
    else
      got.each do |name, d|
        assert_nil d[:error], "#{name}: scenario did not run: #{d[:error]}"
        assert_equal({ opposite: {}, contract: [], doc_qty: {} }, d.slice(:opposite, :contract, :doc_qty), name)
      end
    end
  end

  # Positive control: the diagnostics are not blind. Each injected defect must be flagged by the diagnostic meant to see it.
  def test_sv_t11_injected_defects_are_flagged
    run_to(20)
    ship = @db.select_value("SELECT event_id FROM work_event WHERE event_type = 'SHIP' ORDER BY event_id LIMIT 1").to_i
    receipt = @db.select_value("SELECT event_id FROM work_event WHERE event_type = 'RECEIPT' LIMIT 1").to_i
    assert_equal({ opposite: {}, contract: [], doc_qty: {} }, diagnostics.slice(:opposite, :contract, :doc_qty), "clean EX-007 first")
    @db.transaction do # (1) offsetting legs inside one SHIP event on one slice
      @db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{ship},90,3,1),(#{ship},91,3,-1)")
      assert_equal ["SHIP:SLICE3"], diagnostics[:opposite].keys # pairs: (+1,-1) and (-30,+1) in the ex-SHIP leg
      raise ActiveRecord::Rollback
    end
    @db.transaction do # (2) a second positive leg on a RECEIPT event breaks the one-leg contract
      @db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{receipt},90,1,1)")
      assert_equal ["RECEIPT##{receipt}"], diagnostics[:contract]
      raise ActiveRecord::Rollback
    end
    @db.transaction do # (3) document quantity differs from the leg quantity
      @db.execute("UPDATE receipt_line SET confirmed_qty = confirmed_qty + 1")
      assert_equal({ "RECEIPT" => [receipt] }, diagnostics[:doc_qty])
      raise ActiveRecord::Rollback
    end
    @db.transaction do
      @db.execute("UPDATE shipment_line SET ship_qty = ship_qty + 1 WHERE shipment_id = (SELECT shipment_id FROM shipment WHERE event_id = #{ship})")
      assert_equal({ "SHIP" => [ship] }, diagnostics[:doc_qty])
      raise ActiveRecord::Rollback
    end
  end
end
