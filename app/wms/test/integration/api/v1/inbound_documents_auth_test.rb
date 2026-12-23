require "test_helper"
require_relative "../../../support/inbound_support"

# P09-02 IN02-10 user mode (AUTH-04, E6, D13, D18~D21): the four document paths with the real policy object.
# Users and grants are made through the real services. Business rows only through the API.
class Api::V1::InboundDocumentsAuthTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include InboundApi

  setup do
    setup_auth!
    add_masters!
    @events = Hash.new { |h, k| h[k] = [] }
    @subs = %w[wms.business_rejection wms.system_fault wms.alarm].map do |name|
      ActiveSupport::Notifications.subscribe(name) { |n, _s, _f, _i, payload| @events[n] << payload }
    end
    make_user("alice", "INBOUND", "RETURNER", "RECEIVER") # the executor
    make_user("bob", "INBOUND")                           # same pair, someone else
    make_user("nobody")                                   # active user without any role
  end

  teardown { @subs.each { |s| ActiveSupport::Notifications.unsubscribe(s) } }

  def denied = audit_rows("DENIED")
  def kinds = audit_rows.map { |r| r[:kind] }

  # IN02-10 (a): every command has its own action code and role; success and replay are bound to the document request
  test "IN02-10 user: success and replay are audited against the document request (no command id)" do
    seen = []
    real = BusinessEngine::Executor.method(:call)
    spy = lambda do |code, input, **kw|
      seen << [code, kw[:authorize].class]
      real.call(code, input, **kw)
    end
    ids = nil
    BusinessEngine::Executor.stub(:call, spy) do
      ids = flow("a", plan: 100, arrive: 100, pass: 90, fail: 10, as: "alice")
      ok(:return, return_body("RT-a", [{ arrival_line_id: ids[:arrival_line], return_qty: 10 }]), as: "alice")
    end
    assert_equal %w[INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER CUSTODY_RETURN], seen.map(&:first)
    assert_equal [Wms::ExecutionPolicy], seen.map(&:last).uniq, "user mode must pass the policy object, never a Proc (E6)"

    rows = audit_rows("COMMAND_COMMITTED")
    assert_equal %w[INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER CUSTODY_RETURN], rows.map { |r| r[:action_code] }
    assert_equal [@users["alice"]], rows.map { |r| r[:actor_id] }.uniq
    assert_equal [nil], rows.map { |r| r[:command_id] }.uniq
    keys = %w[P-a A-a Q-a RT-a]
    assert_equal keys.map { |k| BusinessEngine::BeDocRequest.find_by!(request_key: k).request_id }, rows.map { |r| r[:doc_request_id] }
    assert_equal [grant_id_of("alice", "INBOUND")] * 3 + [grant_id_of("alice", "RETURNER")], rows.map { |r| r[:grant_id] }
    assert_equal [Wms::Roles::POLICY_VERSION], rows.map { |r| r[:policy_version] }.uniq

    before = business_snapshot.except("auth_audit")
    api(:plan, plan_body("P-a", "PO-a", [100]), as: "alice") # replay by the originator
    assert_response :ok
    assert_equal before, business_snapshot.except("auth_audit")
    replay = audit_rows("REPLAY_ALLOWED")
    assert_equal 1, replay.size
    assert_equal [BusinessEngine::BeDocRequest.find_by!(request_key: "P-a").request_id, nil], replay.first.values_at(:doc_request_id, :command_id)
    assert_equal [], denied
    assert_auth_clean
    assert_invariants_clean
  end

  # IN02-10 (b): the five hooks of the engine really run on a document command
  test "IN02-10 user: the engine calls all five hooks on a document command, with one new policy per request" do
    log = []
    recording = Class.new(Wms::ExecutionPolicy) do
      define_method(:call) { |*a| log << :call; super(*a) }
      define_method(:begin_attempt!) { |*a| log << :begin_attempt!; super(*a) }
      define_method(:authorize_replay!) { |*a| log << :authorize_replay!; super(*a) }
      define_method(:record_success!) { |*a| log << :record_success!; super(*a) }
      define_method(:record_replay!) { |*a| log << :record_replay!; super(*a) }
    end
    created = []
    factory = ->(**kw) { recording.allocate.tap { |p| p.send(:initialize, **kw); created << p } } # new is stubbed: allocate avoids recursion
    Wms::ExecutionPolicy.stub(:new, factory) do
      ok(:plan, plan_body("H", "PO-H", [10]), as: "alice")
      assert_equal %i[call begin_attempt! record_success!], log
      log.clear
      ok(:plan, plan_body("H", "PO-H", [10]), as: "alice")
      assert_equal %i[call begin_attempt! authorize_replay! record_replay!], log
    end
    assert_equal 2, created.size
    assert_equal 2, created.map(&:object_id).uniq.size, "a policy object is never shared between requests"
    assert_equal 2, created.map(&:attempt_id).uniq.size
  end

  # IN02-10 (c): no role, wrong role, other pair: DENIED once, nothing written
  test "IN02-10 user: no role, a role of another action, or a grant on another pair answers 403 and one DENIED row" do
    make_user("carol", "INBOUND", owner_id: 2) # INBOUND, but only on (1,2)
    make_user("dave", "RETURNER")              # cannot register plans
    make_user("erin", "RECEIVER")              # cannot register anything of the four
    cases = [
      [:plan, plan_body("N1", "PO-N1", [1]), "nobody"], [:arrival, arrival_body("N2", "AR-N2", [arr_line(1, 1)]), "nobody"],
      [:inspection, inspection_body("N3", [insp_line(1, 1, 0)]), "nobody"], [:return, return_body("N4", [{ arrival_line_id: 1, return_qty: 1 }]), "nobody"],
      [:plan, plan_body("N5", "PO-N5", [1]), "carol"], [:plan, plan_body("N6", "PO-N6", [1]), "dave"],
      [:arrival, arrival_body("N7", "AR-N7", [arr_line(1, 1)]), "erin"], [:return, return_body("N8", [{ arrival_line_id: 1, return_qty: 1 }]), "bob"]
    ]
    cases.each_with_index do |(kind, body, who), index|
      assert_rejected(kind, body, 403, "DENIED", as: who)
      assert_equal index + 1, denied.size, "#{kind} by #{who}: exactly one DENIED row per refused request"
      row = denied.last
      assert_equal [@users[who], "DENY", "NO_GRANT"], row.values_at(:actor_id, :decision, :reason_code)
      assert_equal [1, 1], row.values_at(:warehouse_id, :owner_id)
    end
    assert_equal 0, @events["wms.system_fault"].size
    assert_auth_clean
  end

  # IN02-10 (d)
  test "IN02-10 user: after the grant is withdrawn the same key gets 403, not the stored result" do
    ok(:plan, plan_body("W", "PO-W", [10]), as: "alice")
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("alice", "INBOUND"))
    before = business_snapshot.except("auth_audit")
    api(:plan, plan_body("W", "PO-W", [10]), as: "alice")
    assert_response :forbidden
    assert_equal({ "error" => { "code" => "DENIED" } }, json)
    assert_equal before, business_snapshot.except("auth_audit")
    assert_equal 1, denied.size
    assert_equal "NO_GRANT", denied.first[:reason_code]
    assert_equal 0, audit_rows("REPLAY_ALLOWED").size
    assert_auth_clean
  end

  # IN02-10 (e) D13
  test "IN02-10 user: another user with the same pair and role cannot read the first user's result by sending the key" do
    ok(:plan, plan_body("K", "PO-K", [10]), as: "alice")
    before = business_snapshot.except("auth_audit")
    api(:plan, plan_body("K", "PO-K", [10]), as: "bob")
    assert_response :forbidden
    assert_equal({ "error" => { "code" => "DENIED" } }, json)
    api(:plan, plan_body("K", "PO-K", [11]), as: "bob") # other content: still no answer about the first request
    assert_response :forbidden
    assert_equal "DENIED", error_code
    assert_equal before, business_snapshot.except("auth_audit")
    assert_equal %w[NOT_OWNER NOT_OWNER], denied.map { |r| r[:reason_code] }
    assert_equal [@users["bob"]], denied.map { |r| r[:actor_id] }.uniq
    assert_equal 0, audit_rows("REPLAY_ALLOWED").size
    # the owner still gets it
    api(:plan, plan_body("K", "PO-K", [10]), as: "alice")
    assert_response :ok
    assert_equal "INBOUND_REGISTER", json["scenario"]
  end

  # D18: only refusals of permission are DENIED
  test "IN02-10 user: business failures and faults are logged as such and never become DENIED rows" do
    ids = flow("b", plan: 10, arrive: 10, pass: 10, as: "alice")
    assert_rejected(:arrival, arrival_body("B1", "AR-B1", [arr_line(ids[:plan_line], "0.001")]), 422, "PLAN_LIMIT", as: "alice")
    assert_rejected(:arrival, arrival_body("B2", "AR-B2", [arr_line(nil, 1)]), 422, "PLAN_REQUIRED", as: "alice")
    assert_rejected(:plan, plan_body("B3", "PO-b", [1]), 409, "DOCUMENT_CONFLICT", as: "alice")
    assert_rejected(:plan, plan_body("B4", "PO-B4", [1, { product_id: 99_999, plan_base_qty: 1 }]), 404, "NOT_FOUND", as: "alice")
    assert_rejected(:inspection, inspection_body("B5", [insp_line(ids[:arrival_line], 1, 0, portion: 2)]), 422, "INSPECTION_LIMIT", as: "alice")
    assert_equal %w[PLAN_LIMIT PLAN_REQUIRED DOCUMENT_CONFLICT NOT_FOUND INSPECTION_LIMIT], @events["wms.business_rejection"].map { |e| e[:code] }
    assert_equal [], denied

    # an injected database fault: system fault, 500, still no DENIED row
    BusinessEngine::InboundOrder.stub(:create!, ->(*) { raise ActiveRecord::StatementInvalid, "injected" }) do
      assert_rejected(:plan, plan_body("B6", "PO-B6", [1]), 500, "DB_ERROR", as: "alice")
    end
    assert_equal 1, @events["wms.system_fault"].size
    assert_equal [], denied
    assert_auth_clean
  end

  # M1 (PR 17 review): a key that already exists is decided by the engine's replay policy, before PLAN_REQUIRED
  def arrival_with_existing_key!
    p1 = ok(:plan, plan_body("M1-P", "PO-M1", [10]), as: "alice")
    ok(:arrival, arrival_body("M1-A", "AR-M1", [arr_line(p1["line_ids"][0], 5)]), as: "alice")
    arrival_body("M1-A", "AR-M1", [arr_line(nil, 5)])
  end

  test "IN02-10 user: same key with a null plan link from another user is 403 NOT_OWNER, not PLAN_REQUIRED" do
    changed = arrival_with_existing_key!
    assert_rejected(:arrival, changed, 403, "DENIED", as: "bob")
    assert_equal ["NOT_OWNER"], denied.map { |r| r[:reason_code] }
    assert_equal [@users["bob"]], denied.map { |r| r[:actor_id] }
    assert_equal [], @events["wms.business_rejection"].map { |e| e[:code] }
    assert_auth_clean
  end

  test "IN02-10 user: same key with a null plan link from the first executor is 409 REQUEST_CONFLICT, not PLAN_REQUIRED" do
    changed = arrival_with_existing_key!
    assert_rejected(:arrival, changed, 409, "REQUEST_CONFLICT", as: "alice")
    assert_equal [], denied
    assert_equal ["REQUEST_CONFLICT"], @events["wms.business_rejection"].map { |e| e[:code] }
    assert_auth_clean
  end

  # An unauthorised caller meets the permission refusal first, even with a null plan link (PLAN_REQUIRED never hides DENIED)
  test "IN02-10 user: a caller without permission gets DENIED, not PLAN_REQUIRED, for a null plan link" do
    assert_rejected(:arrival, arrival_body("D1", "AR-D1", [arr_line(nil, 1)]), 403, "DENIED", as: "nobody")
    assert_equal 1, denied.size
    assert_equal 0, @events["wms.business_rejection"].size
  end

  # SCOPE: a reference of another pair, caller granted on both pairs
  test "IN02-10 user: a reference of another pair answers like a missing one, and only the event names SCOPE" do
    make_user("fran", "INBOUND", "RETURNER")
    Wms::UserAdmin.grant!(@admin, user_id: @users["fran"], warehouse_id: 1, owner_id: 2, role: "INBOUND")
    other = ok(:plan, plan_body("S-P", "PO-S", [10], owner_id: 2), as: "fran")
    assert_rejected(:arrival, arrival_body("S-A", "AR-S", [arr_line(other["line_ids"][0], 5)]), 404, "NOT_FOUND", as: "fran")
    foreign = response.body
    assert_rejected(:arrival, arrival_body("S-B", "AR-T", [arr_line(999_999, 5)]), 404, "NOT_FOUND", as: "fran")
    assert_equal foreign, response.body
    arrived = ok(:arrival, arrival_body("S-C", "AR-U", [arr_line(other["line_ids"][0], 5)], owner_id: 2), as: "fran")["line_ids"][0]
    [arrived, 999_999].each do |id|
      assert_rejected(:inspection, inspection_body("S-I#{id}", [insp_line(id, 5, 0)]), 404, "NOT_FOUND", as: "fran")
      assert_equal foreign, response.body
      assert_rejected(:return, return_body("S-R#{id}", [{ arrival_line_id: id, return_qty: 1 }]), 404, "NOT_FOUND", as: "fran")
      assert_equal foreign, response.body
    end
    assert_equal [], denied
    assert_equal %w[SCOPE NOT_FOUND SCOPE SCOPE NOT_FOUND NOT_FOUND], @events["wms.business_rejection"].map { |e| e[:code] }
  end

  # E6/E4: a BUSY retry builds a new policy
  test "IN02-10 user: every BUSY attempt gets a new policy object" do
    created = []
    factory = ->(**kw) { Wms::ExecutionPolicy.allocate.tap { |p| p.send(:initialize, **kw); created << p } }
    real = BusinessEngine::Executor.method(:call)
    fails = 2
    flaky = lambda do |code, input, **kw|
      if fails.positive?
        fails -= 1
        raise ActiveRecord::StatementTimeout, "scripted BUSY"
      end
      real.call(code, input, **kw)
    end
    Wms::EngineGateway.stub(:sleep, nil) do
      Wms::ExecutionPolicy.stub(:new, factory) do
        BusinessEngine::Executor.stub(:call, flaky) { api(:plan, plan_body("R", "PO-R", [5]), as: "alice") }
      end
    end
    assert_response :ok
    assert_equal 3, created.size
    assert_equal 3, created.map(&:object_id).uniq.size
    assert_equal 1, audit_rows("COMMAND_COMMITTED").size
    assert_equal 0, denied.size
  end
end
