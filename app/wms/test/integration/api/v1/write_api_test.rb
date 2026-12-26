require "test_helper"
require_relative "../../../support/outbound_chain"

# P09-05 IN05 (API contract): the eleven putaway, outbound and hold paths in user mode. X = (warehouse 1, owner 1),
# Y = (1, 2). Business rows are made through engine and API calls only. Expected values are written by hand.
class WriteApiTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include OutboundChain

  WRITE_ROLES = %w[PUTAWAY OUTBOUND PICKER SHIPPER HOLDER].freeze
  DAY = WmsTestDatabase::BUSINESS_DAY
  NOWHERE = 999_999
  COMMANDS = %w[putaways reservations allocations picks shipments stock-holds hold-releases].freeze
  DOCUMENTS = %w[putaway-tasks outbound-orders pick-tasks outbound-checks].freeze
  PATHS = %w[putaway-tasks putaways outbound-orders reservations allocations pick-tasks picks outbound-checks shipments stock-holds hold-releases].freeze
  KEYS = { "putaway-tasks" => %w[business_day line_ids scenario task_id version], "outbound-orders" => %w[business_day line_ids outbound_id scenario version],
           "pick-tasks" => %w[business_day line_ids scenario task_id version], "outbound-checks" => %w[business_day line_ids scenario version] }.freeze

  setup do
    setup_auth!
    add_masters!
    make_user("op", *WRITE_ROLES)
    make_user("op2", *WRITE_ROLES)
    make_user("view", "VIEWER")
    make_user("gus", *WRITE_ROLES, owner_id: 2)
    make_user("none")
  end

  # --- requests ---------------------------------------------------------------------------------------------------
  def send_to(path, body, as: "op", headers: nil, raw: nil)
    post "/api/v1/#{path}", params: raw || JSON.generate(body), headers: { "Content-Type" => "application/json" }.merge(headers || auth_header(as))
    [response.status, response.parsed_body.is_a?(Hash) ? response.parsed_body.dig("error", "code") : nil]
  end

  def accept(path, body, **kw)
    assert_equal [200, nil], send_to(path, body, **kw), "#{path}: #{response.body}"
    response.parsed_body
  end

  # A refusal: status and code, an error body of allowed keys only, and no business row changed (IN05-18).
  def refuse(expected, path, body, **kw)
    before = business_snapshot
    assert_equal expected, send_to(path, body, **kw), "#{path}: #{response.body}"
    assert_equal [["error"], []], [response.parsed_body.keys, response.parsed_body["error"].keys - %w[code line_no params]]
    assert_equal before, business_snapshot, "#{path}: a refused request changes no business row"
  end

  def doc(key, **rest) = { warehouse_id: 1, owner_id: 1, request_key: key }.merge(rest)
  def flat(key, **rest) = { request_key: key, source_id: key, effective_date: DAY }.merge(rest)

  # Stock of X received into the dock (engine calls only). Returns {receipt_line:, slice:}.
  def received!(tag = "r", qty = 90)
    plan = engine("INBOUND_REGISTER", doc("P#{tag}", doc_no: "P#{tag}", lines: [{ product_id: 1, plan_base_qty: qty }]))
    arrival = engine("ARRIVAL_REGISTER", doc("A#{tag}", doc_no: "A#{tag}", dock_location_id: 1,
      lines: [{ inbound_line_id: plan["line_ids"][0], actual_product_id: 1, lot_id: 1, arrived_base_qty: qty }]))
    check = engine("INSPECTION_REGISTER", doc("Q#{tag}", lines: [{ arrival_line_id: arrival["line_ids"][0], portion_no: 1, pass_qty: qty, fail_qty: 0 }]))
    line = engine("RECEIPT_CONFIRM", flat("R#{tag}", arrival_line_id: arrival["line_ids"][0], inspection_id: check["line_ids"][0], confirmed_qty: qty))["receipt_line_id"]
    { receipt_line: line, slice: BusinessEngine::ReceiptLine.find(line).slice_id }
  end

  def storage_slice(owner = 1) = Wms::Sql.value("SELECT s.slice_id FROM stock_slice s JOIN location l ON l.location_id=s.location_id WHERE l.location_type='STORAGE' AND s.owner_id=? AND s.on_hand_qty>0", owner)

  # Runs all eleven paths once on X and keeps what was sent: path => [body, result].
  def stages!
    stock = received!
    @sent = {}
    keep = ->(path, body) { (@sent[path] = [body, accept(path, body)]).last }
    move = keep.("putaway-tasks", doc("PT", task_no: "TP1", assigned_user_id: 1,
      lines: [{ receipt_line_id: stock[:receipt_line], from_slice_id: stock[:slice], to_location_id: 2, request_qty: "90" }]))
    keep.("putaways", flat("PA", task_line_id: move["line_ids"][0], move_qty: "90"))
    slice = storage_slice
    order = keep.("outbound-orders", doc("OB", ship_to_party_id: 2, ext_order_no: "SO1", split_no: 1, lines: [{ product_id: 1, request_qty: "80" }]))
    line = order["line_ids"][0]
    keep.("reservations", flat("RS", outbound_line_id: line, reserve_qty: "80"))
    claim = keep.("allocations", flat("AL", outbound_line_id: line, slice_id: slice, allocate_qty: "80"))["commitment_id"]
    pick = keep.("pick-tasks", doc("PK", task_no: "TK1", assigned_user_id: 1,
      lines: [{ commitment_id: claim, from_slice_id: slice, to_location_id: 3, request_qty: "80" }]))
    picked = keep.("picks", flat("PC", task_line_id: pick["line_ids"][0], pick_qty: "50"))["commitment_id"]
    keep.("outbound-checks", doc("CK", lines: [{ commitment_id: picked, pass_qty: "50", fail_qty: "0" }]))
    keep.("shipments", flat("SH", outbound_line_id: line, commitment_id: picked, ship_qty: "30"))
    hold = keep.("stock-holds", flat("HD", slice_id: slice, hold_qty: "5", hold_reason: "RECALL_REVIEW"))
    keep.("hold-releases", flat("HR", hold_id: hold["hold_id"]))
  end

  # A number of X for every command path, with the other fields valid: path => [field, number, rest].
  def targets
    stages! unless @sent
    body = ->(path) { @sent.fetch(path).first }
    { "putaways" => [:task_line_id, body.("putaways")[:task_line_id], { move_qty: 1 }],
      "reservations" => [:outbound_line_id, body.("reservations")[:outbound_line_id], { reserve_qty: 1 }],
      "allocations" => [:outbound_line_id, body.("allocations")[:outbound_line_id], { slice_id: body.("allocations")[:slice_id], allocate_qty: 1 }],
      "picks" => [:task_line_id, body.("picks")[:task_line_id], { pick_qty: 1 }],
      "shipments" => [:outbound_line_id, body.("shipments")[:outbound_line_id], { commitment_id: body.("shipments")[:commitment_id], ship_qty: 1 }],
      "stock-holds" => [:slice_id, body.("stock-holds")[:slice_id], { hold_qty: 1, hold_reason: "RECALL_REVIEW" }],
      "hold-releases" => [:hold_id, body.("hold-releases")[:hold_id], {}] }
  end

  # --- normal -------------------------------------------------------------------------------------------------------
  test "IN05-01~04 the eleven paths answer 200 with the contract keys, audit as the caller on channel API, and balance" do
    stages!
    assert_equal PATHS, @sent.keys
    KEYS.each { |path, keys| assert_equal keys, @sent[path].last.keys.sort, path }
    { "putaways" => %w[event_id], "reservations" => %w[commitment_id event_id reserved_qty short_qty], "allocations" => %w[commitment_id event_id],
      "picks" => %w[commitment_id event_id], "shipments" => %w[event_id shipment_id], "stock-holds" => %w[event_id hold_id],
      "hold-releases" => %w[event_id] }.each { |path, keys| assert_empty keys - @sent[path].last.keys, path }
    assert_equal ["80.0", "0.0"], @sent["reservations"].last.values_at("reserved_qty", "short_qty")
    refute_equal @sent["allocations"].last["commitment_id"], @sent["picks"].last["commitment_id"], "the picked claim has its own number"
    committed = audit_rows("COMMAND_COMMITTED")
    assert_equal [[@users["op"], "API"]] * 11, committed.map { |row| row.values_at(:actor_id, :channel) }
    # 90 received and put away, 30 shipped, the hold released: 60 on hand, 50 allocated (30 to pick, 20 picked)
    assert_equal [60, 50], [on_hand, BusinessEngine::StockSlice.sum(:allocated_qty)].map(&:to_i)
    assert_invariants_clean
    assert_auth_clean
  end

  # --- authentication, authority and exposure -------------------------------------------------------------------------
  test "IN05-10 no token, a wrong token, an unmapped subject and no verifier are refused on all eleven paths" do
    body = flat("K", slice_id: 1, hold_qty: 1, hold_reason: "RECALL_REVIEW")
    before = business_snapshot
    PATHS.each do |path|
      assert_equal [401, "UNAUTHORIZED"], send_to(path, body, headers: {}), path
      assert_equal [401, "UNAUTHORIZED"], send_to(path, body, headers: { "Authorization" => "Bearer wrong-token-0123456789" }), path
      assert_equal [403, "FORBIDDEN"], send_to(path, body, headers: { "Authorization" => "Bearer #{@verifier.issue(sub: 'stranger', exp: Time.now.to_i + 600)}" }), path
    end
    configure_wms(auth_mode: "user", verifier: nil, account_admins: [[AuthSupport::ISSUER, "admin"]])
    PATHS.each { |path| assert_equal [503, "AUTH_NOT_CONFIGURED"], send_to(path, body, headers: { "Authorization" => "Bearer #{'t' * 32}" }), path }
    assert_equal before, business_snapshot
  end

  test "IN05-12 legacy mode answers 403 for existing and missing numbers alike and never calls the engine" do
    numbers = targets
    configure_wms(auth_mode: "legacy")
    legacy = { "Authorization" => "Bearer #{WmsTestDatabase::TOKEN}" }
    audits = audit_rows.size
    Wms::EngineGateway.stub(:execute, ->(*, **) { flunk "the engine was called" }) do
      PATHS.each do |path|
        field, id, rest = numbers[path] || [:owner_id, 1, doc("L")]
        [id, NOWHERE].each { |value| refuse [403, "FORBIDDEN"], path, rest.merge(field => value), headers: legacy }
      end
    end
    assert_equal audits, audit_rows.size
  end

  test "IN05-13, 15 a viewer of the pair and a user of another owner are refused with one DENIED row per path" do
    stages!
    { "view" => PATHS, "gus" => DOCUMENTS }.each do |who, paths|
      paths.each do |path|
        body = @sent[path].first.merge(request_key: "N#{who}#{path}")
        denied = audit_rows("DENIED").size
        refuse [403, "DENIED"], path, body, as: who
        assert_equal denied + 1, audit_rows("DENIED").size, "#{who} #{path}"
      end
    end
  end

  test "IN05-14 a number of another owner answers like a missing one on the seven command paths" do
    targets.each do |path, (field, id, rest)|
      %w[gus none].each do |who|
        body = flat("H#{who}#{path}", **rest)
        refuse [404, "NOT_FOUND"], path, body.merge(field => NOWHERE), as: who
        missing = response.body
        denied = audit_rows("DENIED").size
        refuse [404, "NOT_FOUND"], path, body.merge(field => id), as: who
        assert_equal missing, response.body, "#{who} #{path}"
        assert_equal denied + 1, audit_rows("DENIED").size, "#{who} #{path}"
      end
    end
  end

  test "IN05-16 numbers of X mixed into a request of Y answer like missing ones" do
    stages!
    y = chain!("y", owner: 2)
    x = @sent.transform_values(&:first)
    x_line = x["putaway-tasks"][:lines][0]
    pick = x["pick-tasks"][:lines][0]
    mine = ->(key, **rest) { { warehouse_id: 1, owner_id: 2, request_key: key, task_no: key, assigned_user_id: 1 }.merge(rest) }
    cases = {
      "putaway receipt line" => ["putaway-tasks", ->(id) { mine.("M1#{id}", lines: [{ receipt_line_id: id, from_slice_id: y[:dock_slice], to_location_id: 2, request_qty: 1 }]) }, x_line[:receipt_line_id]],
      "putaway from slice" => ["putaway-tasks", ->(id) { mine.("M2#{id}", lines: [{ receipt_line_id: y[:receipt_line], from_slice_id: id, to_location_id: 2, request_qty: 1 }]) }, x_line[:from_slice_id]],
      "pick commitment" => ["pick-tasks", ->(id) { mine.("M3#{id}", lines: [{ commitment_id: id, from_slice_id: y[:slice], to_location_id: 3, request_qty: 1 }]) }, pick[:commitment_id]],
      "allocation slice" => ["allocations", ->(id) { flat("M4#{id}", outbound_line_id: y[:outbound_line], slice_id: id, allocate_qty: 1) }, pick[:from_slice_id]],
      "shipment commitment" => ["shipments", ->(id) { flat("M5#{id}", outbound_line_id: y[:outbound_line], commitment_id: id, ship_qty: 1) }, x["shipments"][:commitment_id]],
      "check commitment" => ["outbound-checks", ->(id) { { warehouse_id: 1, owner_id: 2, request_key: "M6#{id}", lines: [{ commitment_id: id, pass_qty: 1, fail_qty: 0 }] } }, x["shipments"][:commitment_id]]
    }
    cases.each do |name, (path, body, foreign)|
      missing = send_to(path, body.(NOWHERE), as: "gus")
      before = business_snapshot
      assert_equal missing, send_to(path, body.(foreign), as: "gus"), name
      assert_equal before, business_snapshot, name
      assert_equal 404, missing.first, name
    end
  end

  test "IN05-17 values the server decides are refused by name before the engine" do
    %w[business_day authorize approval partial_policy actor_id user_id grant_id channel code].each do |name|
      PATHS.each do |path|
        body = { request_key: "K", name => "v" }
        audits = audit_rows.size
        refuse [400, "UNKNOWN_PARAM"], path, body
        assert_equal [[name], audits], [response.parsed_body.dig("error", "params"), audit_rows.size], "#{path} #{name}"
      end
    end
  end

  # --- input ----------------------------------------------------------------------------------------------------------
  test "IN05-20 a body that is not one JSON object or is too large is refused" do
    PATHS.each do |path|
      refuse [400, "BAD_JSON"], path, nil, raw: "{"
      refuse [400, "BAD_JSON"], path, nil, raw: "[1]"
      refuse [413, "PAYLOAD_TOO_LARGE"], path, nil, raw: "x" * (1.megabyte + 1)
    end
  end

  test "IN05-21, 22, 25 field, id, quantity, lines and date errors" do
    stages!
    pick = @sent["picks"].first
    hold = @sent["stock-holds"].first
    refuse [400, "FIELDS"], "picks", pick.except(:pick_qty).merge(request_key: "F1", source_id: "F1")
    refuse [400, "ID"], "picks", pick.merge(request_key: "F2", source_id: "F2", task_line_id: "1")
    { 1.5 => "PRECISION", -1 => "PRECISION", "1.2345" => "PRECISION", 0 => "QTY" }.each_with_index do |(qty, code), i|
      refuse [400, code], "stock-holds", hold.merge(request_key: "Q#{i}", source_id: "Q#{i}", hold_qty: qty)
    end
    COMMANDS.each do |path|
      refuse [400, "UNKNOWN_PARAM"], path, @sent[path].first.merge(lines: [{ a: 1 }])
      assert_equal %w[lines lines[].a], response.parsed_body.dig("error", "params"), path
      refuse [422, "PERIOD_MISMATCH"], path, @sent[path].first.merge(request_key: "D#{path}", source_id: "D#{path}", effective_date: "2026-12-16")
    end
    %w[putaway-tasks pick-tasks outbound-checks].each do |path|
      refuse [400, "UNKNOWN_PARAM"], path, @sent[path].first.merge(effective_date: DAY)
    end
  end

  test "IN05-23, 24 the task documents take one line; the order and check documents take several and roll back whole" do
    stages!
    %w[putaway-tasks pick-tasks].each do |path|
      body = @sent[path].first
      refuse [400, "LINES"], path, body.merge(request_key: "L#{path}", task_no: "L#{path}", lines: body[:lines] * 2)
    end
    order = @sent["outbound-orders"].first
    two = order.merge(request_key: "O2", ext_order_no: "SO2", lines: [{ product_id: 1, request_qty: 1 }, { product_id: 1, request_qty: 2 }])
    assert_equal 2, accept("outbound-orders", two)["line_ids"].size
    refuse [400, "QTY"], "outbound-orders", two.merge(request_key: "O3", ext_order_no: "SO3", lines: [two[:lines][0], { product_id: 1, request_qty: 0 }])
    accept("picks", flat("PC2", task_line_id: @sent["picks"].first[:task_line_id], pick_qty: 20))
    picked = @sent["shipments"].first[:commitment_id] # 40 picked and waiting, 20 of them checked
    line = { commitment_id: picked, pass_qty: 15, fail_qty: 0 }
    refuse [422, "CHECK_LIMIT"], "outbound-checks", doc("C3", lines: [line, line])
    assert_equal 2, accept("outbound-checks", doc("C2", lines: [line.merge(pass_qty: 5), line.merge(pass_qty: 5)]))["line_ids"].size
  end

  test "IN05-26 one business refusal per path" do
    stages!
    body = ->(path, key, **change) { @sent[path].first.merge({ request_key: key }, change) }
    again = ->(path, key, **change) { body.(path, key, source_id: key, **change) }
    line = ->(path, **change) { [@sent[path].first[:lines][0].merge(change)] }
    { "putaway-tasks" => ["RECEIPT_LIMIT", body.("putaway-tasks", "B1", task_no: "B1")],
      "putaways" => ["TASK_STATUS", again.("putaways", "B2")],
      "outbound-orders" => [nil, body.("outbound-orders", "B3", lines: line.("outbound-orders"))],
      "reservations" => ["ORDER_LIMIT", again.("reservations", "B4")],
      "allocations" => ["POOL", again.("allocations", "B5")],
      "pick-tasks" => ["ASSIGNED_LIMIT", body.("pick-tasks", "B6", task_no: "B6")],
      "picks" => ["TASK_LIMIT", again.("picks", "B7", pick_qty: 31)],
      "outbound-checks" => ["CHECK_LIMIT", body.("outbound-checks", "B8")],
      "shipments" => ["PICKED_LIMIT", again.("shipments", "B9", ship_qty: 21)],
      "stock-holds" => ["RESERVED_REASON", again.("stock-holds", "B10", hold_reason: "PICK_SHORTAGE")],
      "hold-releases" => ["ALREADY_RELEASED", again.("hold-releases", "B11")] }.each do |path, (code, request)|
      code ? refuse([422, code], path, request) : refuse([409, "DOCUMENT_CONFLICT"], path, request)
    end
  end

  # IN05-19: an integer the database cannot hold must be refused before the engine, or a lookup that happens first
  # (missing number: 404) tells it from a later insert failure (existing number: 500).
  test "IN05-19 an oversized integer answers the same for a missing, another owner's and the caller's own number" do
    stages!
    y = chain!("y", owner: 2)
    too_big = 2**63
    task = ->(path, field, id) do
      body = @sent[path].first
      body.merge(request_key: "O#{path}#{id}", task_no: "O#{id}", assigned_user_id: too_big, lines: [body[:lines][0].merge(field => id, :request_qty => 1)])
    end
    { "pick-tasks" => [:commitment_id, @sent["pick-tasks"].first[:lines][0][:commitment_id], y[:commitment]],
      "putaway-tasks" => [:receipt_line_id, @sent["putaway-tasks"].first[:lines][0][:receipt_line_id], y[:receipt_line]] }.each do |path, (field, own, foreign)|
      bodies = [NOWHERE, foreign, own].map do |id|
        refuse [400, "RANGE"], path, task.(path, field, id)
        response.body
      end
      assert_equal 1, bodies.uniq.size, path
    end
  end

  test "IN05-19 every integer of every path is bounded, in the header and in the lines" do
    stages!
    @sent.each do |path, (body, _)|
      fresh = body.merge(request_key: "G#{path}")
      fresh.each { |name, value| refuse [400, "RANGE"], path, fresh.merge(name => 2**63) if value.is_a?(Integer) }
      (fresh[:lines] || []).first.to_h.each do |name, value|
        refuse [400, "RANGE"], path, fresh.merge(lines: [fresh[:lines][0].merge(name => 2**63)]) if value.is_a?(Integer)
      end
    end
  end

  # --- replay and rollback --------------------------------------------------------------------------------------------
  test "IN05-40, 45 the same key and body replay on all eleven paths, also after the day is closed" do
    stages!
    replay = lambda do
      @sent.each do |path, (body, result)|
        before = business_snapshot
        allowed = audit_rows("REPLAY_ALLOWED").size
        assert_equal result, accept(path, body), path
        assert_equal [before, allowed + 1], [business_snapshot, audit_rows("REPLAY_ALLOWED").size], path
      end
    end
    replay.()
    ActiveRecord::Base.connection.execute("UPDATE be_period SET status='CLOSED' WHERE business_day='#{DAY}'")
    replay.()
    # the test server keeps #{DAY} as its business day, so a new request meets the closed period
    refuse [422, "CLOSED"], "stock-holds", @sent["stock-holds"].first.merge(request_key: "Z", source_id: "Z")
  end

  test "IN05-41, 42, 43 another body, another user and a revoked grant get no replay" do
    stages!
    other = { "putaway-tasks" => { task_no: "X1" }, "putaways" => { move_qty: 1 }, "outbound-orders" => { ext_order_no: "X2" },
              "reservations" => { reserve_qty: 1 }, "allocations" => { allocate_qty: 1 }, "pick-tasks" => { task_no: "X3" },
              "picks" => { pick_qty: 1 }, "outbound-checks" => { lines: [{ commitment_id: @sent["shipments"].first[:commitment_id], pass_qty: 1, fail_qty: 0 }] },
              "shipments" => { ship_qty: 1 }, "stock-holds" => { hold_qty: 1 }, "hold-releases" => { source_id: "X4" } }
    @sent.each { |path, (body, _)| refuse [409, "REQUEST_CONFLICT"], path, body.merge(other.fetch(path)) }
    refuse [409, "REQUEST_CONFLICT"], "pick-tasks", @sent["pick-tasks"].first.merge(request_key: "PT") # a document key on another document path
    refuse [409, "REQUEST_CONFLICT"], "picks", @sent["picks"].first.merge(request_key: "PA", source_id: "PA") # a command key on another command path
    @sent.each { |path, (body, _)| refuse [403, "DENIED"], path, body, as: "op2" }
    Wms::Sql.all("SELECT grant_id FROM scope_grant WHERE user_id=? AND revoked_at IS NULL", @users["op"]).each do |row|
      Wms::UserAdmin.revoke!(@admin, grant_id: row[:grant_id])
    end
    @sent.each { |path, (body, _)| refuse(COMMANDS.include?(path) ? [404, "NOT_FOUND"] : [403, "DENIED"], path, body) }
  end

  test "IN05-44, 46 a used source_id or document number with a new key conflicts without naming anything" do
    stages!
    COMMANDS.each do |path|
      %w[PA Rr].each do |source| # the source_id of a command and of the receipt confirmation
        refuse [409, "SOURCE_CONFLICT"], path, @sent[path].first.merge(request_key: "S#{source}#{path}", source_id: source)
        assert_equal({ "error" => { "code" => "SOURCE_CONFLICT" } }, response.parsed_body)
      end
    end
    refuse [409, "DOCUMENT_CONFLICT"], "outbound-orders", @sent["outbound-orders"].first.merge(request_key: "N1")
    more = received!("s", 5)
    move = @sent["putaway-tasks"].first
    refuse [409, "DOCUMENT_CONFLICT"], "putaway-tasks", move.merge(request_key: "N2",
      lines: [move[:lines][0].merge(receipt_line_id: more[:receipt_line], from_slice_id: more[:slice], request_qty: 1)])
    accept("reservations", flat("N3", outbound_line_id: accept("outbound-orders", @sent["outbound-orders"].first.merge(request_key: "N4",
      ext_order_no: "SO9", lines: [{ product_id: 1, request_qty: 1 }]))["line_ids"][0], reserve_qty: 1))
    claim = accept("allocations", flat("N5", outbound_line_id: BusinessEngine::OutboundLine.maximum(:outbound_line_id), slice_id: storage_slice, allocate_qty: 1))["commitment_id"]
    pick = @sent["pick-tasks"].first
    refuse [409, "DOCUMENT_CONFLICT"], "pick-tasks", pick.merge(request_key: "N6", lines: [pick[:lines][0].merge(commitment_id: claim, request_qty: 1)])
  end

  test "IN05-47 a failure after the ledger is written rolls everything back and the same request succeeds later" do
    stages!
    body = flat("FAIL", task_line_id: @sent["picks"].first[:task_line_id], pick_qty: 10)
    counts = -> { [BusinessEngine::StockLedger, BusinessEngine::WorkEvent, BusinessEngine::CommandReceipt].map(&:count) + [audit_rows.size] }
    before = counts.()
    written = nil
    original = Wms::ExecutionPolicy.instance_method(:record_success!)
    Wms::ExecutionPolicy.define_method(:record_success!) do |*args|
      original.bind_call(self, *args) # the success audit row is written too
      written = counts.()
      raise ActiveRecord::StatementInvalid, "injected"
    end
    begin
      refuse [500, "DB_ERROR"], "picks", body # business rows, slices and claims included, are unchanged
    ensure
      Wms::ExecutionPolicy.define_method(:record_success!, original)
    end
    assert written.zip(before).all? { |inside, outside| inside > outside }, "injected too early: #{before} -> #{written}"
    assert_equal before, counts.()
    accept("picks", body)
    assert_invariants_clean
  end

  test "IN05-48 a locked database answers 503 BUSY; the same request then succeeds once" do
    stages!
    body = flat("BUSY", task_line_id: @sent["picks"].first[:task_line_id], pick_qty: 10)
    ActiveRecord::Base.connection_pool.disconnect!
    ActiveRecord::Base.establish_connection(ActiveRecord::Base.connection_db_config.configuration_hash.merge(timeout: 50))
    events = BusinessEngine::WorkEvent.count
    locker = SQLite3::Database.new(wms_db_path.to_s)
    begin
      locker.execute("BEGIN IMMEDIATE")
      assert_equal [503, "BUSY"], send_to("picks", body)
    ensure
      locker.execute("ROLLBACK") if locker.transaction_active?
      locker.close
    end
    accept("picks", body)
    assert_equal events + 1, BusinessEngine::WorkEvent.count
  end

  # --- error classes --------------------------------------------------------------------------------------------------
  test "IN05-51 a ledger that disagrees with the slice stops the shipment with a 500 that names nothing" do
    stages!
    body = @sent["shipments"].first.merge(request_key: "DR", source_id: "DR", ship_qty: 10)
    row = Wms::Sql.one("SELECT l.event_id, l.leg_no FROM stock_ledger l JOIN stock_commitment c ON c.slice_id=l.slice_id WHERE c.commitment_id=? AND l.on_hand_delta>0",
      body[:commitment_id])
    ActiveRecord::Base.connection.execute("UPDATE stock_ledger SET on_hand_delta=on_hand_delta-1 WHERE event_id=#{row[:event_id].to_i} AND leg_no=#{row[:leg_no].to_i}")
    refuse [500, "ENGINE_INVARIANT"], "shipments", body
  end
end
