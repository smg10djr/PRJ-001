require "test_helper"

# AUTH-04 user mode on POST /api/v1/receipts. AT01~06, 10~12, 14, 15, 17, 19 of PRJ-001-AUTH-03-tests.md.
# Every case compares the business tables (and the audit rows) before and after.
class Api::V1::ReceiptsAuthTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport

  JSON_HEADERS = { "Content-Type" => "application/json" }.freeze

  setup do
    setup_auth!
    make_user("alice", "RECEIVER", "INBOUND", "RETURNER") # the originating executor
    make_user("bob", "RECEIVER")                           # same scope, someone else
  end

  def issue_doc(code, key, items, owner: 1, **extra)
    input = { warehouse_id: 1, owner_id: owner, request_key: key, lines: items }.merge(extra)
    BusinessEngine::Executor.call(code, input, authorize: allow_all).fetch("line_ids")
  end

  def add_owner_two!
    ActiveRecord::Base.connection.execute("INSERT INTO stock_avail_ctrl VALUES (1,2,1,0)")
  end

  def basis(tag, qty: 40, owner: 1)
    plan = issue_doc("INBOUND_REGISTER", "P#{tag}", [{ product_id: 1, plan_base_qty: qty }], owner: owner, doc_no: "P#{tag}")
    arr = issue_doc("ARRIVAL_REGISTER", "A#{tag}", [{ inbound_line_id: plan[0], actual_product_id: 1, lot_id: nil, arrived_base_qty: qty }],
                    owner: owner, doc_no: "A#{tag}", dock_location_id: 1)
    ins = issue_doc("INSPECTION_REGISTER", "I#{tag}", [{ arrival_line_id: arr[0], portion_no: 1, pass_qty: qty, fail_qty: 0 }], owner: owner)
    { arrival_line_id: arr[0], inspection_id: ins[0] }
  end

  # One inbound order with two plan lines, both arrived and inspected (a receipt document needs one plan).
  def basis_pair(tag)
    plan = issue_doc("INBOUND_REGISTER", "P#{tag}", Array.new(2) { { product_id: 1, plan_base_qty: 40 } }, doc_no: "P#{tag}")
    arr = issue_doc("ARRIVAL_REGISTER", "A#{tag}", plan.map { |id| { inbound_line_id: id, actual_product_id: 1, lot_id: nil, arrived_base_qty: 40 } },
                    doc_no: "A#{tag}", dock_location_id: 1)
    ins = issue_doc("INSPECTION_REGISTER", "I#{tag}", arr.map { |id| { arrival_line_id: id, portion_no: 1, pass_qty: 40, fail_qty: 0 } })
    arr.zip(ins).map { |a, i| { arrival_line_id: a, inspection_id: i } }
  end

  def post_as(name, body, token: nil)
    headers = JSON_HEADERS.merge(name || token ? { "Authorization" => "Bearer #{token || token_for(name)}" } : {})
    post "/api/v1/receipts", params: JSON.generate(body), headers: headers
  end

  def error_code = response.parsed_body.dig("error", "code")
  def counts = business_counts + [Wms::Sql.value("SELECT count(*) FROM auth_audit")]
  def business_only = business_counts

  def no_engine_call
    called = 0
    BusinessEngine::Executor.stub(:call, ->(*, **) { called += 1 }) { yield }
    assert_equal 0, called, "the engine must not be called"
  end

  test "success writes exactly one COMMAND_COMMITTED row bound to the command and the grant used" do
    body = receipt_body("R1", [basis("a").merge(confirmed_qty: 30)])
    post_as("alice", body)
    assert_response :ok
    assert_equal [1, 1, 1, 1, 1], business_only
    audit = audit_rows("COMMAND_COMMITTED")
    assert_equal 1, audit.size
    row = audit.first
    assert_equal [@users["alice"], @users["alice"], "RECEIPT_CONFIRM", "ALLOW", Wms::Roles::POLICY_VERSION],
                 row.values_at(:actor_id, :checked_user_id, :action_code, :decision, :policy_version)
    assert_equal BusinessEngine::CommandReceipt.first.command_id, row[:command_id]
    assert_nil row[:doc_request_id]
    assert_equal grant_id_of("alice", "RECEIVER"), row[:grant_id]
    assert_auth_clean
    assert_invariants_clean
  end

  # AT01
  test "AT01 no token, expired, forged: 401 and the engine is never called" do
    body = receipt_body("R1", [{ arrival_line_id: 1, inspection_id: 1, confirmed_qty: 1 }])
    forged = other_verifier.issue(sub: "alice", exp: Time.now.to_i + 600)
    before = table_snapshot
    no_engine_call do
      post_as(nil, body)
      assert_response :unauthorized
      post_as("alice", body, token: token_for("alice", exp: Time.now.to_i - 5))
      assert_response :unauthorized
      post_as(nil, body, token: forged)
      assert_response :unauthorized
      assert_equal "UNAUTHORIZED", error_code
    end
    assert_equal before, table_snapshot
  end

  # AT02
  test "AT02 verifier not configured: 503 even when the shared test token is also sent" do
    configure_wms(verifier: nil)
    body = receipt_body("R1", [{ arrival_line_id: 1, inspection_id: 1, confirmed_qty: 1 }])
    no_engine_call do
      post "/api/v1/receipts", params: JSON.generate(body),
           headers: JSON_HEADERS.merge("Authorization" => "Bearer #{WmsTestDatabase::TOKEN}")
    end
    assert_response :service_unavailable
    assert_equal "AUTH_NOT_CONFIGURED", error_code
  end

  test "AT02 the shared token is not a user token even when a verifier exists" do
    no_engine_call { post_as(nil, receipt_body("R1", [{ arrival_line_id: 1, inspection_id: 1, confirmed_qty: 1 }]), token: WmsTestDatabase::TOKEN) }
    assert_response :unauthorized
  end

  # AT03
  test "AT03 unmapped and disabled users are 403; identity fields in the body are 400" do
    body = receipt_body("R1", [{ arrival_line_id: 1, inspection_id: 1, confirmed_qty: 1 }])
    no_engine_call do
      post_as(nil, body, token: @verifier.issue(sub: "ghost", exp: Time.now.to_i + 600))
      assert_response :forbidden
      Wms::UserAdmin.disable!(@admin, user_id: @users["bob"])
      post_as("bob", body)
      assert_response :forbidden
    end
    %w[actor_id approver_id approval role user_id].each do |field|
      post_as("alice", body.merge(field => 7))
      assert_response :bad_request
      assert_equal "UNKNOWN_PARAM", error_code
      assert_includes response.parsed_body.dig("error", "params"), field
    end
    assert_equal [0, 0, 0, 0, 0], business_only
  end

  # AT04
  test "AT04 a request in another owner's scope is answered like a missing line and writes a DENIED row, no business change" do
    add_owner_two!
    other = basis("o2", owner: 2)
    before = business_only
    post_as("alice", receipt_body("R2", [other.merge(confirmed_qty: 10)]))
    assert_response :not_found
    assert_equal({ "code" => "NOT_FOUND", "line_no" => 1 }, response.parsed_body["error"])
    assert_equal before, business_only
    denied = audit_rows("DENIED")
    assert_equal 1, denied.size
    assert_equal ["DENY", "NO_GRANT", @users["alice"]], denied.first.values_at(:decision, :reason_code, :actor_id)
    assert_nil denied.first[:grant_id]
    assert_equal [], audit_rows("COMMAND_COMMITTED")
  end

  # AT05
  test "AT05 one line of another owner rejects the whole document; two good lines make one command" do
    add_owner_two!
    good, good2 = basis_pair("g")
    foreign = basis("f1", owner: 2)
    make_user("carol", "RECEIVER")
    Wms::UserAdmin.grant!(@admin, user_id: @users["carol"], warehouse_id: 1, owner_id: 2, role: "RECEIVER")
    before = business_only
    post_as("alice", receipt_body("R3", [good.merge(confirmed_qty: 5), foreign.merge(confirmed_qty: 5)]))
    assert_response :not_found
    assert_equal 1, audit_rows("DENIED").size
    post_as("carol", receipt_body("R3b", [good.merge(confirmed_qty: 5), foreign.merge(confirmed_qty: 5)]))
    assert_response :unprocessable_content
    assert_equal "DOCUMENT_SCOPE", error_code
    assert_equal before, business_only
    post_as("alice", receipt_body("R4", [good.merge(confirmed_qty: 5), good2.merge(confirmed_qty: 5)]))
    assert_response :ok
    assert_equal 1, BusinessEngine::CommandReceipt.count
    assert_equal 1, audit_rows("COMMAND_COMMITTED").size
  end

  # OPEN-02: no order of the lines and no missing product tells a hidden line from a missing one.
  test "a line of an owner without any role answers exactly like a missing line, wherever it stands" do
    add_owner_two!
    good = basis("h").merge(confirmed_qty: 5)
    foreign = basis("h2", owner: 2).merge(confirmed_qty: 5)
    blank = basis("h3", owner: 2).merge(confirmed_qty: 5)
    ActiveRecord::Base.connection.execute("UPDATE arrival_line SET actual_product_id=NULL, lot_id=NULL WHERE arrival_line_id=#{blank[:arrival_line_id]}")
    none = { arrival_line_id: 999_999, inspection_id: 999_999, confirmed_qty: 5 }
    before = business_only
    answer = lambda do |lines|
      post_as("alice", receipt_body("H#{SecureRandom.hex(3)}", lines))
      [response.status, response.body]
    end
    [[:x], [good, :x], [:x, good], [:x, none], [none, :x], [good, :x, none]].each do |lines|
      missing, *hidden = [none, foreign, blank].map { |row| answer.(lines.map { |line| line == :x ? row : line }) }
      assert_equal 404, missing.first
      assert_equal [missing] * 2, hidden, lines.inspect
    end
    make_user("dora", "VIEWER") # any role on the pair: the refusal is told as before
    post_as("dora", receipt_body("H9", [good]))
    assert_equal [403, "DENIED"], [response.status, error_code]
    assert_equal before, business_only
    assert_auth_clean
  end

  # AT06
  test "AT06 a grant revoked right after the pre-check is refused inside the engine transaction" do
    body = receipt_body("R5", [basis("r").merge(confirmed_qty: 5)])
    revoker = Class.new(Wms::ExecutionPolicy) do
      def initialize(hook:, **kw) = (super(**kw); @hook = hook)
      def call(code, scope) = super.tap { |ok| @hook.call if ok }
    end
    hook = -> { Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("alice", "RECEIVER")) }
    before = business_only
    Wms::EngineGateway.stub(:authorize_for, ->(principal, action) { revoker.new(hook: hook, principal: principal, action: action) }) do
      post_as("alice", body)
    end
    assert_response :forbidden
    assert_equal before, business_only
    assert_equal ["GRANT_REVOKED"], audit_rows("DENIED").map { |r| r[:reason_code] }
    assert_auth_clean
  end

  # AT10
  test "AT10 a failing success audit rolls the whole request back" do
    body = receipt_body("R6", [basis("s").merge(confirmed_qty: 5)])
    before = business_only
    failing = ->(**kw) { kw[:kind] == "COMMAND_COMMITTED" ? raise("audit down") : :ok }
    assert_raises(RuntimeError) do
      Wms::Audit.stub(:write!, failing) { Wms::EngineGateway.receipt_confirm(body, principal: principal_for("alice")) }
    end
    assert_equal before, business_only
    assert_equal [], audit_rows("COMMAND_COMMITTED")
    post_as("alice", body) # the same request succeeds afterwards: nothing was half stored
    assert_response :ok
  end

  test "AT10 a failing replay audit keeps the earlier success and returns nothing" do
    body = receipt_body("R7", [basis("t").merge(confirmed_qty: 5)])
    post_as("alice", body)
    assert_response :ok
    before = table_snapshot
    failing = ->(**kw) { kw[:kind] == "REPLAY_ALLOWED" ? raise("audit down") : :ok }
    assert_raises(RuntimeError) do
      Wms::Audit.stub(:write!, failing) { Wms::EngineGateway.receipt_confirm(body, principal: principal_for("alice")) }
    end
    assert_equal before, table_snapshot
  end

  # AT11, AT19, D13
  test "AT11 only the originating user replays; others get 403, a changed body gets 409, nothing new is consumed" do
    body = receipt_body("R8", [basis("u").merge(confirmed_qty: 30)])
    post_as("alice", body)
    first = response.parsed_body
    stock = BusinessEngine::StockSlice.sum(:on_hand_qty)
    before = business_only
    post_as("alice", body)
    assert_response :ok
    assert_equal first, response.parsed_body
    assert_equal ["REPLAY_ALLOWED"], audit_rows("REPLAY_ALLOWED").map { |r| r[:kind] }
    post_as("bob", body)
    assert_response :forbidden
    assert_not_equal first, response.parsed_body
    changed = body.merge(lines: [body[:lines].first.merge(confirmed_qty: 31)])
    post_as("bob", changed)
    assert_response :forbidden # the hash comparison result is not shown to a stranger
    post_as("alice", changed)
    assert_response :conflict
    assert_equal "REQUEST_CONFLICT", error_code
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("alice", "RECEIVER"))
    post_as("alice", body)
    assert_response :forbidden
    assert_equal before, business_only
    assert_equal stock, BusinessEngine::StockSlice.sum(:on_hand_qty)
    assert_equal 1, audit_rows("COMMAND_COMMITTED").size
  end

  test "AT19 legacy mode keeps SC-04; a legacy result is refused in user mode and nothing is re-executed" do
    configure_wms(auth_mode: "legacy")
    body = receipt_body("R9", [basis("v").merge(confirmed_qty: 30)])
    post "/api/v1/receipts", params: JSON.generate(body), headers: JSON_HEADERS.merge("Authorization" => "Bearer #{WmsTestDatabase::TOKEN}")
    assert_response :ok
    legacy_result = response.parsed_body
    post "/api/v1/receipts", params: JSON.generate(body), headers: JSON_HEADERS.merge("Authorization" => "Bearer #{WmsTestDatabase::TOKEN}")
    assert_equal legacy_result, response.parsed_body
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM auth_audit WHERE kind IN ('COMMAND_COMMITTED','REPLAY_ALLOWED','DENIED')")
    configure_wms(auth_mode: "user")
    before = business_only
    post_as("alice", body)
    assert_response :forbidden
    assert_equal before, business_only
    assert_equal "DENIED", error_code
    assert_equal ["NOT_ORIGIN"], audit_rows("DENIED").map { |r| r[:reason_code] }
  end

  # AT12
  test "AT12 a request-key race: the loser is rechecked in a new transaction and sees nothing of the winner" do
    body = receipt_body("R10", [basis("w").merge(confirmed_qty: 5)])
    post_as("alice", body)
    assert_response :ok
    before = business_only
    original = BusinessEngine::CommandReceipt.method(:find_by)
    calls = 0
    hide_first = ->(*a, **k) { (calls += 1) == 1 ? nil : original.call(*a, **k) }
    error = assert_raises(BusinessEngine::Error) do
      BusinessEngine::CommandReceipt.stub(:find_by, hide_first) do
        Wms::EngineGateway.receipt_confirm(body, principal: principal_for("bob"))
      end
    end
    assert_equal "DENIED", error.message
    assert_equal before, business_only
    assert_equal 1, audit_rows("COMMAND_COMMITTED").size # the unique origin index was never hit again
    assert_equal ["NOT_OWNER"], audit_rows("DENIED").map { |r| r[:reason_code] }
  end

  # AT14, AT15
  test "AT14 each BUSY retry builds a new policy and rechecks; three BUSY in a row end as 503 with no partial write" do
    body = receipt_body("R11", [basis("x").merge(confirmed_qty: 5)])
    built = []
    real = Wms::EngineGateway.method(:authorize_for)
    spy = ->(principal, action) { real.call(principal, action).tap { |p| built << p } }
    busy = ->(*, **) { raise ActiveRecord::StatementTimeout, "busy" }
    before = table_snapshot
    Wms::EngineGateway.stub(:authorize_for, spy) do
      BusinessEngine::Executor.stub(:call, busy) do
        assert_raises(ActiveRecord::StatementTimeout) { Wms::EngineGateway.receipt_confirm(body, principal: principal_for("alice")) }
      end
    end
    assert_equal 3, built.size
    assert_equal 3, built.map(&:object_id).uniq.size
    assert_equal before, table_snapshot
    assert_equal 503, Wms::ErrorMapper.call(ActiveRecord::StatementTimeout.new("busy")).status
  end

  test "AT14 a grant revoked during a BUSY wait is refused on the next attempt" do
    body = receipt_body("R12", [basis("y").merge(confirmed_qty: 5)])
    real = BusinessEngine::Executor.method(:call)
    attempts = 0
    flaky = lambda do |*args, **kw|
      attempts += 1
      if attempts == 1
        Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("alice", "RECEIVER"))
        raise ActiveRecord::StatementTimeout, "busy"
      end
      real.call(*args, **kw)
    end
    before = business_only
    error = BusinessEngine::Executor.stub(:call, flaky) do
      assert_raises(BusinessEngine::Error) { Wms::EngineGateway.receipt_confirm(body, principal: principal_for("alice")) }
    end
    assert_equal "DENIED", error.message
    assert_equal 2, attempts
    assert_equal before, business_only
  end

  test "AT15 a business refusal is never retried; only BUSY is" do
    calls = 0
    refuse = ->(*, **) { calls += 1; raise BusinessEngine::Error, "MANAGER_REQUIRED" }
    BusinessEngine::Executor.stub(:call, refuse) do
      assert_raises(BusinessEngine::Error) { Wms::EngineGateway.receipt_confirm({}, principal: principal_for("alice")) }
    end
    assert_equal 1, calls
  end

  # AT17
  test "AT17 documents, receipts and batches leave separate audit rows with no cross reference" do
    plan = nil
    p = ->(name, action) { Wms::ExecutionPolicy.new(principal: principal_for(name), action: action) }
    plan = BusinessEngine::Executor.call("INBOUND_REGISTER", { warehouse_id: 1, owner_id: 1, request_key: "D1", doc_no: "D1",
      lines: [{ product_id: 1, plan_base_qty: 90 }] }, authorize: p.("alice", "INBOUND_REGISTER"))
    arr = BusinessEngine::Executor.call("ARRIVAL_REGISTER", { warehouse_id: 1, owner_id: 1, request_key: "D2", doc_no: "D2", dock_location_id: 1,
      lines: [{ inbound_line_id: plan["line_ids"][0], actual_product_id: 1, lot_id: nil, arrived_base_qty: 90 }] },
      authorize: p.("alice", "ARRIVAL_REGISTER"))
    ins = BusinessEngine::Executor.call("INSPECTION_REGISTER", { warehouse_id: 1, owner_id: 1, request_key: "D3",
      lines: [{ arrival_line_id: arr["line_ids"][0], portion_no: 1, pass_qty: 80, fail_qty: 10 }] }, authorize: p.("alice", "INSPECTION_REGISTER"))
    BusinessEngine::Executor.call("CUSTODY_RETURN", { warehouse_id: 1, owner_id: 1, request_key: "D4",
      lines: [{ arrival_line_id: arr["line_ids"][0], return_qty: 10 }] }, authorize: p.("alice", "CUSTODY_RETURN"))
    docs = audit_rows("COMMAND_COMMITTED")
    assert_equal 4, docs.size
    assert(docs.all? { |r| r[:command_id].nil? && r[:doc_request_id] })
    assert_equal docs.map { |r| r[:doc_request_id] }.sort, BusinessEngine::BeDocRequest.pluck(:request_id).sort
    assert_equal 4, docs.map { |r| r[:attempt_id] }.uniq.size

    row = { arrival_line_id: arr["line_ids"][0], inspection_id: ins["line_ids"][0] }
    batch = [receipt_body("B1", [row.merge(confirmed_qty: 10)]), receipt_body("B2", [row.merge(confirmed_qty: 20)])]
    out = BusinessEngine::Executor.batch("RECEIPT_CONFIRM", batch, authorize: p.("alice", "RECEIPT_CONFIRM"))
    assert_equal %w[OK OK], out.map { |r| r["status"] }
    commands = audit_rows("COMMAND_COMMITTED").select { |r| r[:command_id] }
    assert_equal 2, commands.size
    assert_equal BusinessEngine::CommandReceipt.pluck(:command_id).sort, commands.map { |r| r[:command_id] }.sort
    assert(commands.all? { |r| r[:doc_request_id].nil? })
    assert_equal 2, commands.map { |r| r[:attempt_id] }.uniq.size
    assert_auth_clean
  end
end
