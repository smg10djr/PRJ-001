require "test_helper"
require_relative "../../../support/inbound_support"

# P09-02 반입 업무 API (legacy 공용 토큰 모드). Test ids follow docs/40-tasks/PRJ-001-P09-02-tests.md (IN02-01~14).
# IN02-10 user mode is in inbound_documents_auth_test.rb. Business rows are only ever created through the API.
class Api::V1::InboundDocumentsTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include InboundApi

  setup { add_masters! }

  # IN02-01
  test "IN02-01 five calls in order: dock 0, on hand 90, available 0, one event and one ledger row, no return ledger" do
    ids = flow("1", plan: 100, arrive: 100, pass: 90, fail: 10)
    assert_equal 100, undelivered # arrived, nothing accepted or returned yet

    receipt = ok(:receipt, receipt_post_body("RC-1", [{ arrival_line_id: ids[:arrival_line], inspection_id: ids[:inspection], confirmed_qty: 90 }]))
    assert_equal "RECEIPT_CONFIRM", receipt["scenario"]
    ret = ok(:return, return_body("RT-1", [{ arrival_line_id: ids[:arrival_line], return_qty: 10 }]))
    assert_equal "CUSTODY_RETURN", ret["scenario"]

    assert_equal 0, undelivered
    assert_equal 90, on_hand
    assert_equal 0, available
    assert_equal [1, 1, 1], [BusinessEngine::WorkEvent.count, BusinessEngine::StockLedger.count, BusinessEngine::CommandReceipt.count]
    assert_equal 90, BusinessEngine::StockLedger.sum(:on_hand_delta)
    assert_equal 10, custody("RETURN") # the return moved custody only
    assert_invariants_clean
  end

  test "a database failure leaves its class and code in the log, never the SQL text with its values" do
    log = StringIO.new
    saved = Rails.logger
    Rails.logger = Logger.new(log)
    failing = ->(*, **) { raise ActiveRecord::StatementInvalid, "INSERT INTO x VALUES ('secret-source-no')" }
    { inbound_register: [:plan, plan_body("L1", "PO-LOG", [1])], receipt_confirm: [:receipt, receipt_post_body("L2", [{ arrival_line_id: 1, inspection_id: 1, confirmed_qty: 1 }])] }
      .each do |command, (path, body)|
      Wms::EngineGateway.stub(command, failing) { assert_rejected(path, body, 500, "DB_ERROR") }
    end
    assert_equal 2, log.string.scan("[wms] ActiveRecord::StatementInvalid code=DB_ERROR (cause: NilClass)").size
    refute_includes log.string, "secret-source-no"
  ensure
    Rails.logger = saved
  end

  # IN02-02
  test "IN02-02 split arrivals 40 + 60 and split inspection 30 + 30, then the 0.001 beyond each limit is refused" do
    plan = ok(:plan, plan_body("P", "PO-2", [100]))
    line = plan["line_ids"][0]
    ok(:arrival, arrival_body("A1", "AR-2A", [arr_line(line, 40)]))
    a2 = ok(:arrival, arrival_body("A2", "AR-2B", [arr_line(line, 60)]))
    assert_equal 100, BusinessEngine::ArrivalLine.where(inbound_line_id: line).sum(:arrived_base_qty)
    assert_rejected(:arrival, arrival_body("A3", "AR-2C", [arr_line(line, "0.001")]), 422, "PLAN_LIMIT")

    arrival_line = a2["line_ids"][0]
    ok(:inspection, inspection_body("Q1", [insp_line(arrival_line, 30, 0, portion: 1)]))
    ok(:inspection, inspection_body("Q2", [insp_line(arrival_line, 30, 0, portion: 2)]))
    assert_equal 60, BusinessEngine::Inspection.where(arrival_line_id: arrival_line, status: "ACTIVE").sum("pass_qty + fail_qty")
    assert_rejected(:inspection, inspection_body("Q3", [insp_line(arrival_line, "0.001", 0, portion: 3)]), 422, "INSPECTION_LIMIT")
  end

  # IN02-03
  test "IN02-03 two arrival lines of one plan are received in one document; two plans in one document are refused" do
    plan = ok(:plan, plan_body("P", "PO-3", [30, 40]))
    arrival = ok(:arrival, arrival_body("A", "AR-3", plan["line_ids"].zip([30, 40]).map { |id, q| arr_line(id, q) }))
    insp = ok(:inspection, inspection_body("Q", arrival["line_ids"].zip([30, 40]).map { |id, q| insp_line(id, q, 0) }))
    lines = arrival["line_ids"].zip(insp["line_ids"], [30, 40]).map { |a, i, q| { arrival_line_id: a, inspection_id: i, confirmed_qty: q } }

    ok(:receipt, receipt_post_body("RC", lines))
    assert_equal [1, 1, 2, 2, 2], business_counts # command, receipt, lines, events, ledger legs
    assert_equal 70, custody("ACCEPT")
    assert_equal 70, on_hand

    one = flow("3a", plan: 10)
    two = flow("3b", plan: 10)
    mixed = receipt_post_body("RC-MIX", [{ arrival_line_id: one[:arrival_line], inspection_id: one[:inspection], confirmed_qty: 5 },
                                         { arrival_line_id: two[:arrival_line], inspection_id: two[:inspection], confirmed_qty: 5 }])
    assert_rejected(:receipt, mixed, 422, "MIXED_PLAN")
  end

  # IN02-04
  test "IN02-04 reference and basis errors roll back the whole document, header included" do
    plan = ok(:plan, plan_body("P", "PO-4", [10, 10]))
    p1, p2 = plan["line_ids"]
    # plan: the second product does not exist
    assert_rejected(:plan, plan_body("PX", "PO-4X", [10, { product_id: 99_999, plan_base_qty: 5 }]), 404, "NOT_FOUND")
    # arrival: dock that is not a RECEIVING location, product mismatch, lot of another product, no plan link
    assert_rejected(:arrival, arrival_body("AX1", "AR-4A", [arr_line(p1, 5)], dock: 2), 422, "DOCK")
    assert_rejected(:arrival, arrival_body("AX2", "AR-4B", [arr_line(p1, 5), arr_line(p2, 5, product: 2, lot: 2)]), 422, "PRODUCT_MISMATCH")
    assert_rejected(:arrival, arrival_body("AX3", "AR-4C", [arr_line(p1, 5), arr_line(p2, 5, product: 1, lot: 2)]), 422, "LOT")
    assert_rejected(:arrival, arrival_body("AX4", "AR-4D", [arr_line(p1, 5), arr_line(nil, 5)]), 422, "PLAN_REQUIRED")
    assert_equal [1, 2, 0, 0, 0, 0, 1], doc_counts # only the first plan (and its request row) exists
  end

  # IN02-05
  test "IN02-05 only the known business uniqueness rules answer 409 DOCUMENT_CONFLICT" do
    configure_wms(allowed_scopes: "1:1,1:2")
    plan = ok(:plan, plan_body("P", "PO-5", [100]))
    line = plan["line_ids"][0]
    arrival = ok(:arrival, arrival_body("A", "AR-5", [arr_line(line, 50)]))
    ok(:inspection, inspection_body("Q", [insp_line(arrival["line_ids"][0], 10, 0, portion: 1)]))

    assert_rejected(:plan, plan_body("P-other-key", "PO-5", [5]), 409, "DOCUMENT_CONFLICT")
    assert_rejected(:arrival, arrival_body("A-other-key", "AR-5", [arr_line(line, 5)]), 409, "DOCUMENT_CONFLICT")
    assert_rejected(:inspection, inspection_body("Q-other-key", [insp_line(arrival["line_ids"][0], 5, 0, portion: 1)]), 409, "DOCUMENT_CONFLICT")

    # Same values under a different unique-key scope are allowed: another owner, another portion.
    ok(:plan, plan_body("P-owner2", "PO-5", [5], owner_id: 2))
    ok(:inspection, inspection_body("Q-portion2", [insp_line(arrival["line_ids"][0], 5, 0, portion: 2)]))
  end

  # IN02-06
  test "IN02-06 inspection and receipt limits keep what was already accepted" do
    ids = flow("6", plan: 100, arrive: 100, pass: 90, fail: 10)
    zero = flow("6z", plan: 10, arrive: 10, pass: 10)
    assert_rejected(:inspection, inspection_body("QZ", [insp_line(zero[:arrival_line], 0, 0, portion: 2)]), 422, "INSPECTION_LIMIT")

    line = { arrival_line_id: ids[:arrival_line], inspection_id: ids[:inspection] }
    ok(:receipt, receipt_post_body("RC-60", [line.merge(confirmed_qty: 60)]))
    ok(:receipt, receipt_post_body("RC-30", [line.merge(confirmed_qty: 30)]))
    assert_equal 90, custody("ACCEPT")
    assert_rejected(:receipt, receipt_post_body("RC-X", [line.merge(confirmed_qty: "0.001")]), 422, "PASS_LIMIT")
    other = { arrival_line_id: ids[:arrival_line], inspection_id: zero[:inspection], confirmed_qty: 1 }
    assert_rejected(:receipt, receipt_post_body("RC-B", [other]), 422, "BASIS")
    assert_equal 90, custody("ACCEPT")
    assert_equal 90, on_hand
  end

  # IN02-07
  test "IN02-07 a failed quantity of 10 is returned as 4 + 6 without touching stock; 6.001 is refused" do
    ids = flow("7", plan: 100, arrive: 100, pass: 90, fail: 10)
    ok(:return, return_body("RT-4", [{ arrival_line_id: ids[:arrival_line], return_qty: 4 }]))
    rows_before = BusinessEngine::CustodyMovement.where(move_type: "RETURN").count
    assert_rejected(:return, return_body("RT-X", [{ arrival_line_id: ids[:arrival_line], return_qty: "6.001" }]), 422, "FAIL_LIMIT")
    assert_equal 4, custody("RETURN")
    ok(:return, return_body("RT-6", [{ arrival_line_id: ids[:arrival_line], return_qty: 6 }]))
    assert_equal [rows_before + 1, 10], [BusinessEngine::CustodyMovement.where(move_type: "RETURN").count, custody("RETURN")]
    assert_equal 2, BusinessEngine::CustodyMovement.where(move_type: "RETURN").count
    assert_equal [0, 0, 0], [on_hand, BusinessEngine::StockLedger.count, BusinessEngine::WorkEvent.count]
    assert_rejected(:return, return_body("RT-Y", [{ arrival_line_id: ids[:arrival_line], return_qty: "0.001" }]), 422, "FAIL_LIMIT")
  end

  # IN02-08
  test "IN02-08 resending a step returns the first answer; the same key with other content is REQUEST_CONFLICT" do
    ids = flow("8", plan: 100, arrive: 100, pass: 90, fail: 10)
    # Replays of the steps done by flow(): identical bodies.
    replays = {
      plan: plan_body("P-8", "PO-8", [100]),
      arrival: arrival_body("A-8", "AR-8", [arr_line(ids[:plan_line], 100)]),
      inspection: inspection_body("Q-8", [insp_line(ids[:arrival_line], 90, 10)])
    }
    changed = {
      plan: plan_body("P-8", "PO-8", [99]),
      arrival: arrival_body("A-8", "AR-8", [arr_line(ids[:plan_line], 99)]),
      inspection: inspection_body("Q-8", [insp_line(ids[:arrival_line], 80, 20)])
    }
    ok(:receipt, receipt_post_body("RC-8", [{ arrival_line_id: ids[:arrival_line], inspection_id: ids[:inspection], confirmed_qty: 50 }]))
    ok(:return, return_body("RT-8", [{ arrival_line_id: ids[:arrival_line], return_qty: 5 }]))
    replays[:receipt] = receipt_post_body("RC-8", [{ arrival_line_id: ids[:arrival_line], inspection_id: ids[:inspection], confirmed_qty: 50 }])
    replays[:return] = return_body("RT-8", [{ arrival_line_id: ids[:arrival_line], return_qty: 5 }])
    changed[:receipt] = receipt_post_body("RC-8", [{ arrival_line_id: ids[:arrival_line], inspection_id: ids[:inspection], confirmed_qty: 51 }])
    changed[:return] = return_body("RT-8", [{ arrival_line_id: ids[:arrival_line], return_qty: 6 }])

    first = {}
    # The first answer of each step is read from a fresh replay of the original (bodies equal to the first call).
    %i[plan arrival inspection receipt return].each do |kind|
      before = business_snapshot
      api(kind, replays.fetch(kind))
      assert_response :ok, "#{kind} replay: #{response.body}"
      first[kind] = json
      assert_equal before, business_snapshot, "#{kind} replay must add no row"
      api(kind, changed.fetch(kind))
      assert_response :conflict
      assert_equal "REQUEST_CONFLICT", error_code
      assert_equal before, business_snapshot
    end
    assert_equal ids[:plan_id], first[:plan]["inbound_id"]
    assert_equal [ids[:arrival_line]], first[:arrival]["line_ids"]

    # A new key with the old source_id still meets the receipt duplicate rule.
    dup = receipt_post_body("RC-8-NEW", [{ arrival_line_id: ids[:arrival_line], inspection_id: ids[:inspection], confirmed_qty: 50 }], source_id: "RC-8")
    assert_rejected(:receipt, dup, 409, "DUPLICATE_EVENT")
  end

  # IN02-09
  test "IN02-09 a failure on a later line or after the first inserts rolls the whole document back; the same key then runs once" do
    plan = ok(:plan, plan_body("P", "PO-9", [10, 10]))
    p1, p2 = plan["line_ids"]
    over = arrival_body("A-9", "AR-9", [arr_line(p1, 10), arr_line(p2, 11)]) # the second line breaks the limit
    assert_rejected(:arrival, over, 422, "PLAN_LIMIT")
    assert_equal [0, 0], [BusinessEngine::Arrival.count, BusinessEngine::CustodyMovement.count]

    fixed = arrival_body("A-9", "AR-9", [arr_line(p1, 10), arr_line(p2, 10)]) # same failed key, cause removed
    first = ok(:arrival, fixed)
    assert_equal [1, 2, 2], [BusinessEngine::Arrival.count, BusinessEngine::ArrivalLine.count, BusinessEngine::CustodyMovement.count]
    ok(:arrival, fixed)
    assert_equal first, json
    assert_equal [1, 2, 2], [BusinessEngine::Arrival.count, BusinessEngine::ArrivalLine.count, BusinessEngine::CustodyMovement.count]

    # Injected fault right after the arrival history (custody row) of the second line: everything is rolled back.
    plan2 = ok(:plan, plan_body("P2", "PO-9B", [10, 10]))
    body = arrival_body("A-9B", "AR-9B", plan2["line_ids"].map { |id| arr_line(id, 10) })
    before = business_snapshot
    calls = 0
    original = BusinessEngine::CustodyMovement.method(:create!)
    injected = lambda do |*args, **kw|
      calls += 1
      raise ActiveRecord::StatementInvalid, "injected fault" if calls == 2
      original.call(*args, **kw)
    end
    BusinessEngine::CustodyMovement.stub(:create!, injected) { api(:arrival, body) }
    assert_response :internal_server_error
    assert_equal "DB_ERROR", error_code
    assert_equal before, business_snapshot
    ok(:arrival, body) # fault removed, same key
    assert_equal [2, 4, 4], [BusinessEngine::Arrival.count, BusinessEngine::ArrivalLine.count, BusinessEngine::CustodyMovement.count]
  end

  # IN02-10 (legacy part)
  test "IN02-10 legacy: no, wrong or missing token; scope outside the list; other owner's plan; revoked scope never replays" do
    body = plan_body("P", "PO-10", [10])
    BusinessEngine::Executor.stub(:call, ->(*, **) { flunk "the engine must not be called" }) do
      PATHS.except(:receipt).each_key do |kind|
        api(kind, body, token: nil)
        assert_response :unauthorized
        api(kind, body, token: "wrong-token-0123456789")
        assert_response :unauthorized
        assert_equal "UNAUTHORIZED", error_code
      end
      configure_wms(api_token: "")
      api(:plan, body)
      assert_response :service_unavailable
      assert_equal "AUTH_NOT_CONFIGURED", error_code
      configure_wms(api_token: WmsTestDatabase::TOKEN)
    end

    # allowed pairs: 1:1 only. Owner 2 is not allowed on any of the four paths.
    assert_rejected(:plan, plan_body("P2", "PO-10B", [10], owner_id: 2), 403, "DENIED")
    assert_rejected(:arrival, arrival_body("A2", "AR-10", [arr_line(1, 1)], owner_id: 2), 403, "DENIED")
    assert_rejected(:inspection, inspection_body("Q2", [insp_line(1, 1, 0)], owner_id: 2), 403, "DENIED")
    assert_rejected(:return, return_body("R2", [{ arrival_line_id: 1, return_qty: 1 }], owner_id: 2), 403, "DENIED")

    # A reference that belongs to another pair is SCOPE (403), the whole document is rolled back.
    configure_wms(allowed_scopes: "1:1,1:2")
    other = ok(:plan, plan_body("P-o2", "PO-10C", [10], owner_id: 2))
    assert_rejected(:arrival, arrival_body("A-x", "AR-10X", [arr_line(other["line_ids"][0], 5)]), 403, "SCOPE")
    arrival_other = ok(:arrival, arrival_body("A-o2", "AR-10Y", [arr_line(other["line_ids"][0], 5)], owner_id: 2))
    assert_rejected(:inspection, inspection_body("Q-x", [insp_line(arrival_other["line_ids"][0], 5, 0)]), 403, "SCOPE")
    assert_rejected(:return, return_body("R-x", [{ arrival_line_id: arrival_other["line_ids"][0], return_qty: 1 }]), 403, "SCOPE")

    # After the permission is withdrawn the stored result of the same key is not shown.
    ok(:plan, body)
    configure_wms(allowed_scopes: "1:2")
    api(:plan, body)
    assert_response :forbidden
    assert_equal({ "error" => { "code" => "DENIED" } }, json)
  end

  # IN02-11
  test "IN02-11 request shape: bad JSON, unknown and server-only keys, missing fields, line counts, size, number forms" do
    api(:plan, nil, raw: "{not json")
    assert_response :bad_request
    assert_equal "BAD_JSON", error_code
    api(:arrival, nil, raw: "[1]")
    assert_equal "BAD_JSON", error_code

    BusinessEngine::Executor.stub(:call, ->(*, **) { flunk "the engine must not be called" }) do
      { plan: plan_body("K", "PO-11", [1]), arrival: arrival_body("K", "AR-11", [arr_line(1, 1)]),
        inspection: inspection_body("K", [insp_line(1, 1, 0)]), return: return_body("K", [{ arrival_line_id: 1, return_qty: 1 }]) }.each do |kind, body|
        %i[authorize business_day approval partial_policy source_system actor_id role bogus].each do |name|
          api(kind, body.merge(name => "x"))
          assert_response :bad_request
          assert_equal "UNKNOWN_PARAM", error_code
          assert_equal [name.to_s], json.dig("error", "params")
        end
        api(kind, body.merge(lines: [body[:lines][0].merge(authorize: 1)]))
        assert_equal ["lines[].authorize"], json.dig("error", "params")
      end
      # effective_date is only accepted for the plan; arrival, inspection and return take the server's business day
      [[:arrival, arrival_body("K", "AR-11", [arr_line(1, 1)])], [:inspection, inspection_body("K", [insp_line(1, 1, 0)])],
       [:return, return_body("K", [{ arrival_line_id: 1, return_qty: 1 }])]].each do |kind, body|
        api(kind, body.merge(effective_date: WmsTestDatabase::BUSINESS_DAY))
        assert_response :bad_request
        assert_equal "UNKNOWN_PARAM", error_code
      end
    end

    base = plan_body("K1", "PO-11A", [5])
    assert_rejected(:plan, base.except(:doc_no), 400, "FIELDS")
    assert_rejected(:plan, plan_body("K2", "PO-11B", [{ product_id: 1 }]), 400, "LINE_FIELDS")
    assert_rejected(:plan, plan_body("K3", "PO-11C", []), 400, "LINES")
    assert_rejected(:plan, plan_body("K4", "PO-11D", Array.new(101) { 1 }), 400, "LINES")
    assert_rejected(:plan, plan_body("K5", "PO-11E", ["1.0001"]), 400, "PRECISION")
    assert_rejected(:plan, plan_body("K6", "PO-11F", ["-1"]), 400, "PRECISION")
    assert_rejected(:plan, plan_body("K7", "PO-11G", [1.5]), 400, "PRECISION")
    assert_rejected(:plan, plan_body("K8", "PO-11H", ["1e3"]), 400, "PRECISION")
    assert_rejected(:plan, plan_body("K9", "PO-11I", [0]), 400, "QTY")

    api(:plan, nil, raw: "x" * (Api::BaseController::MAX_BODY_BYTES + 1))
    assert_response :content_too_large
    assert_equal "PAYLOAD_TOO_LARGE", error_code

    ok(:plan, plan_body("OK1", "PO-11J", [1]))
    ok(:plan, plan_body("OK100", "PO-11K", Array.new(100) { 1 }))
    assert_equal 100, json["line_ids"].size
    ok(:plan, plan_body("OK-DEC", "PO-11L", ["0.001"]))
    assert_equal 1, BusinessEngine::InboundLine.where(plan_base_qty: "0.001").count
  end

  # IN02-12
  test "IN02-12 closed days refuse new work but keep stored answers; planning may use an open future day" do
    ids = flow("12", plan: 20, arrive: 20, pass: 20)
    stored = { plan: plan_body("P-12", "PO-12", [20]) }
    ok(:plan, stored[:plan])
    first_plan = json

    %w[CLOSING CLOSED].each do |state|
      BusinessEngine::BePeriod.where(business_day: WmsTestDatabase::BUSINESS_DAY).update_all(status: state)
      assert_rejected(:plan, plan_body("N-P", "PO-12N", [1]), 422, "CLOSED")
      assert_rejected(:arrival, arrival_body("N-A", "AR-12N", [arr_line(ids[:plan_line], 1)]), 422, "CLOSED")
      assert_rejected(:inspection, inspection_body("N-Q", [insp_line(ids[:arrival_line], 1, 0, portion: 2)]), 422, "CLOSED")
      assert_rejected(:return, return_body("N-R", [{ arrival_line_id: ids[:arrival_line], return_qty: 1 }]), 422, "CLOSED")
      api(:plan, stored[:plan]) # a success before the closing is still answered
      assert_response :ok
      assert_equal first_plan, json
    end
    BusinessEngine::BePeriod.where(business_day: WmsTestDatabase::BUSINESS_DAY).update_all(status: "OPEN")

    ok(:plan, plan_body("F-P", "PO-12F", [5], effective_date: FUTURE_DAY)) # an open future day is allowed for a plan
    assert_equal "INBOUND_REGISTER", json["scenario"]
    line = { arrival_line_id: ids[:arrival_line], inspection_id: ids[:inspection], confirmed_qty: 5 }
    assert_rejected(:receipt, receipt_post_body("F-R", [line], effective_date: FUTURE_DAY), 422, "PERIOD_MISMATCH")
    assert_rejected(:plan, plan_body("F-M", "PO-12M", [5], effective_date: "2026-12-30"), 422, "PERIOD_MISSING")
  end

  # IN02-13 real two-connection write contention
  test "IN02-13 real lock held by a second connection: 503 BUSY, no change, the same key succeeds after the release" do
    body = plan_body("BUSY-1", "PO-13", [10])
    reconnect_with_timeout(30)
    before = business_snapshot
    locker = SQLite3::Database.new(wms_db_path.to_s)
    begin
      locker.execute("BEGIN IMMEDIATE")
      api(:plan, body)
      assert_response :service_unavailable
      assert_equal "BUSY", error_code
    ensure
      locker.execute("ROLLBACK") if locker.transaction_active?
      locker.close
    end
    assert_equal before, business_snapshot
    ok(:plan, body)
    assert_equal 1, BusinessEngine::InboundOrder.count
  end

  # IN02-13 substitute: scripted BUSY errors, not a real second writer
  test "IN02-13 substitute: BUSY twice then success is one call per attempt with the same key and day; 3 BUSY fail; a business error is not retried" do
    body = plan_body("BUSY-2", "PO-13S", [10])
    seen = []
    busy = -> { ActiveRecord::StatementTimeout.new("scripted BUSY") }
    real = BusinessEngine::Executor.method(:call)
    script = [busy, busy]
    stub = lambda do |code, input, **kw|
      seen << [code, input["request_key"], kw[:business_day]]
      fault = script.shift
      raise fault.call if fault

      real.call(code, input, **kw)
    end
    Wms::EngineGateway.stub(:sleep, nil) do
      BusinessEngine::Executor.stub(:call, stub) { api(:plan, body) }
    end
    assert_response :ok
    assert_equal 3, seen.size
    assert_equal [["INBOUND_REGISTER", "BUSY-2", WmsTestDatabase::BUSINESS_DAY]], seen.uniq

    seen.clear
    script = [busy, busy, busy, busy]
    before = business_snapshot
    Wms::EngineGateway.stub(:sleep, nil) do
      BusinessEngine::Executor.stub(:call, stub) { api(:plan, plan_body("BUSY-3", "PO-13T", [10])) }
    end
    assert_response :service_unavailable
    assert_equal "BUSY", error_code
    assert_equal 3, seen.size
    assert_equal before, business_snapshot

    seen.clear
    script = []
    BusinessEngine::Executor.stub(:call, stub) { api(:arrival, arrival_body("BIZ", "AR-13", [arr_line(999, 1)])) }
    assert_response :not_found # an unknown plan line is a business answer
    assert_equal 1, seen.size, "a business rejection is not retried"
  end

  # IN02-14
  test "IN02-14 regression: E1 to E5 hold on the new paths and every check view is clean" do
    flow("14", plan: 100, arrive: 100, pass: 90, fail: 10)
    assert_invariants_clean
    assert_equal [], ActiveRecord::Base.connection.select_rows("PRAGMA foreign_key_check")

    # E2: an outer transaction makes the engine refuse; the answer is a server fault, nothing is written
    before = business_snapshot
    ActiveRecord::Base.transaction do
      Wms::EngineGateway.inbound_register(plan_body("E2", "PO-E2", [1]))
    rescue BusinessEngine::Error => e
      assert_equal "OUTER_TRANSACTION", e.message
      raise ActiveRecord::Rollback
    end
    assert_equal before, business_snapshot

    # E2: no controller or gateway source opens a transaction
    sources = Dir[Rails.root.join("app/controllers/**/*.rb")] + [Rails.root.join("lib/wms/engine_gateway.rb").to_s]
    sources.each { |file| assert_no_match(/\btransaction\b/, File.read(file).gsub(/^\s*#.*$/, ""), file) }

    # the existing receipt contract is unchanged: its own five-line check set
    assert_equal %w[request_key source_id effective_date lines], Api::V1::ReceiptsController::FIELDS
    assert_equal %w[arrival_line_id inspection_id confirmed_qty], Api::V1::ReceiptsController::LINE_FIELDS
  end
end
