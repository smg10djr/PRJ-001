# P07-A completion: the engine starts on PostgreSQL and processes inbound and outbound end to end (EX-007 STEP 01~20
# inputs, no table comparison here: that is PG-01 in P07-B), replays a request idempotently, and consumes one stored
# count evidence (MISSING with an approval grant, SHORTAGE_COUNT without one).
require "minitest"
require_relative "pg_support"
require_relative "../test/full_lab"

class PgFlowTest < Minitest::Test
  include PgTestDatabase
  include BusinessEngine
  DAY = "2026-12-15"
  K = { warehouse_id: 1, owner_id: 1, product_id: 1 }.freeze
  ALLOW = ->(_, s) { s == K }
  APPROVER = ->(_code, scope, input) { 7 if scope == K && input["approver_id"] == 7 }
  PERM = ->(_action, actor, scope) { actor == 7 && scope[:owner_id] == 1 }

  def test_ex007_inputs_inbound_to_outbound
    lab = FullLab.new
    (1..20).each { |n| lab.results[n] = lab.execute_step(n) }
    assert_clean_views
    # Final quantities of EX-007 (ADR-DEV-002): 11 events, 14 ledger rows, stock 10 available.
    assert_equal [11, 14], [WorkEvent.count, StockLedger.count]
    assert_equal BigDecimal("10"), BigDecimal(VAvailability.first.raw_available.to_s)
    assert_equal BigDecimal("80"), OutboundLine.first.issued_qty
    # idempotent replay of a stock command (STEP 04 receipt) returns the stored result and writes nothing
    before = [CommandReceipt.count, WorkEvent.count, StockLedger.count, @db.select_value("SELECT last_value FROM lab_seq")]
    first = JSON.parse(CommandReceipt.find_by!(request_key: lab.class::DATA_SET[4]["input"]["request_key"]).result_data)
    replay = lab.step(4, arrival_line_id: lab.results[2]["line_ids"].first, inspection_id: lab.results[3]["line_ids"].first)
    assert_equal first, replay
    assert_equal before[0, 3], [CommandReceipt.count, WorkEvent.count, StockLedger.count]
    assert_equal 0, @db.select_value("SELECT count(*) FROM pg_trigger WHERE NOT tgisinternal").to_i
  end

  def missing_setup(lab)
    (1..13).each { |n| lab.results[n] = lab.execute_step(n) }
    @picked = lab.results[13]["commitment_id"]
    @order = lab.results[9]["line_ids"].first
    @check = lab.issue("OUTBOUND_CHECK", { request_key: "qc", warehouse_id: 1, owner_id: 1,
      lines: [{ commitment_id: @picked, pass_qty: 45, fail_qty: 5 }] })["line_ids"].first
  end

  # Approver 7 holds a scope grant made by user 1 (fixture rows; the grant-service path is AUTH-04's, not P07-A's).
  def grant_for_approver
    now = 1_734_000_000_000
    @db.execute("INSERT INTO wms_user(user_id,issuer,subject,status,created_at) VALUES (1,'T','admin','ACTIVE',#{now}),(7,'T','mgr','ACTIVE',#{now})")
    @db.select_value("INSERT INTO scope_grant(user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) VALUES (7,1,1,'COUNT_APPROVER',#{now},1) RETURNING grant_id").to_i
  end

  def test_missing_evidence_consumed_once_with_grant
    lab = FullLab.new
    missing_setup(lab)
    grant = grant_for_approver
    id = CountEvidenceStore.register(purpose: "MISSING", issuer: "CNT", source_ref: "R1", check_id: @check, counted_qty: 0, counted_by: 5)
    CountEvidenceStore.approve(id, approver_id: 7, permission: PERM, grant_id: grant)
    input = { request_key: "M1", source_id: "M1", effective_date: DAY, outbound_line_id: @order, check_id: @check,
              evidence_id: id, disposition: "MISSING", dispose_qty: 5 }
    r = Executor.call("CHECK_DISPOSE", input, authorize: ALLOW, approval: APPROVER, evidence: CountEvidenceStore.source)
    row = @db.select_one("SELECT * FROM count_evidence WHERE evidence_id=#{id}")
    assert_equal ["CONSUMED", r["event_id"], grant], row.values_at("status", "consumed_event_id", "approved_grant_id")
    assert_operator row["consumed_at"], :>=, row["approved_at"]
    assert_equal r, Executor.call("CHECK_DISPOSE", input, authorize: ALLOW, approval: APPROVER, evidence: CountEvidenceStore.source)
    other = assert_raises(Error) do
      Executor.call("CHECK_DISPOSE", input.merge(request_key: "M2", source_id: "M2"), authorize: ALLOW, approval: APPROVER,
                    evidence: CountEvidenceStore.source)
    end
    refute_nil other.message
    assert_equal 1, @db.select_value("SELECT count(*) FROM count_evidence WHERE status='CONSUMED'").to_i
    # The grant and approval rows are fixtures without AUTH-04 audit rows, so v_auth_errors is expected to name them;
    # the audited path runs through the Rails services (app/wms/test/pg). Engine invariant views must be empty.
    assert_clean_views(PgSupport::INVARIANT_VIEWS - ["v_auth_errors"])
  end

  def test_shortage_count_evidence_consumed_without_grant
    lab = FullLab.new
    (1..12).each { |n| lab.results[n] = lab.execute_step(n) }
    task = lab.results[12]["line_ids"].first
    order = lab.results[9]["line_ids"].first
    lab.step(13, task_line_id: task, pick_qty: 70)
    hold = Executor.call("PICK_SHORTAGE", { request_key: "S", source_id: "S", effective_date: DAY, outbound_line_id: order,
      task_line_id: task, short_qty: 10 }, authorize: ALLOW)["hold_id"]
    id = CountEvidenceStore.register(purpose: "SHORTAGE_COUNT", issuer: "CNT", source_ref: "C1", hold_id: hold, counted_qty: 20, counted_by: 5)
    CountEvidenceStore.approve(id, approver_id: 7, permission: PERM)
    r = Executor.call("SHORTAGE_COUNT", { request_key: "C1", source_id: "C1", effective_date: DAY, hold_id: hold, evidence_id: id,
      counted_qty: 20 }, authorize: ALLOW, approval: APPROVER, evidence: CountEvidenceStore.source)
    row = @db.select_one("SELECT status, consumed_event_id, approved_grant_id FROM count_evidence WHERE evidence_id=#{id}")
    assert_equal ["CONSUMED", nil], row.values_at("status", "approved_grant_id")
    assert_equal WorkEvent.where(command_id: CommandReceipt.find_by!(request_key: "C1").command_id).pluck(:event_id).include?(row["consumed_event_id"]), true
    refute_nil r
    assert_clean_views
  end
end
