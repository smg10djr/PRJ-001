require "test_helper"
require_relative "../../support/proposal_support"

# LLM-01 confirm at the service and policy level: LLM-T01 (N2), T02 (N1), T03, T05, T11, T14, T15 on one connection.
class Wms::ProposalExecutionPolicyTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }

  def policy_for(row, principal: ui)
    Wms::ProposalExecutionPolicy.new(principal: principal, action: "ARRIVAL_REGISTER", proposal: proposal(row), business_day: BUSINESS_DAY)
  end

  def with_policy(change)
    real = Wms::ProposalExecutionPolicy.method(:new)
    Wms::ProposalExecutionPolicy.stub(:new, ->(**kw) { real.call(**kw).tap(&change) }) { yield }
  end

  test "T01 N2 call answers the permission only: it neither reads nor changes the proposal" do
    row = propose
    policy = policy_for(row)
    seen = []
    sub = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, p| seen << p[:sql] }
    assert_equal true, policy.call("ARRIVAL_REGISTER", { warehouse_id: 1, owner_id: 1 })
    ActiveSupport::Notifications.unsubscribe(sub)
    assert_empty seen.grep(/llm_proposal/)
    assert_equal ["PENDING", nil], state(row)
  end

  test "T01 N2 a confirm makes no permission call outside the engine" do
    row = propose
    calls = 0
    with_policy(->(p) { original = p.method(:call); p.define_singleton_method(:call) { |*a| calls += 1; original.call(*a) } }) { confirm(row) }
    assert_equal 1, calls
  end

  test "T02 N1 legacy mode, a wrong credential and a swapped policy all stop with nothing written" do
    row = propose
    before = snapshot
    configure_wms(auth_mode: "legacy")
    assert_code("PROPOSAL_BROKEN") { confirm(row) }
    assert_code("PROPOSAL_BROKEN") { cancel(row) }
    configure_wms(auth_mode: "user")
    [mcp, principal("demo-operator", credential: "API")].each do |who|
      assert_code("PROPOSAL_BROKEN") { Wms::Proposals.confirm(who, row[:proposal_id]) }
      assert_code("PROPOSAL_BROKEN") { Wms::Proposals.cancel(who, row[:proposal_id]) }
      # below the fixed entry too: no caller of the gateway can bring another credential
      assert_code("PROPOSAL_BROKEN") { Wms::EngineGateway.execute("ARRIVAL_REGISTER", Wms::Proposals.engine_input(row), principal: who, proposal: row) }
    end
    # the proposal's key used without the proposal policy commits the arrival once; the proposal must then never run
    assert_equal before, snapshot
    Wms::EngineGateway.arrival_register(JSON.parse(row[:input_json]).merge("request_key" => row[:request_key]), principal: ui)
    after = snapshot
    assert_code("PROPOSAL_BROKEN") { confirm(row) }
    assert_equal after, snapshot
  end

  test "T02 a proposal context that differs from the stored row is refused" do
    row = propose
    other = propose("002")
    before = snapshot
    { request_key: other[:request_key], owner_id: 2, input_json: "{}", proposer_id: @users["demo-manager"], proposal_id: other[:proposal_id] }.each do |field, value|
      wrong = proposal(row).merge(field => value)
      input = JSON.parse(row[:input_json]).merge("request_key" => row[:request_key])
      assert_code("PROPOSAL_BROKEN", field.to_s) { Wms::EngineGateway.arrival_register(input, principal: ui, proposal: wrong) }
    end
    assert_equal before, snapshot
  end

  test "T03 it runs one millisecond before the expiry and not at the expiry" do
    early = propose("001")
    late = propose("002")
    at_ms(early[:expires_at] - 1) { confirm(early) }
    at_ms(late[:expires_at]) do
      assert_code("PROPOSAL_EXPIRED") { confirm(late) }
      assert_code("PROPOSAL_EXPIRED") { cancel(late) }
    end
    assert_equal [["CONFIRMED", nil], %w[EXPIRED TTL], 30], [state(early), state(late), arrived.to_i]
  end

  test "T03 an expiry during the engine run rolls the arrival back" do
    row = propose
    before = snapshot("llm_proposal")
    now = [row[:expires_at] - 1]
    Wms::Clock.stub(:now_ms, -> { now[0] }) do
      with_policy(->(p) { original = p.method(:begin_attempt!); p.define_singleton_method(:begin_attempt!) { |*a| original.call(*a).tap { now[0] += 1 } } }) do
        assert_code("PROPOSAL_EXPIRED") { confirm(row) }
      end
    end
    assert_equal before, snapshot("llm_proposal")
  end

  test "T05 T14 after a lost response the same result comes back, also after a restart, the expiry and later arrivals" do
    row = propose
    first = confirm(row) # committed; imagine the response never arrived
    arrive_directly("later", 40)
    restart_server!
    again = at_ms(row[:expires_at] + 1) { confirm(row) }
    assert_equal first, again
    assert_equal [1, 1, 70], [audits("COMMAND_COMMITTED").size, audits("REPLAY_ALLOWED").size, arrived.to_i]
  end

  test "T11 every BUSY attempt gets a new policy for the same proposal and key" do
    row = propose
    made = []
    keys = []
    engine = BusinessEngine::Executor.method(:call)
    flaky = lambda do |code, input, **kw|
      made << kw[:authorize]
      keys << input["request_key"]
      raise ActiveRecord::StatementTimeout, "busy" if made.size < 3

      engine.call(code, input, **kw)
    end
    BusinessEngine::Executor.stub(:call, flaky) { confirm(row) }
    assert_equal [Wms::ProposalExecutionPolicy] * 3, made.map(&:class)
    assert_equal 3, made.uniq(&:object_id).size
    assert_equal [row[:request_key]], keys.uniq
    assert_equal ["CONFIRMED", nil], state(row)
  end

  test "T11 a lock that stays ends BUSY and leaves the proposal pending; an outer transaction is refused" do
    row = propose
    reconnect_with_timeout(20)
    lock = SQLite3::Database.new(wms_db_path.to_s)
    lock.execute("BEGIN IMMEDIATE")
    error = assert_raises(StandardError) { confirm(row) }
    assert_equal [503, "BUSY"], Wms::ErrorMapper.call(error).to_a.first(2)
    lock.execute("ROLLBACK")
    lock.close
    assert_equal ["PENDING", nil], state(row)
    ActiveRecord::Base.transaction do
      ActiveRecord::Base.connection.select_value("SELECT 1")
      assert_code("OUTER_TRANSACTION") { confirm(row) }
      assert_code("OUTER_TRANSACTION") { cancel(row) }
      assert_code("OUTER_TRANSACTION") { propose("002") }
    end
    confirm(row)
    assert_equal 30, arrived
  end

  test "T14 zero updated rows and a failed audit write roll back the arrival, the proposal and the audit" do
    row = propose
    before = snapshot
    zero = Wms::Sql.method(:run)
    Wms::Sql.stub(:run, ->(text, *b) { text.include?("'CONFIRMED'") ? 0 : zero.call(text, *b) }) do
      assert_code("PROPOSAL_BROKEN") { confirm(row) }
    end
    assert_equal before, snapshot
    Wms::Audit.stub(:write!, ->(**) { raise ActiveRecord::StatementInvalid, "audit" }) do
      assert_raises(ActiveRecord::StatementInvalid) { confirm(row) }
    end
    assert_equal before, snapshot
    confirm(row)
    assert_equal 30, arrived
  end

  test "T14 a confirmed proposal whose result does not match is not replayed" do
    row = propose
    confirm(row)
    other = propose("002")
    confirm(other, rechecked: true)
    conn = ActiveRecord::Base.connection
    ids = [proposal(row), proposal(other)].map { |r| r[:doc_request_id] }
    conn.execute("UPDATE llm_proposal SET doc_request_id=NULL,status='PENDING',processed_at=NULL,processed_by=NULL WHERE proposal_id='#{other[:proposal_id]}'")
    conn.execute("UPDATE llm_proposal SET doc_request_id=#{ids[1]} WHERE proposal_id='#{row[:proposal_id]}'")
    before = snapshot
    assert_code("PROPOSAL_BROKEN", "confirmed, other result") { confirm(row) }
    assert_code("PROPOSAL_BROKEN", "pending, result exists") { confirm(other, rechecked: true) }
    assert_equal before, snapshot
  end

  test "T14 an engine refusal keeps the proposal pending and maps to its own code" do
    row = propose
    engine_issue("ARRIVAL_REGISTER", "X", [{ inbound_line_id: engine_issue("INBOUND_REGISTER", "P2", [{ product_id: 1, plan_base_qty: 5 }], doc_no: "P2").first,
                                             actual_product_id: 1, lot_id: nil, arrived_base_qty: 5 }], doc_no: "ARR-001", dock_location_id: 1)
    error = assert_raises(ActiveRecord::RecordNotUnique) { confirm(row) }
    assert_equal [409, "DOCUMENT_CONFLICT"], Wms::ErrorMapper.call(error).to_a.first(2)
    assert_equal ["PENDING", nil], state(row)
    assert_equal 5, arrived
  end

  test "T15 a changed basis is refused inside and over the limit, and the proposal cannot come back" do
    b30 = propose("B30", qty: "30")
    b70 = propose("B70", qty: "70")
    confirm(propose("A40", qty: "40"))
    [b30, b70].each { |row| assert_code("PROPOSAL_CHANGED") { confirm(row) } }
    assert_equal [40, %w[CANCELLED BASIS_CHANGED], %w[CANCELLED BASIS_CHANGED]], [arrived.to_i, state(b30), state(b70)]
    assert_code("PROPOSAL_CANCELLED") { confirm(b30) }
    assert_invariants_clean
  end

  test "T15 each compared value blocks when it changes" do
    { "product code" => "UPDATE product SET product_code='x' WHERE product_id=1", "product name" => "UPDATE product SET name='x' WHERE product_id=1", "unit" => "UPDATE product SET base_uom='BOX' WHERE product_id=1",
      "lot number" => "UPDATE lot SET lot_no='x' WHERE lot_id=1", "plan quantity" => "UPDATE inbound_line SET plan_base_qty=101",
      "plan revision" => "UPDATE inbound_line SET revision_no=2" }.each_with_index do |(name, sql), i|
      row = propose("C#{i}")
      ActiveRecord::Base.connection.execute(sql)
      assert_code("PROPOSAL_CHANGED", name) { confirm(row) }
    end
    row = propose("DAY")
    configure_wms(business_day_provider: -> { "2026-12-16" })
    assert_code("PROPOSAL_CHANGED") { confirm(row) }
    assert_equal 0, arrived
  end

  test "T15 a change between BUSY attempts is seen by the next attempt" do
    row = propose
    reconnect_with_timeout(20)
    lock = SQLite3::Database.new(wms_db_path.to_s)
    lock.execute("BEGIN IMMEDIATE")
    between = lambda do |_seconds|
      next if lock.closed?

      lock.execute("ROLLBACK")
      lock.close
      arrive_directly("between", 40)
    end
    Wms::EngineGateway.stub(:sleep, between) { assert_code("PROPOSAL_CHANGED") { confirm(row) } }
    assert lock.closed?, "the first attempt must have met the lock"
    assert_equal 40, arrived
  end
end
