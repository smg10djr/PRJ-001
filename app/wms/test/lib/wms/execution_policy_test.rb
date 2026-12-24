require "test_helper"

# Wms::ExecutionPolicy hooks (D9, D13). AT06 internal check, AT13, AT17 and the role table.
class Wms::ExecutionPolicyTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  SCOPE = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze

  setup do
    setup_auth!
    make_user("alice", "RECEIVER")
    make_user("bob", "RECEIVER")
  end

  def policy(name, action = "RECEIPT_CONFIRM") = Wms::ExecutionPolicy.new(principal: principal_for(name), action: action)

  def within_tx(&block) = ActiveRecord::Base.transaction(&block)

  test "the role table is code, CHECK_DISPOSE is granted per disposition (ADR-DEV-030), and the version string is stable" do
    assert_match(/\Aauth-v1:\h{12}\z/, Wms::Roles::POLICY_VERSION)
    assert_equal %w[LOSS_EXECUTOR], Wms::Roles.roles_for("CHECK_DISPOSE:MISSING")
    %w[PASS DAMAGE WRONG_PICK].each { |kind| assert_equal %w[EXCEPTION_MANAGER], Wms::Roles.roles_for("CHECK_DISPOSE:#{kind}") }
    assert_empty Wms::Roles.roles_for("CHECK_DISPOSE:OTHER")
    assert_empty Wms::Roles.roles_for("CHECK_DISPOSE")
    assert_predicate Wms::Roles::MAP, :frozen?
  end

  test "ADR-DEV-030 the disposing manager is the approver only for the disposition of the policy, never for a loss or a count" do
    approver = ->(action, disposition) { policy("alice", action).verify_approval!("CHECK_DISPOSE", SCOPE, { "disposition" => disposition, "evidence_id" => 999_999 }) }
    %w[PASS DAMAGE WRONG_PICK].each { |kind| assert_equal @users["alice"], approver.call("CHECK_DISPOSE:#{kind}", kind) }
    assert_nil approver.call("CHECK_DISPOSE:MISSING", "MISSING")
    assert_nil approver.call("CHECK_DISPOSE:PASS", "MISSING")
    assert_nil approver.call("CHECK_DISPOSE:MISSING", "PASS")
    assert_nil approver.call("SHORTAGE_COUNT", nil)
  end

  test "call is a plain boolean and refuses a code that does not match the action" do
    assert_equal true, policy("alice").call("RECEIPT_CONFIRM", SCOPE)
    assert_equal false, policy("alice").call("SHORTAGE_COUNT", SCOPE)
    assert_equal false, policy("alice").call("RECEIPT_CONFIRM", SCOPE.merge(owner_id: 2))
    assert_equal false, policy("alice", "SHORTAGE_COUNT").call("SHORTAGE_COUNT", SCOPE) # no COUNT_EXECUTOR grant
  end

  test "AT06 begin_attempt! reads the user and grants again on every attempt and issues a new attempt id" do
    pol = policy("alice")
    within_tx { pol.begin_attempt!("RECEIPT_CONFIRM", :command, [SCOPE]) }
    first = pol.attempt_id
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("alice", "RECEIVER"))
    err = assert_raises(BusinessEngine::Error) { within_tx { pol.begin_attempt!("RECEIPT_CONFIRM", :command, [SCOPE]) } }
    assert_equal "DENIED", err.message
    assert_not_equal first, pol.attempt_id
  end

  test "begin_attempt! pins the lowest grant when several roles allow the action" do
    Wms::UserAdmin.grant!(@admin, user_id: @users["alice"], warehouse_id: 1, owner_id: 1, role: "COUNT_EXECUTOR")
    pol = policy("alice", "SHORTAGE_COUNT")
    within_tx { pol.begin_attempt!("SHORTAGE_COUNT", :command, [SCOPE]) }
    assert_equal grant_id_of("alice", "COUNT_EXECUTOR"), Wms::Sql.value("SELECT grant_id FROM scope_grant WHERE user_id=? AND role_code='COUNT_EXECUTOR'", @users["alice"])
  end

  # A command row and a document row may carry the same number; each audit row points at its own table (D7).
  test "AT13 the same number in command_receipt and be_doc_request is attributed to the right executor only" do
    db = ActiveRecord::Base.connection
    db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES (701,'WMS','K701','h','{}')")
    db.execute("INSERT INTO be_doc_request(request_id,source_system,request_key,payload_hash,result_data) VALUES (701,'WMS','D701','h','{}')")
    command = BusinessEngine::CommandReceipt.find(701)
    document = BusinessEngine::BeDocRequest.find(701)
    a = policy("alice")
    b = policy("bob", "RECEIPT_CONFIRM")
    within_tx do
      a.begin_attempt!("RECEIPT_CONFIRM", :command, [SCOPE]); a.record_success!(:command, command, [SCOPE])
      b.begin_attempt!("RECEIPT_CONFIRM", :document, [SCOPE]); b.record_success!(:document, document, [SCOPE])
    end
    rows = audit_rows("COMMAND_COMMITTED")
    assert_equal [[701, nil, @users["alice"]], [nil, 701, @users["bob"]]], rows.map { |r| r.values_at(:command_id, :doc_request_id, :actor_id) }
    # bob did not originate command 701, alice did not originate document 701
    assert_raises(BusinessEngine::Error) { within_tx { b.begin_attempt!("RECEIPT_CONFIRM", :command, [SCOPE]); b.authorize_replay!(:command, command, [SCOPE]) } }
    assert_raises(BusinessEngine::Error) { within_tx { a.begin_attempt!("RECEIPT_CONFIRM", :document, [SCOPE]); a.authorize_replay!(:document, document, [SCOPE]) } }
    within_tx { a.begin_attempt!("RECEIPT_CONFIRM", :command, [SCOPE]); a.authorize_replay!(:command, command, [SCOPE]) }
    assert_auth_clean
  end

  test "D13 NOT_ORIGIN, NOT_OWNER and SCOPE_CHANGED are distinct internal reasons behind one external DENIED" do
    db = ActiveRecord::Base.connection
    db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES (702,'WMS','K702','h','{}')")
    db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash,result_data) VALUES (703,'WMS','K703','h','{}')")
    legacy = BusinessEngine::CommandReceipt.find(702) # no origin row: made before user mode
    mine = BusinessEngine::CommandReceipt.find(703)
    a = policy("alice")
    within_tx { a.begin_attempt!("RECEIPT_CONFIRM", :command, [SCOPE]); a.record_success!(:command, mine, [SCOPE]) }
    reasons = {}
    [[:legacy, legacy, "alice", [SCOPE]], [:other, mine, "bob", [SCOPE]], [:scope, mine, "alice", [SCOPE.merge(owner_id: 2)]]].each do |label, row, who, scopes|
      pol = policy(who)
      begin
        within_tx { pol.begin_attempt!("RECEIPT_CONFIRM", :command, scopes) rescue nil; pol.authorize_replay!(:command, row, scopes) }
      rescue BusinessEngine::Error => e
        assert_equal "DENIED", e.message
        pol.record_denied!(e)
        reasons[label] = audit_rows("DENIED").last[:reason_code]
      end
    end
    assert_equal({ legacy: "NOT_ORIGIN", other: "NOT_OWNER", scope: "SCOPE_CHANGED" }, reasons)
  end

  test "record_denied! never raises and only references rows that exist" do
    pol = policy("alice")
    pol.call("RECEIPT_CONFIRM", { warehouse_id: 99, owner_id: 99 })
    pol.record_denied!(BusinessEngine::Error.new("DENIED"))
    row = audit_rows("DENIED").last
    assert_nil row[:warehouse_id]
    assert_equal "NO_GRANT", row[:reason_code]
    Wms::Audit.stub(:write!, ->(**) { raise "down" }) do
      assert_nothing_raised { pol.record_denied!(BusinessEngine::Error.new("DENIED")) }
    end
  end

  test "R-06 a string and a symbol disposition key together are refused" do
    assert_equal "FIELDS", assert_raises(BusinessEngine::Error) {
      Wms::EngineGateway.action_for("CHECK_DISPOSE", { "disposition" => "MISSING", disposition: "PASS" })
    }.message
    assert_equal "CHECK_DISPOSE:MISSING", Wms::EngineGateway.action_for("CHECK_DISPOSE", { "disposition" => "MISSING" })
  end

  test "the gateway hands the engine a policy object and never a Proc in user mode" do
    obj = Wms::EngineGateway.authorize_for(principal_for("alice"), "RECEIPT_CONFIRM")
    assert_instance_of Wms::ExecutionPolicy, obj
    assert_not_kind_of Proc, obj
    BusinessEngine::ExecutionPolicy::HOOKS.each { |hook| assert_respond_to obj, hook }
    assert_equal "DENIED", assert_raises(BusinessEngine::Error) { Wms::EngineGateway.authorize_for(nil, "RECEIPT_CONFIRM") }.message
    configure_wms(auth_mode: "legacy")
    assert_kind_of Proc, Wms::EngineGateway.authorize_for(nil, "RECEIPT_CONFIRM") # legacy keeps the lambda
  end
end
