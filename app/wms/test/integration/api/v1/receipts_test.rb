require "test_helper"

# P09-01 반입확정 API. Test ids follow docs/40-tasks/PRJ-001-P09-01.md (P09-01-Txx).
# Expected values are written by hand from the receipt rules, not read back from the engine.
class Api::V1::ReceiptsTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase

  JSON_HEADERS = { "Content-Type" => "application/json" }.freeze

  def post_receipt(body, token: WmsTestDatabase::TOKEN, raw: nil)
    headers = JSON_HEADERS.dup
    headers["Authorization"] = "Bearer #{token}" if token
    post "/api/v1/receipts", params: raw || JSON.generate(body), headers: headers
  end

  def error_code = response.parsed_body.dig("error", "code")

  def confirmed_body(key = "R-001", qty: 30, arrived: 40, tag: "X1")
    basis = prepare_receipt_basis(tag, arrived_qty: arrived)
    receipt_body(key, [basis.merge(confirmed_qty: qty)])
  end

  # T01
  test "T01 confirms a receipt and moves 30 into stock" do
    body = confirmed_body(qty: 30)
    post_receipt(body)

    assert_response :ok
    json = response.parsed_body
    assert_equal "RECEIPT_CONFIRM", json["scenario"]
    assert_equal [1], json["lines"].map { |l| l["line_no"] }
    assert_equal [1, 1, 1, 1, 1], business_counts # command, receipt, line, event, ledger leg
    line = BusinessEngine::ReceiptLine.find(json["lines"].first["receipt_line_id"])
    assert_equal json["receipt_id"], line.receipt_id
    assert_equal body[:lines].first[:inspection_id], line.inspection_id
    assert_equal 30, BusinessEngine::StockSlice.sum(:on_hand_qty)
    assert_equal 30, BusinessEngine::StockLedger.sum(:on_hand_delta)
    assert_equal 30, BusinessEngine::CustodyMovement.where(move_type: "ACCEPT").sum(:qty)
    assert_invariants_clean # T10
  end

  # T02 (E3)
  test "T02 sending the same request twice returns the stored result and adds no rows" do
    body = confirmed_body
    post_receipt(body)
    first = response.parsed_body
    before = table_snapshot

    post_receipt(body)

    assert_response :ok
    assert_equal first, response.parsed_body
    assert_equal before, table_snapshot
  end

  # T03 (E3)
  test "T03 the same key with different content is refused as REQUEST_CONFLICT" do
    body = confirmed_body(qty: 30)
    post_receipt(body)
    before = table_snapshot

    changed = body.merge(lines: [body[:lines].first.merge(confirmed_qty: 31)])
    post_receipt(changed)

    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", error_code
    assert_equal before, table_snapshot
  end

  # T04 (E1)
  test "T04 fields the server owns are refused and never reach the engine" do
    body = confirmed_body
    before = table_snapshot
    BusinessEngine::Executor.stub(:call, ->(*, **) { flunk "the engine must not be called" }) do
      { authorize: true, business_day: BUSINESS_DAY, approval: 1, partial_policy: true }.each do |name, value|
        post_receipt(body.merge(name => value))
        assert_response :bad_request
        assert_equal "UNKNOWN_PARAM", error_code
        assert_equal [name.to_s], response.parsed_body.dig("error", "params")
      end
      nested = body.merge(lines: [body[:lines].first.merge(authorize: true)])
      post_receipt(nested)
      assert_response :bad_request
      assert_equal ["lines[].authorize"], response.parsed_body.dig("error", "params")
    end
    assert_equal before, table_snapshot
  end

  test "T04 the business day comes from the server, not from the request" do
    body = confirmed_body
    configure_wms(business_day_provider: -> { "2026-12-16" }) # the engine opens only 2026-12-15
    before = table_snapshot

    post_receipt(body) # effective_date 2026-12-15 no longer matches the server day

    assert_response :unprocessable_entity
    assert_equal "PERIOD_MISMATCH", error_code
    assert_equal before, table_snapshot
  end

  # T05 (E2)
  test "T05 commits without OUTER_TRANSACTION, and an outer transaction would be refused" do
    body = confirmed_body
    refute ActiveRecord::Base.connection.transaction_open?

    post_receipt(body)
    assert_response :ok
    assert_equal [1, 1, 1, 1, 1], business_counts

    other = confirmed_body("R-002", tag: "X2")
    error = assert_raises(BusinessEngine::Error) do
      ActiveRecord::Base.transaction { Wms::EngineGateway.receipt_confirm(other) }
    end
    assert_equal "OUTER_TRANSACTION", error.message
  end

  # T06 (E4)
  test "T06 confirming more than the passed quantity answers 422 and changes nothing" do
    body = confirmed_body(qty: 50, arrived: 40)
    before = table_snapshot

    post_receipt(body)

    assert_response :unprocessable_entity
    assert_equal "PASS_LIMIT", error_code
    assert_equal 1, response.parsed_body.dig("error", "line_no")
    assert_equal before, table_snapshot
  end

  # T07 (E4)
  test "T07 an unknown arrival line answers 404 with its line number" do
    body = receipt_body("R-404", [{ arrival_line_id: 99_999, inspection_id: 99_999, confirmed_qty: 1 }])
    before = table_snapshot

    post_receipt(body)

    assert_response :not_found
    assert_equal "NOT_FOUND", error_code
    assert_equal 1, response.parsed_body.dig("error", "line_no")
    assert_equal before, table_snapshot
  end

  # T08 (E1, E4)
  test "T08 a warehouse and owner the server does not allow answers 403" do
    body = confirmed_body
    configure_wms(allowed_scopes: "2:2")
    before = table_snapshot

    post_receipt(body)

    assert_response :forbidden
    assert_equal "DENIED", error_code
    assert_equal before, table_snapshot
  end

  test "T08 with no scope configured everything is denied" do
    body = confirmed_body
    configure_wms(allowed_scopes: "")

    post_receipt(body)

    assert_response :forbidden
    assert_equal "DENIED", error_code
  end

  # T09 (E4) with a real SQLite lock held by a second connection
  test "T09 BUSY answers 503, changes nothing, and the same key succeeds once the lock is gone" do
    body = confirmed_body("R-BUSY", qty: 10, arrived: 10, tag: "B1")
    reconnect_with_timeout(30)
    before = table_snapshot

    locker = SQLite3::Database.new(wms_db_path.to_s)
    begin
      locker.execute("BEGIN IMMEDIATE")
      post_receipt(body)
      assert_response :service_unavailable
      assert_equal "BUSY", error_code
    ensure
      locker.execute("ROLLBACK") if locker.transaction_active?
      locker.close
    end
    assert_equal before, table_snapshot

    post_receipt(body) # same request_key
    assert_response :ok
    assert_equal [1, 1, 1, 1, 1], business_counts
  end

  # Authentication, fail closed
  test "requests without a valid token never reach the engine" do
    body = confirmed_body
    BusinessEngine::Executor.stub(:call, ->(*, **) { flunk "the engine must not be called" }) do
      post_receipt(body, token: nil)
      assert_response :unauthorized
      post_receipt(body, token: "wrong")
      assert_response :unauthorized
      assert_equal "UNAUTHORIZED", error_code

      configure_wms(api_token: "")
      post_receipt(body)
      assert_response :service_unavailable
      assert_equal "AUTH_NOT_CONFIGURED", error_code
    end
  end

  # Request shape. The engine owns value validation, the API only passes it through.
  test "malformed JSON and a missing field answer 400" do
    post_receipt(nil, raw: "{not json")
    assert_response :bad_request
    assert_equal "BAD_JSON", error_code

    post_receipt(nil, raw: "[1,2]")
    assert_response :bad_request
    assert_equal "BAD_JSON", error_code

    post_receipt({ request_key: "R-X", source_id: "R-X", effective_date: BUSINESS_DAY })
    assert_response :bad_request
    assert_equal "FIELDS", error_code
  end

  test "a quantity with too many decimals answers 400 with its line number" do
    basis = prepare_receipt_basis("X9", arrived_qty: 40)
    post_receipt(receipt_body("R-P", [basis.merge(confirmed_qty: "1.2345")]))

    assert_response :bad_request
    assert_equal "PRECISION", error_code
    assert_equal 1, response.parsed_body.dig("error", "line_no")
  end

  # --- documents with several lines (found by the independent review) --------------------------

  test "a two line document confirms both lines in one receipt" do
    first, second = prepare_receipt_bases("M1", [40, 25])
    post_receipt(receipt_body("R-M", [first.merge(confirmed_qty: 30), second.merge(confirmed_qty: 25)]))

    assert_response :ok
    assert_equal [1, 2], response.parsed_body["lines"].map { |l| l["line_no"] }
    assert_equal [1, 1, 2, 2, 2], business_counts
    assert_equal 55, BusinessEngine::StockSlice.sum(:on_hand_qty)
    assert_invariants_clean
  end

  test "when line 2 fails nothing of line 1 is kept" do
    first, second = prepare_receipt_bases("M2", [40, 25])
    before = table_snapshot

    post_receipt(receipt_body("R-M", [first.merge(confirmed_qty: 30), second.merge(confirmed_qty: 26)]))

    assert_response :unprocessable_entity
    assert_equal "PASS_LIMIT", error_code
    assert_equal 2, response.parsed_body.dig("error", "line_no")
    assert_equal before, table_snapshot
  end

  test "a passed inspection cannot be confirmed beyond its quantity across documents" do
    basis = prepare_receipt_basis("U1", arrived_qty: 40)
    post_receipt(receipt_body("R-U1", [basis.merge(confirmed_qty: 30)]))
    assert_response :ok

    post_receipt(receipt_body("R-U2", [basis.merge(confirmed_qty: 11)])) # 30 + 11 > 40
    assert_response :unprocessable_entity
    assert_equal "PASS_LIMIT", error_code

    post_receipt(receipt_body("R-U3", [basis.merge(confirmed_qty: 10)])) # 30 + 10 = 40
    assert_response :ok
    assert_equal 40, BusinessEngine::StockSlice.sum(:on_hand_qty)
  end

  test "the same source_id under another request_key is refused, never applied twice" do
    body = confirmed_body("R-S1")
    post_receipt(body)
    before = table_snapshot

    post_receipt(body.merge(request_key: "R-S2")) # same content
    assert_response :conflict
    assert_equal "DUPLICATE_EVENT", error_code

    changed = body.merge(request_key: "R-S3", lines: [body[:lines].first.merge(confirmed_qty: 31)])
    post_receipt(changed) # different content
    assert_response :conflict
    assert_equal "EVENT_CONFLICT", error_code
    assert_equal before, table_snapshot
  end

  test "101 lines are refused and 0 lines too" do
    line = { arrival_line_id: 1, inspection_id: 1, confirmed_qty: 1 }
    post_receipt(receipt_body("R-L", Array.new(101) { line }))
    assert_response :bad_request
    assert_equal "LINES", error_code

    post_receipt(receipt_body("R-L0", []))
    assert_response :bad_request
    assert_equal "LINES", error_code
  end

  # --- business day -----------------------------------------------------------------------------

  test "a future effective date is refused and a closed period only replays the old request" do
    # The engine's own registration also needs an open period, so prepare every document first.
    body = confirmed_body("R-D1")
    future = confirmed_body("R-D2", tag: "X3").merge(effective_date: "2026-12-20")
    late = confirmed_body("R-D3", tag: "X4")

    post_receipt(body)
    first = response.parsed_body

    post_receipt(future)
    assert_response :unprocessable_entity
    assert_equal "PERIOD_MISMATCH", error_code

    BusinessEngine::BePeriod.where(business_day: BUSINESS_DAY).update_all(status: "CLOSED")
    before = table_snapshot
    post_receipt(late)
    assert_response :unprocessable_entity
    assert_equal "CLOSED", error_code
    assert_equal before, table_snapshot

    post_receipt(body) # same request_key as before the closing
    assert_response :ok
    assert_equal first, response.parsed_body
  end

  # --- request edges ----------------------------------------------------------------------------

  test "a body over 1 MB is refused before the engine is called" do
    BusinessEngine::Executor.stub(:call, ->(*, **) { flunk "the engine must not be called" }) do
      post_receipt(nil, raw: "x" * (Api::BaseController::MAX_BODY_BYTES + 1))
    end
    assert_response :content_too_large
    assert_equal "PAYLOAD_TOO_LARGE", error_code
  end

  # Rails itself answers before the controller (HTML 400), so only the status is part of the contract.
  test "a body that is not valid UTF-8 is refused with 400 and changes nothing" do
    before = table_snapshot
    post_receipt(nil, raw: "{\"request_key\": \"\xFF\xFE\"}".b)
    assert_response :bad_request
    assert_equal before, table_snapshot
  end

  test "a token shorter than the minimum counts as not configured" do
    configure_wms(api_token: "short")
    post_receipt(confirmed_body, token: "short")
    assert_response :service_unavailable
    assert_equal "AUTH_NOT_CONFIGURED", error_code
  end
end
