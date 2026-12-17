require "test_helper"

# Count evidence in user mode. AT07, AT08, AT09, AT15, AT21 (and AT10 for the approval audit).
# Users: counter registers and executes, boss approves, other executes (no part in registration/approval).
class Wms::EvidenceServiceTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  setup do
    setup_auth!
    make_user("counter", "COUNTER", "COUNT_EXECUTOR", "LOSS_EXECUTOR")
    make_user("boss", "SUPERVISOR", "CANCELLER")
    make_user("other", "COUNT_EXECUTOR")
    @hold = shortage_fixture!
  end

  def stock_state = [table_snapshot.slice("stock_slice", "stock_ledger", "stock_hold", "work_event", "command_receipt")]

  def approved_evidence(ref: "R#{SecureRandom.hex(3)}")
    id = register_count("counter", @hold, ref: ref)
    Wms::EvidenceService.approve(principal_for("boss"), id)
    id
  end

  test "register stores the principal as counter, writes REGISTERED once, and a repeated source adds no audit" do
    id = register_count("counter", @hold, ref: "A")
    assert_equal id, register_count("counter", @hold, ref: "A")
    assert_equal @users["counter"], Wms::Sql.value("SELECT counted_by FROM count_evidence WHERE evidence_id=?", id)
    rows = audit_rows("REGISTERED")
    assert_equal 1, rows.size
    assert_equal [id, grant_id_of("counter", "COUNTER"), "EVIDENCE_REGISTER"], rows.first.values_at(:evidence_id, :grant_id, :action_code)
    assert_auth_clean
  end

  test "register without a COUNTER grant is refused and leaves no evidence" do
    assert_raises(BusinessEngine::Error) { register_count("other", @hold) }
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM count_evidence")
  end

  test "approve records the grant used; a second approval is refused" do
    id = approved_evidence
    row = Wms::Sql.one("SELECT approved_by, approved_grant_id, status FROM count_evidence WHERE evidence_id=?", id)
    assert_equal [@users["boss"], grant_id_of("boss", "SUPERVISOR"), "APPROVED"], row.values
    assert_equal 1, audit_rows("APPROVAL_COMMITTED").size
    assert_equal "EVIDENCE_STATE", assert_raises(BusinessEngine::Error) { Wms::EvidenceService.approve(principal_for("boss"), id) }.message
    assert_equal 1, audit_rows("APPROVAL_COMMITTED").size
    assert_auth_clean
  end

  # AT07
  test "AT07 the registrant cannot approve their own evidence" do
    Wms::UserAdmin.grant!(@admin, user_id: @users["counter"], warehouse_id: 1, owner_id: 1, role: "SUPERVISOR")
    id = register_count("counter", @hold)
    assert_equal "SELF_APPROVAL", assert_raises(Wms::ServiceError) { Wms::EvidenceService.approve(principal_for("counter"), id) }.message
    assert_equal "PENDING", evidence_status(id)
    assert_equal 0, audit_rows("APPROVAL_COMMITTED").size
  end

  test "AT07 the approver cannot execute; the registrant with a separate approver can" do
    Wms::UserAdmin.grant!(@admin, user_id: @users["boss"], warehouse_id: 1, owner_id: 1, role: "COUNT_EXECUTOR")
    id = approved_evidence
    before = stock_state
    assert_equal "MANAGER_REQUIRED", assert_raises(BusinessEngine::Error) { run_as("boss", "SHORTAGE_COUNT", count_input(@hold, id)) }.message
    assert_equal before, stock_state
    assert_equal "APPROVED", evidence_status(id)
    result = run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id))
    assert_equal "SHORTAGE_COUNT", result["scenario"]
    assert_equal "CONSUMED", evidence_status(id)
    recheck = audit_rows("APPROVER_RECHECK")
    assert_equal 1, recheck.size
    assert_equal [@users["counter"], @users["boss"], grant_id_of("boss", "SUPERVISOR"), id],
                 recheck.first.values_at(:actor_id, :checked_user_id, :grant_id, :evidence_id)
    assert_equal BusinessEngine::CommandReceipt.find_by(request_key: "C#{id}").command_id, recheck.first[:command_id]
    assert_equal 1, audit_rows("COMMAND_COMMITTED").size
    assert_invariants_clean
    assert_auth_clean
  end

  # AT08
  test "AT08 revoking the approver's grant invalidates the evidence; cancel and a new observation succeed" do
    id501 = approved_evidence(ref: "501")
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("boss", "SUPERVISOR"))
    new_grant = Wms::UserAdmin.grant!(@admin, user_id: @users["boss"], warehouse_id: 1, owner_id: 1, role: "SUPERVISOR")
    before = stock_state
    assert_equal "MANAGER_REQUIRED", assert_raises(BusinessEngine::Error) { run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id501)) }.message
    assert_equal before, stock_state
    assert_equal "APPROVED", evidence_status(id501)
    Wms::EvidenceService.cancel(principal_for("boss"), id501, reason: "GRANT_CHANGED")
    assert_equal "CANCELLED", evidence_status(id501)
    id502 = approved_evidence(ref: "502")
    assert_equal new_grant, Wms::Sql.value("SELECT approved_grant_id FROM count_evidence WHERE evidence_id=?", id502)
    run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id502))
    assert_equal ["CANCELLED", "CONSUMED"], [evidence_status(id501), evidence_status(id502)]
    assert_auth_clean
  end

  # AT09
  test "AT09 SHORTAGE_COUNT with a zero difference is consumed once by one parent event" do
    id = register_count("counter", @hold, ref: "Z", qty: 20)
    Wms::EvidenceService.approve(principal_for("boss"), id)
    run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id))
    row = Wms::Sql.one("SELECT status, consumed_event_id FROM count_evidence WHERE evidence_id=?", id)
    assert_equal "CONSUMED", row[:status]
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM work_event WHERE event_id=?", row[:consumed_event_id])
    assert_equal row[:consumed_event_id], Wms::Sql.value("SELECT consumed_event_id FROM count_evidence WHERE evidence_id=?", id)
    # the same evidence cannot be used again under a new key
    before = stock_state
    assert_raises(BusinessEngine::Error) { run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id, key: "again")) }
    assert_equal before, stock_state
  end

  test "AT09 wrong purpose, missing, pending and cancelled evidence add nothing" do
    pending = register_count("counter", @hold, ref: "P")
    cancelled = approved_evidence(ref: "X")
    Wms::EvidenceService.cancel(principal_for("boss"), cancelled, reason: "WRONG_COUNT")
    before = stock_state
    [pending, cancelled, 999_999].each do |id|
      assert_raises(BusinessEngine::Error, "evidence #{id}") { run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id)) }
    end
    assert_equal before, stock_state
    assert_equal %w[PENDING CANCELLED], [evidence_status(pending), evidence_status(cancelled)]
  end

  test "AT09 a MISSING loss uses its own evidence and the LOSS_EXECUTOR grant" do
    rebuild_database! # a fresh database for this case
    setup_auth!
    make_user("counter", "COUNTER", "LOSS_EXECUTOR")
    make_user("boss", "SUPERVISOR")
    make_user("plain", "COUNT_EXECUTOR")
    @lab = nil
    check = missing_fixture!
    id = Wms::EvidenceService.register(principal_for("counter"), purpose: "MISSING", issuer: "CNT", source_ref: "M1", counted_qty: 0, check_id: check)
    Wms::EvidenceService.approve(principal_for("boss"), id)
    before = stock_state
    assert_equal "DENIED", assert_raises(BusinessEngine::Error) { run_as("plain", "CHECK_DISPOSE", missing_input(check, id)) }.message
    assert_equal "DENIED", assert_raises(BusinessEngine::Error) { run_as("counter", "CHECK_DISPOSE", missing_input(check, id).merge(disposition: "DAMAGE")) }.message
    assert_equal before, stock_state
    run_as("counter", "CHECK_DISPOSE", missing_input(check, id))
    assert_equal "CONSUMED", evidence_status(id)
    assert_equal ["CHECK_DISPOSE:MISSING"], audit_rows("COMMAND_COMMITTED").map { |r| r[:action_code] }
    assert_invariants_clean
  end

  # AT15
  test "AT15 a database error while checking permission is raised, an explicit refusal is a refusal" do
    id = register_count("counter", @hold)
    busy = ->(*) { raise ActiveRecord::StatementTimeout, "busy" }
    assert_raises(ActiveRecord::StatementTimeout) do
      BusinessEngine::CountEvidenceStore.approve(id, approver_id: @users["boss"], permission: busy)
    end
    assert_equal "MANAGER_REQUIRED", assert_raises(BusinessEngine::Error) {
      BusinessEngine::CountEvidenceStore.approve(id, approver_id: @users["boss"], permission: ->(*) { false })
    }.message
    assert_equal "PENDING", evidence_status(id)
    assert_equal 503, Wms::ErrorMapper.call(ActiveRecord::StatementTimeout.new("busy")).status
  end

  # AT21
  test "AT21 a legacy approval without a grant is not accepted in user mode" do
    id = register_count("counter", @hold)
    BusinessEngine::CountEvidenceStore.approve(id, approver_id: @users["boss"], permission: ->(*) { true }) # grant_id omitted
    assert_nil Wms::Sql.value("SELECT approved_grant_id FROM count_evidence WHERE evidence_id=?", id)
    before = stock_state
    assert_equal "MANAGER_REQUIRED", assert_raises(BusinessEngine::Error) { run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id)) }.message
    assert_equal before, stock_state
    assert_equal "APPROVED", evidence_status(id)
  end

  test "AT21 evidence cancelled after approval cannot be used, and the original approval is kept" do
    id = approved_evidence
    approver, grant = Wms::Sql.one("SELECT approved_by, approved_grant_id FROM count_evidence WHERE evidence_id=?", id).values
    Wms::EvidenceService.cancel(principal_for("boss"), id, reason: "RECOUNT")
    assert_equal [approver, grant], Wms::Sql.one("SELECT approved_by, approved_grant_id FROM count_evidence WHERE evidence_id=?", id).values
    before = stock_state
    assert_raises(BusinessEngine::Error) { run_as("counter", "SHORTAGE_COUNT", count_input(@hold, id)) }
    assert_equal before, stock_state
    assert_equal 1, audit_rows("CANCELLED").size
    assert_equal "RECOUNT", audit_rows("CANCELLED").first[:reason_code]
    assert_auth_clean
  end

  test "AT21 a failing approval audit rolls the approval back" do
    id = register_count("counter", @hold)
    failing = ->(**kw) { kw[:kind] == "APPROVAL_COMMITTED" ? raise("audit down") : :ok }
    assert_raises(RuntimeError) { Wms::Audit.stub(:write!, failing) { Wms::EvidenceService.approve(principal_for("boss"), id) } }
    assert_equal "PENDING", evidence_status(id)
    assert_nil Wms::Sql.value("SELECT approved_grant_id FROM count_evidence WHERE evidence_id=?", id)
  end

  test "cancel needs a reason code and the CANCELLER grant" do
    id = register_count("counter", @hold)
    assert_equal "REASON", assert_raises(Wms::ServiceError) { Wms::EvidenceService.cancel(principal_for("boss"), id, reason: "free text") }.message
    assert_equal "DENIED", assert_raises(BusinessEngine::Error) { Wms::EvidenceService.cancel(principal_for("counter"), id, reason: "NO_NEED") }.message
    assert_equal "PENDING", evidence_status(id)
  end
end
