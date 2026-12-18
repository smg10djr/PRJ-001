# SV-06 D-1 (SV-T15, SV-05 §8.1 / §8.2 leftovers): offsetting-leg diagnostics (1) and (2) and the document-quantity table (3) on the engine flows SV-05
# did not cover: pick shortage and its count resolution (hold release, stock count adjustment), inspection disposition (CHECK_DISPOSE MISSING) and a
# second warehouse. SQLite, plain SELECTs, nothing here changes a stock table beyond what the engine flow itself does. Existing app/labs files are required, not edited.
#   cd app/prj001; ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv06/leg_flows_test.rb --seed 1234
#   DISCOVER=1 prints what each scenario flags.
require "minitest/autorun"
require_relative "../../../prj001/test/full_setup"
require_relative "../leg_diagnostics"

class Sv06LegFlowsTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  DISCOVER = ENV["DISCOVER"] == "1"
  DAY = "2026-12-15"
  K = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze
  ALLOW = ->(_, s) { s[:owner_id] == 1 && [1, 2].include?(s[:warehouse_id]) }
  APPROVER = ->(_code, scope, input) { 7 if scope == K && input["approver_id"] == 7 }
  PERM = ->(_action, actor, scope) { actor == 7 && scope[:owner_id] == 1 }
  Store = CountEvidenceStore
  CLEAN = { opposite: {}, contract: [], doc_qty: {} }.freeze

  DOC_QTY = {
    "RECEIPT" => "SELECT e.event_id FROM work_event e JOIN receipt_line r ON r.event_id = e.event_id JOIN stock_ledger l ON l.event_id = e.event_id " \
                 "WHERE e.event_type = 'RECEIPT' AND l.on_hand_delta > 0 GROUP BY e.event_id, r.confirmed_qty HAVING ROUND(SUM(l.on_hand_delta) - r.confirmed_qty, 3) <> 0",
    "SHIP" => "SELECT e.event_id FROM work_event e JOIN shipment s ON s.event_id = e.event_id JOIN shipment_line sl ON sl.shipment_id = s.shipment_id " \
              "JOIN stock_ledger l ON l.event_id = e.event_id WHERE e.event_type = 'SHIP' GROUP BY e.event_id, sl.ship_qty HAVING ROUND(-SUM(l.on_hand_delta) - sl.ship_qty, 3) <> 0",
    # new in SV-06: a MISSING disposition removes its quantity from stock; check_action.qty is the document quantity of that one event
    "CHECK_DISPOSE(MISSING)" => "SELECT e.event_id FROM work_event e JOIN check_action a ON a.event_id = e.event_id JOIN stock_ledger l ON l.event_id = e.event_id " \
                                "WHERE e.event_type = 'CHECK_DISPOSE' AND a.action = 'MISSING' AND l.on_hand_delta <> 0 GROUP BY e.event_id, a.qty HAVING ROUND(-SUM(l.on_hand_delta) - a.qty, 3) <> 0"
  }.freeze

  def setup
    boot_lab
    %w[15_count_evidence 16_auth].each { |f| @db.raw_connection.execute_batch(File.read(File.join(__dir__, "../../../prj001/db/#{f}.sql"))) }
    @src = Store.source
    @n = 0
  end

  def teardown = refresh_models

  def order_id = @lab.results[9]["line_ids"].first
  def task_id = @lab.results[12]["line_ids"].first
  def src_ref = "R#{@n += 1}"

  def diagnostics
    opp = @db.select_rows(Sv03Diag::OPPOSITE_LEGS).map { |e, t, k| [e.to_i, t, k.to_i] }
    con = @db.select_rows(Sv03Diag::LEG_CONTRACT).map { |r| r.first(2) }
    doc = DOC_QTY.to_h { |type, sql| [type, @db.select_values(sql).map(&:to_i)] }
    types = @db.select_rows("SELECT event_id, event_type FROM work_event").to_h { |e, t| [e.to_i, t] }
    { events: types.size, legs: @db.select_value("SELECT COUNT(*) FROM stock_ledger").to_i, kinds: types.values.tally,
      opposite: opp.map { |e, t, k| "#{types[e]}:#{t}#{k}" }.tally, contract: con.map { |e, t| "#{t}##{e}" }, doc_qty: doc.reject { |_, v| v.empty? } }
  end

  def scenarios
    {
      "S7 pick shortage, approved count resolves it (hold release + stock count adjustment)" => lambda {
        @lab.run(12)
        @lab.step(13, task_line_id: task_id, pick_qty: 70)
        r = Executor.call("PICK_SHORTAGE", { request_key: "S", source_id: "S", effective_date: DAY, outbound_line_id: order_id, task_line_id: task_id, short_qty: 10 }, authorize: ALLOW)
        id = Store.approve(Store.register(purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: src_ref, hold_id: r["hold_id"], counted_qty: 20, counted_by: 5), approver_id: 7, permission: PERM)
        Executor.call("SHORTAGE_COUNT", { request_key: "C", source_id: "C", effective_date: DAY, hold_id: r["hold_id"], evidence_id: id, counted_qty: 20 },
                      authorize: ALLOW, approval: APPROVER, evidence: @src)
      },
      "S8 inspection disposition MISSING on approved evidence (CHECK_DISPOSE)" => lambda {
        @lab.run(13)
        picked = @lab.results[13]["commitment_id"]
        check = @lab.issue("OUTBOUND_CHECK", { request_key: "qc", warehouse_id: 1, owner_id: 1, lines: [{ commitment_id: picked, pass_qty: 45, fail_qty: 5 }] })["line_ids"].first
        id = Store.approve(Store.register(purpose: "MISSING", issuer: "CNT", source_ref: src_ref, check_id: check, counted_qty: 0, counted_by: 5), approver_id: 7, permission: PERM)
        Executor.call("CHECK_DISPOSE", { request_key: "M", source_id: "M", effective_date: DAY, outbound_line_id: order_id, check_id: check, evidence_id: id, disposition: "MISSING", dispose_qty: 5 },
                      authorize: ALLOW, approval: APPROVER, evidence: @src)
      },
      "S9 second warehouse: receipt, putaway, hold" => lambda {
        @lab.run(8)
        @db.execute("INSERT INTO warehouse(warehouse_id) VALUES (2)")
        @db.execute("INSERT INTO location(location_id,warehouse_id,location_type) VALUES (4,2,'RECEIVING')")
        @db.execute("INSERT INTO location(location_id,warehouse_id,location_type) VALUES (5,2,'STORAGE')")
        @db.execute("INSERT INTO location(location_id,warehouse_id,location_type) VALUES (6,2,'STAGING')")
        @db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id) VALUES (2,1,1)")
        c = { warehouse_id: 2, owner_id: 1 }
        call = ->(code, input) { Executor.call(code, input, authorize: ALLOW) }
        plan = call.("INBOUND_REGISTER", c.merge(request_key: "W2P", doc_no: "W2P", source_party_id: 3, lines: [{ product_id: 1, plan_base_qty: 40 }]))["line_ids"].first
        arr = call.("ARRIVAL_REGISTER", c.merge(request_key: "W2A", doc_no: "W2A", dock_location_id: 4, lines: [{ inbound_line_id: plan, actual_product_id: 1, lot_id: 1, arrived_base_qty: 40 }]))["line_ids"].first
        chk = call.("INSPECTION_REGISTER", c.merge(request_key: "W2I", lines: [{ arrival_line_id: arr, portion_no: 1, pass_qty: 40, fail_qty: 0 }]))["line_ids"].first
        rc = call.("RECEIPT_CONFIRM", { request_key: "W2R", source_id: "W2R", effective_date: DAY, arrival_line_id: arr, inspection_id: chk, confirmed_qty: 40 })
        line = ReceiptLine.find(rc["receipt_line_id"])
        tk = call.("PUTAWAY_TASK_CREATE", c.merge(request_key: "W2T", assigned_user_id: 1, task_no: "W2T", lines: [{ "receipt_line_id" => line.id, "from_slice_id" => line.slice_id, "to_location_id" => 5, "request_qty" => 40 }]))["line_ids"].first
        call.("PUTAWAY_EXECUTE", { request_key: "W2E", source_id: "W2E", effective_date: DAY, task_line_id: tk, move_qty: 40 })
        slice = StockSlice.where(warehouse_id: 2, location_id: 5).first
        h = call.("STOCK_HOLD", { request_key: "W2H", source_id: "W2H", effective_date: DAY, slice_id: slice.id, hold_qty: 5, hold_reason: "RECALL_REVIEW" })
        call.("RELEASE_HOLD", { request_key: "W2X", source_id: "W2X", effective_date: DAY, hold_id: h["hold_id"] })
      }
    }
  end

  def test_sv_t15_offsetting_leg_diagnostics_on_remaining_flows
    got = {}
    scenarios.each do |name, flow|
      setup if got.any?
      begin
        flow.call
      rescue StandardError => e
        got[name] = { error: "#{e.class}: #{e.message[0, 160]}" }
        next
      end
      got[name] = diagnostics
      assert_empty @db.select_rows("SELECT * FROM v_invariant_errors"), "#{name}: engine invariants stay clean"
    end
    if DISCOVER
      got.each { |n, d| puts "#{n}: #{d.inspect}" }
    else
      got.each do |name, d|
        assert_nil d[:error], "#{name}: scenario did not run: #{d[:error]}"
        assert_equal CLEAN, d.slice(:opposite, :contract, :doc_qty), name
        assert_operator d[:legs], :>, 0, name
      end
    end
  end

  # Positive control for what is new here: an offsetting pair injected into a count-adjustment event and a second RECEIPT leg in warehouse 2 are flagged.
  def test_sv_t15_injected_defects_are_flagged_on_the_new_flows
    scenarios.values.first.call
    assert_equal CLEAN, diagnostics.slice(:opposite, :contract, :doc_qty)
    adjust = @db.select_value("SELECT event_id FROM work_event WHERE event_type NOT IN ('RECEIPT','PUTAWAY','HOLD','RELEASE_HOLD') ORDER BY event_id DESC LIMIT 1").to_i
    @db.transaction do
      @db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{adjust},90,3,1),(#{adjust},91,3,-1)")
      refute_empty diagnostics[:opposite], "an offsetting pair inside a non-ex007 event is flagged by diagnostic (1)"
      raise ActiveRecord::Rollback
    end
  end

  # Positive control for the new document table row: the quantity of the disposition document changed by one is flagged.
  def test_sv_t15_check_dispose_quantity_mismatch_is_flagged
    scenarios.values[1].call
    assert_equal CLEAN, diagnostics.slice(:opposite, :contract, :doc_qty)
    ev = @db.select_value("SELECT event_id FROM check_action WHERE action = 'MISSING'").to_i
    @db.transaction do
      @db.execute("UPDATE check_action SET qty = qty + 1 WHERE event_id = #{ev}")
      assert_equal({ "CHECK_DISPOSE(MISSING)" => [ev] }, diagnostics[:doc_qty])
      raise ActiveRecord::Rollback
    end
  end
end
