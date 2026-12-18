require "test_helper"
require_relative "../../../support/evidence_api_support"

# P09-03 IN03: the three evidence write paths over HTTP (user mode). Business rows are made only through engine
# calls and the API; expected values are written by hand from the API contract and the test table.
class Api::V1::CountEvidencesTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include EvidenceApi

  setup { setup_evidence_world! }
  teardown do
    assert_response_shapes!
    teardown_evidence_world!
  end

  def consume!(hold, id, qty: 15) = run_as("alice", "SHORTAGE_COUNT", count_input(hold, id, qty: qty))

  # ---- normal ---------------------------------------------------------------------------------------------

  test "IN03-01 register, approve and consume a shortage count evidence" do
    hold = hold!
    register_req(sc_body(hold, "CNT-1", 15), as: "alice")
    assert_response :ok
    id = response.parsed_body["evidence_id"]
    assert_equal({ "evidence_id" => id }, response.parsed_body)
    assert_equal "PENDING", evidence(id)["status"]
    assert_equal @users["alice"], evidence(id)["counted_by"]
    assert_equal 15_000, evidence(id)["counted_milli"]

    approve_req(id, as: "bob")
    assert_response :ok
    assert_equal({ "evidence_id" => id, "status" => "APPROVED" }, response.parsed_body)
    row = evidence(id)
    assert_equal ["APPROVED", @users["bob"], grant_id_of("bob", "SUPERVISOR")], row.values_at("status", "approved_by", "approved_grant_id")

    consume!(hold, id)
    assert_equal "CONSUMED", evidence_status(id)
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM work_event WHERE event_id=?", evidence(id)["consumed_event_id"])
    assert_equal 1, audit_rows("REGISTERED").size
    assert_equal 1, audit_rows("APPROVAL_COMMITTED").size
    assert_equal [], denied_rows
    assert_auth_clean
    assert_invariants_clean
  end

  test "IN03-02 register, approve and consume a MISSING evidence" do
    check = missing_fixture!
    register_req(ms_body(check, "CNT-M1", 0), as: "alice")
    assert_response :ok
    id = response.parsed_body["evidence_id"]
    row = evidence(id)
    assert_equal ["MISSING", nil, check, "PENDING", 5000, 0], row.values_at("purpose_code", "hold_id", "check_id", "status", "book_milli", "counted_milli")
    approve_req(id, as: "bob")
    assert_response :ok
    assert_equal 5000, evidence(id)["approved_loss_milli"]
    run_as("alice", "CHECK_DISPOSE", missing_input(check, id))
    assert_equal "CONSUMED", evidence_status(id)
    assert_equal ["CHECK_DISPOSE:MISSING"], audit_rows("COMMAND_COMMITTED").map { |r| r[:action_code] }
    assert_invariants_clean
    assert_auth_clean
  end

  test "IN03-03 cancel a PENDING and an APPROVED evidence" do
    pending = new_evidence("CNT-C1")
    approved = approved_evidence("CNT-C2")
    cancel_req(pending, as: "carl", reason: "COUNT_ERROR")
    assert_response :ok
    assert_equal({ "evidence_id" => pending, "status" => "CANCELLED" }, response.parsed_body)
    cancel_req(approved, as: "carl", reason: "RECOUNT")
    assert_response :ok
    assert_equal %w[CANCELLED CANCELLED], [evidence_status(pending), evidence_status(approved)]
    rows = audit_rows("CANCELLED")
    assert_equal [%w[COUNT_ERROR RECOUNT], [@users["carl"]] * 2, [pending, approved]],
                 [rows.map { |r| r[:reason_code] }, rows.map { |r| r[:actor_id] }, rows.map { |r| r[:evidence_id] }]
    before = business_state
    error = assert_raises(BusinessEngine::Error) { consume!(hold!, approved, qty: 15) }
    refute_nil error.message
    assert_equal before, business_state
  end

  # ---- input checks ---------------------------------------------------------------------------------------

  test "IN03-06 bad bodies, unknown keys and server-owned keys are refused before the service" do
    hold = hold!
    before = business_state
    register_req(nil, raw: "{")
    assert_error 400, "BAD_JSON"
    register_req(nil, raw: "[]")
    assert_error 400, "BAD_JSON"
    register_req(nil, raw: "")
    assert_error 400, "BAD_JSON"
    register_req(nil, raw: %({"purpose":"#{'a' * 1_048_577}"}))
    assert_error 413, "PAYLOAD_TOO_LARGE"
    register_req(sc_body(hold, "X1").merge(surprise: 1))
    assert_error 400, "UNKNOWN_PARAM", params: ["surprise"]
    %w[counted_by approved_by actor_id grant_id business_day status warehouse_id owner_id].each do |key|
      register_req(sc_body(hold, "X1").merge(key => 99))
      assert_error 400, "UNKNOWN_PARAM", params: [key]
    end
    many = (1..25).to_h { |i| ["k#{i}", 1] }
    register_req(sc_body(hold, "X1").merge(many))
    assert_equal 20, response.parsed_body.dig("error", "params").size
    assert_equal before, business_state
    assert_equal [], new_audit_rows
    id = new_evidence("X-OK")
    approve_req(id, as: "bob", body: { approved_by: 1 })
    assert_error 400, "UNKNOWN_PARAM", params: ["approved_by"]
    approve_req(id, as: "bob", raw: "[1]")
    assert_error 400, "BAD_JSON"
    cancel_req(id, body: { reason: "OK_REASON", actor_id: 1 })
    assert_error 400, "UNKNOWN_PARAM", params: ["actor_id"]
    assert_equal ["PENDING", nil, @users["alice"]], evidence(id).values_at("status", "approved_by", "counted_by")
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM count_evidence")
    assert_equal ["REGISTERED"], new_audit_rows.map { |r| r[:kind] }
  end

  test "IN03-07 purpose and target id combinations" do
    hold = hold!
    before = business_state
    [
      [sc_body(hold, "P1").except(:purpose), 400, "FIELDS"],
      [sc_body(hold, "P1").merge(purpose: "OTHER"), 400, "EVIDENCE_PURPOSE"],
      [sc_body(hold, "P1").merge(purpose: nil), 400, "EVIDENCE_PURPOSE"],
      [sc_body(hold, "P1").merge(purpose: 5), 400, "EVIDENCE_PURPOSE"],
      [sc_body(hold, "P1").merge(check_id: 3), 400, "FIELDS"],
      [sc_body(hold, "P1").except(:hold_id).merge(check_id: 3), 400, "FIELDS"],
      [ms_body(3, "P1").merge(hold_id: hold), 400, "FIELDS"],
      [ms_body(3, "P1").except(:check_id).merge(hold_id: hold), 400, "FIELDS"],
      [sc_body(hold, "P1").except(:hold_id), 400, "FIELDS"],
      [sc_body(hold, "P1").except(:issuer), 400, "FIELDS"],
      [sc_body(hold, "P1").except(:source_ref), 400, "FIELDS"],
      [sc_body(hold, "P1").except(:counted_qty), 400, "FIELDS"]
    ].each do |body, status, code|
      register_req(body)
      assert_error status, code
    end
    assert_equal before, business_state
    assert_equal [], new_audit_rows
  end

  test "IN03-08 ids must be strict JSON integers; path ids strict digits" do
    hold = hold!
    before = [business_state, audit_rows.size]
    ["77", 77.0, 0, -1, 1_000_000_000_000_000_000, true, nil, [77]].each do |bad|
      register_req(sc_body(bad, "I1"))
      assert_error 400, "ID"
    end
    register_req(nil, raw: %({"purpose":"SHORTAGE_COUNT","issuer":"CNT","source_ref":"I1","counted_qty":"1","hold_id":77.0}))
    assert_error 400, "ID"
    %w[abc 0 01 1.5 1000000000000000000 -1].each do |bad|
      approve_req(bad)
      assert_error 400, "ID"
      cancel_req(bad)
      assert_error 400, "ID"
    end
    assert_equal before, [business_state, audit_rows.size]
    assert_equal [], @events.values.flatten, "the service is never reached, so nothing is logged"
    register_req(sc_body(hold, "I-OK"))
    assert_response :ok
  end

  test "IN03-09 counted_qty" do
    hold = hold!
    before = [business_state, audit_rows.size]
    [-1, "-1", "1e2", "1.2345", "", " 1", "1,5", 1.5, "1234567890123", 1_234_567_890_123, nil, true].each do |bad|
      register_req(sc_body(hold, "Q1", bad))
      assert_equal 400, response.status, bad.inspect
      assert_equal "PRECISION", response.parsed_body.dig("error", "code"), bad.inspect
    end
    register_req(nil, raw: %({"purpose":"SHORTAGE_COUNT","issuer":"CNT","source_ref":"Q1","counted_qty":1e2,"hold_id":#{hold}}))
    assert_error 400, "PRECISION"
    assert_equal before, [business_state, audit_rows.size]
    register_req(sc_body(hold, "Q-DEC", "0.001"))
    assert_response :ok
    assert_equal 1, evidence(response.parsed_body["evidence_id"])["counted_milli"]
    register_req(sc_body(hold, "Q-INT", 5))
    assert_response :ok
    assert_equal 5000, evidence(response.parsed_body["evidence_id"])["counted_milli"]
  end

  test "IN03-10 issuer and source_ref format and bounds" do
    hold = hold!
    ["", "   ", "a" * 41, "a b", "a/b", "a\u0001b", "한글", nil, 5].each do |bad|
      register_req(sc_body(hold, "R1").merge(issuer: bad))
      assert_error 400, "EVIDENCE_REF"
    end
    ["", "   ", "a" * 101, "a b", "a/b", "a\nb", "a\u0000b", nil, 5].each do |bad|
      register_req(sc_body(hold, "R1").merge(source_ref: bad))
      assert_error 400, "EVIDENCE_REF"
    end
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM count_evidence")
    assert_equal [], new_audit_rows
    register_req(sc_body(hold, "a").merge(issuer: "I"))
    assert_response :ok
    register_req(sc_body(hold, "b" * 100).merge(issuer: "i" * 40))
    assert_response :ok
    register_req(sc_body(hold, "Az09_.:-").merge(issuer: "A-z_9.:"))
    assert_response :ok
  end

  test "IN03-11 cancel reason format" do
    id = new_evidence("CR-1")
    before = business_state
    ["count_error", "", "A" * 41, "1ABC", "A B", 5, nil, ["A"]].each do |bad|
      cancel_req(id, body: { reason: bad })
      assert_error 400, "REASON"
    end
    cancel_req(id, body: {})
    assert_error 400, "FIELDS"
    cancel_req(id, body: [])
    assert_error 400, "BAD_JSON"
    assert_equal before, business_state
    cancel_req(id, reason: "A" * 40)
    assert_response :ok
  end

  # ---- permission refusals --------------------------------------------------------------------------------

  test "IN03-13 authentication failures on all four paths" do
    id = new_evidence("AUTH-1")
    paths = [[:post, EVIDENCES], [:post, "#{EVIDENCES}/#{id}/approve"], [:post, "#{EVIDENCES}/#{id}/cancel"], [:get, "#{AUDIT}?warehouse_id=1&owner_id=1"]]
    foreign = other_verifier.issue(sub: "alice", exp: Time.now.to_i + 600)
    stranger = token_for("stranger")
    disabled = token_for("eve")
    Wms::UserAdmin.disable!(@admin, user_id: @users["eve"])
    before = [business_state, audit_snapshot] # the account change wrote its own audit row
    paths.each do |verb, path|
      [[nil, 401, "UNAUTHORIZED"], [foreign, 401, "UNAUTHORIZED"], ["", 401, "UNAUTHORIZED"], [stranger, 403, "FORBIDDEN"], [disabled, 403, "FORBIDDEN"]].each do |token, status, code|
        headers = JSON_HEADERS.dup
        headers["Authorization"] = "Bearer #{token}" unless token.nil?
        send(verb, path, params: verb == :post ? "{}" : nil, headers: headers)
        @responses << [response.status, response.body]
        assert_error status, code
      end
    end
    configure_wms(verifier: nil)
    paths.each do |verb, path|
      send(verb, path, params: verb == :post ? "{}" : nil, headers: JSON_HEADERS.merge("Authorization" => "Bearer #{token_for('alice')}"))
      @responses << [response.status, response.body]
      assert_error 503, "AUTH_NOT_CONFIGURED"
    end
    assert_equal before, [business_state, audit_snapshot]
  end

  test "IN03-14 another role on the pair: 403 DENIED with exactly one DENIED row each" do
    id = new_evidence("PERM-1")
    cases = [
      [-> { register_req(sc_body(hold!, "PERM-2"), as: "hal") }, nil],
      [-> { approve_req(id, as: "hal") }, id],
      [-> { cancel_req(id, as: "hal") }, id],
      [-> { register_req(sc_body(hold!, "PERM-3"), as: "bob") }, nil],
      [-> { cancel_req(id, as: "bob") }, id],
      [-> { approve_req(id, as: "alice") }, id],
      [-> { register_req(sc_body(hold!, "PERM-4"), as: "dina") }, nil]
    ]
    cases.each_with_index do |(call, evidence_id), i|
      business = business_state
      rows = audit_rows.size
      denied_before = denied_rows.size
      call.call
      assert_error 403, "DENIED"
      assert_equal business, business_state, "case #{i}"
      assert_equal rows + 1, audit_rows.size, "case #{i}"
      assert_equal denied_before + 1, denied_rows.size
      assert_equal ["NO_GRANT", 1, 1, evidence_id, "DENY"],
                   denied_rows.last.values_at(:reason_code, :warehouse_id, :owner_id, :evidence_id, :decision), "case #{i}"
    end
    assert_equal "PENDING", evidence_status(id)
    assert_equal 7, denied_rows.size
    assert_auth_clean
  end

  test "IN03-15 the registrant cannot approve their own evidence" do
    id = new_evidence("SELF-1", as: "fox")
    business = business_state
    approve_req(id, as: "fox")
    assert_error 403, "SELF_APPROVAL"
    assert_equal business, business_state
    assert_equal ["PENDING", nil], evidence(id).values_at("status", "approved_by")
    assert_equal [["SELF_APPROVAL", id]], denied_rows.map { |r| r.values_at(:reason_code, :evidence_id) }
    assert_equal [], audit_rows("APPROVAL_COMMITTED")
  end

  test "IN03-16 no role on the pair: 404 for existing and missing targets alike, the DENIED row stays" do
    hold = hold!
    id = new_evidence("HID-1")
    %w[gus eve].each do |name|
      approve_req(999_999, as: name)
      reference = [response.status, response.body]
      assert_equal 404, reference.first
      assert_equal({ "error" => { "code" => "NOT_FOUND" } }, response.parsed_body)
      denied = denied_rows.size
      business = business_state
      register_req(sc_body(hold, "H1"), as: name)
      assert_equal reference, [response.status, response.body]
      approve_req(id, as: name)
      assert_equal reference, [response.status, response.body]
      cancel_req(id, as: name)
      assert_equal reference, [response.status, response.body]
      assert_equal denied + 3, denied_rows.size, name
      assert_equal ["NO_GRANT"], denied_rows.last(3).map { |r| r[:reason_code] }.uniq
      assert_equal [[1, 1]], denied_rows.last(3).map { |r| r.values_at(:warehouse_id, :owner_id) }.uniq
      assert_equal [nil, id, id], denied_rows.last(3).map { |r| r[:evidence_id] }
      assert_equal business, business_state
    end
  end

  test "IN03-17 revoked grant and disabled user" do
    id = new_evidence("REV-1")
    # vic keeps VIEWER on the pair, so a lost SUPERVISOR is "another role": 403 DENIED
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("vic", "SUPERVISOR"))
    approve_req(id, as: "vic")
    assert_error 403, "DENIED"
    assert_equal [["NO_GRANT", id]], denied_rows.map { |r| r.values_at(:reason_code, :evidence_id) }
    # bob's only role is revoked: no role at all on the pair, 404 by rule 8.1 (the test table's 403 conflicts, see the result)
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("bob", "SUPERVISOR"))
    approve_req(id, as: "bob")
    assert_error 404, "NOT_FOUND"
    assert_equal 2, denied_rows.size
    Wms::UserAdmin.disable!(@admin, user_id: @users["bob2"])
    approve_req(id, as: "bob2")
    assert_error 403, "FORBIDDEN"
    assert_equal 2, denied_rows.size
    assert_equal ["PENDING", nil], evidence(id).values_at("status", "approved_by")
  end

  test "IN03-19 legacy mode opens none of the four paths" do
    id = new_evidence("LEG-1")
    configure_wms(auth_mode: "legacy")
    business = business_state
    audit = audit_snapshot
    headers = JSON_HEADERS.merge("Authorization" => "Bearer #{WmsTestDatabase::TOKEN}")
    [[:post, EVIDENCES, JSON.generate(sc_body(hold!, "LEG-2"))], [:post, "#{EVIDENCES}/#{id}/approve", "{}"],
     [:post, "#{EVIDENCES}/#{id}/cancel", JSON.generate(reason: "COUNT_ERROR")],
     [:get, "#{AUDIT}?warehouse_id=1&owner_id=1", nil]].each do |verb, path, body|
      send(verb, path, params: body, headers: headers)
      @responses << [response.status, response.body]
      assert_error 403, "FORBIDDEN"
    end
    assert_equal [business, audit], [business_state, audit_snapshot]
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM count_evidence")
  end

  # ---- resend ---------------------------------------------------------------------------------------------

  test "IN03-20 same registrant, same content: same id, no new rows" do
    first = new_evidence("DUP-1")
    rows = [Wms::Sql.value("SELECT count(*) FROM count_evidence"), audit_rows("REGISTERED").size]
    register_req(sc_body(hold!, "DUP-1", 15), as: "alice")
    assert_response :ok
    assert_equal({ "evidence_id" => first }, response.parsed_body)
    assert_equal rows, [Wms::Sql.value("SELECT count(*) FROM count_evidence"), audit_rows("REGISTERED").size]
  end

  test "IN03-21 and IN03-37 a used source with other content or another user is 409 and says nothing else" do
    first = new_evidence("SRC-1")
    rows = [Wms::Sql.value("SELECT count(*) FROM count_evidence"), audit_rows.size]
    register_req(sc_body(hold!, "SRC-1", 10), as: "alice") # changed quantity
    assert_error 409, "EVIDENCE_SOURCE_CONFLICT"
    register_req(sc_body(hold!, "SRC-1", 15), as: "ann") # another registrant of the same pair
    assert_error 409, "EVIDENCE_SOURCE_CONFLICT"
    refute_includes response.body, first.to_s
    assert_equal rows, [Wms::Sql.value("SELECT count(*) FROM count_evidence"), audit_rows.size]
    assert_equal %w[EVIDENCE_SOURCE_CONFLICT EVIDENCE_SOURCE_CONFLICT], rejection_codes
    3.times { register_req(sc_body(hold!, "SRC-1", 9), as: "ann") } # repeated probing is visible in the ops log
    assert_equal 5, rejection_codes.count("EVIDENCE_SOURCE_CONFLICT")
  end

  test "IN03-22 without a role a used source cannot be told from a free one" do
    new_evidence("TAKEN-1")
    %w[eve gus].each do |name|
      register_req(sc_body(hold!, "TAKEN-1"), as: name)
      used = [response.status, response.body]
      register_req(sc_body(hold!, "FREE-#{name}"), as: name)
      assert_equal used, [response.status, response.body], name
      assert_equal 404, used.first
    end
    register_req(sc_body(hold!, "TAKEN-1"), as: "hal") # another role on the pair: 403, still no source information
    assert_error 403, "DENIED"
  end

  test "IN03-23 and IN03-44 approve resend by the same user answers 200, another user 409" do
    id = new_evidence("APR-1")
    approve_req(id, as: "bob")
    assert_response :ok
    state = [evidence(id), audit_rows.size, business_state]
    @events.clear
    approve_req(id, as: "bob")
    assert_response :ok
    assert_equal({ "evidence_id" => id, "status" => "APPROVED" }, response.parsed_body)
    assert_equal state, [evidence(id), audit_rows.size, business_state]
    assert_equal ["EVIDENCE_STATE"], rejection_codes, "a replayed 200 still leaves one business rejection log (IN03-44)"
    approve_req(id, as: "bob2")
    assert_error 409, "EVIDENCE_STATE"
    refute_includes response.body, @users["bob"].to_s
    assert_equal state, [evidence(id), audit_rows.size, business_state]
    assert_equal 1, audit_rows("APPROVAL_COMMITTED").size
  end

  test "IN03-24 and IN03-44 cancel resend: same user and reason 200, other reason or user 409" do
    id = new_evidence("CAN-1")
    cancel_req(id, as: "carl", reason: "COUNT_ERROR")
    assert_response :ok
    state = [evidence(id), audit_rows.size]
    @events.clear
    cancel_req(id, as: "carl", reason: "COUNT_ERROR")
    assert_response :ok
    assert_equal({ "evidence_id" => id, "status" => "CANCELLED" }, response.parsed_body)
    assert_equal ["EVIDENCE_STATE"], rejection_codes
    cancel_req(id, as: "carl", reason: "OTHER_REASON")
    assert_error 409, "EVIDENCE_STATE"
    cancel_req(id, as: "carl2", reason: "COUNT_ERROR")
    assert_error 409, "EVIDENCE_STATE"
    refute_includes response.body, "COUNT_ERROR"
    assert_equal state, [evidence(id), audit_rows.size]
    assert_equal 1, audit_rows("CANCELLED").size
  end

  test "IN03-25 a consumed evidence can be neither approved nor cancelled" do
    id = approved_evidence("USED-1")
    consume!(hold!, id)
    business = business_state
    audit = audit_rows.size
    approve_req(id, as: "bob")
    assert_error 409, "EVIDENCE_STATE"
    cancel_req(id, as: "carl")
    assert_error 409, "EVIDENCE_STATE"
    assert_equal "CONSUMED", evidence_status(id)
    assert_equal [business, audit], [business_state, audit_rows.size]
  end

  test "IN03-26 a registration resent after consumption is refused by the current values (Q7-A limit)" do
    id = approved_evidence("LATE-1")
    consume!(hold!, id)
    business = business_state
    register_req(sc_body(hold!, "LATE-1", 15), as: "alice")
    assert_equal 422, response.status
    assert_includes %w[NOT_OPEN_SHORTAGE EVIDENCE_QTY], response.parsed_body.dig("error", "code")
    assert_equal business, business_state
  end

  # ---- rollback and integrity -----------------------------------------------------------------------------

  test "IN03-27 an audit failure rolls the approval back; the same request succeeds once afterwards" do
    id = new_evidence("RB-1")
    real = Wms::Audit.method(:write!)
    after = lambda do |**kw|
      real.call(**kw)
      raise ActiveRecord::StatementInvalid, "injected"
    end
    before = ->(**_kw) { raise ActiveRecord::StatementInvalid, "injected" }
    [after, before].each do |injected|
      snapshot = [business_state, audit_snapshot]
      Wms::Audit.stub(:write!, injected) { approve_req(id, as: "bob") }
      assert_error 500, "DB_ERROR"
      assert_equal ["PENDING", nil, nil], evidence(id).values_at("status", "approved_by", "approved_grant_id")
      assert_equal snapshot, [business_state, audit_snapshot]
    end
    approve_req(id, as: "bob")
    assert_response :ok
    assert_equal 1, audit_rows("APPROVAL_COMMITTED").size
    assert_equal 2, @events["wms.system_fault"].size
    assert_auth_clean
  end

  test "IN03-28 a failing refusal audit write keeps the refusal and raises one alarm" do
    id = new_evidence("DAF-1")
    real = Wms::Audit.method(:write!)
    flaky = ->(**kw) { kw[:kind] == "DENIED" ? raise(ActiveRecord::StatementInvalid, "injected") : real.call(**kw) }
    business = business_state
    Wms::Audit.stub(:write!, flaky) { approve_req(id, as: "hal") }
    assert_error 403, "DENIED"
    assert_equal ["DENIED_AUDIT_WRITE_FAILED"], @events["wms.alarm"].map { |e| e[:event] }
    assert_equal [], denied_rows
    assert_equal business, business_state
    @events.clear
    Wms::Audit.stub(:write!, flaky) { approve_req(id, as: "eve") } # the concealed 404 keeps the alarm rule too
    assert_error 404, "NOT_FOUND"
    assert_equal 1, @events["wms.alarm"].size
  end

  test "IN03-29 the service refuses an outer transaction; the controller never opens one" do
    id = new_evidence("OUT-1")
    business = business_state
    error = assert_raises(BusinessEngine::Error) do
      ActiveRecord::Base.transaction { Wms::EvidenceService.approve(principal_for("bob"), id) }
    end
    assert_equal "OUTER_TRANSACTION", error.message
    result = Wms::ErrorMapper.call(error)
    assert_equal [500, "OUTER_TRANSACTION"], [result.status, result.code]
    assert_equal [business, []], [business_state, denied_rows]
    approve_req(id, as: "bob") # the normal call is unaffected
    assert_response :ok
  end

  test "IN03-30 BUSY is retried three times at most, only BUSY, and leaves nothing half done" do
    id = new_evidence("BUSY-1")
    real = Wms::EvidenceService.method(:approve)
    calls = 0
    twice_busy = lambda do |*args, **kw|
      calls += 1
      raise ActiveRecord::StatementTimeout, "busy" if calls <= 2

      real.call(*args, **kw)
    end
    Wms::EvidenceService.stub(:approve, twice_busy) { approve_req(id, as: "bob") }
    assert_response :ok
    assert_equal 3, calls
    assert_equal 1, audit_rows("APPROVAL_COMMITTED").size

    other = new_evidence("BUSY-2")
    calls = 0
    always = ->(*, **) { calls += 1; raise ActiveRecord::StatementTimeout, "busy" }
    snapshot = [business_state, audit_snapshot]
    Wms::EvidenceService.stub(:approve, always) { approve_req(other, as: "bob") }
    assert_error 503, "BUSY"
    assert_equal 3, calls
    assert_equal snapshot, [business_state, audit_snapshot]

    calls = 0
    refused = ->(*, **) { calls += 1; raise BusinessEngine::Error, "EVIDENCE_STATE" }
    Wms::EvidenceService.stub(:approve, refused) { approve_req(other, as: "bob") }
    assert_error 409, "EVIDENCE_STATE"
    assert_equal 1, calls, "a business refusal is not retried"
  end

  # ---- exposure -------------------------------------------------------------------------------------------

  test "IN03-32 no token, identity, SQL or exception text in any error body or in the log" do
    log = StringIO.new
    saved = Rails.logger
    Rails.logger = Logger.new(log)
    token = token_for("alice")
    id = new_evidence("LOG-1")
    register_req(sc_body(hold!, "LOG-2"), as: "hal")
    own = new_evidence("LOG-3", as: "fox")
    approve_req(own, as: "fox") # self approval
    approve_req(999_999, as: "eve")
    cancel_req(id, as: "gus")
    Wms::Audit.stub(:write!, ->(**) { raise ActiveRecord::StatementInvalid, "secret-sql-text" }) { approve_req(id, as: "bob") }
    assert_error 500, "DB_ERROR"
    text = log.string
    [token, AuthSupport::ISSUER, "secret-sql-text", @auth_secret].each { |secret| refute_includes text, secret }
    register_req(sc_body(hold!, "LOG-1", 1), as: "ann") # a conflict answer never carries another user's data
    assert_error 409, "EVIDENCE_SOURCE_CONFLICT"
  ensure
    Rails.logger = saved
  end

  # ---- L1 / L2 / PR 18 review additions -------------------------------------------------------------------

  test "IN03-36 without a role on X: open hold, released hold, evidence and missing ids all answer the same 404" do
    hold = hold!
    id = new_evidence("L1-1")
    register_req(sc_body(hold, "L1-X"), as: "gus")
    reference = [response.status, response.body]
    assert_equal 404, reference.first
    approve_req(id, as: "gus")
    assert_equal reference, [response.status, response.body]
    cancel_req(id, as: "gus")
    assert_equal reference, [response.status, response.body]
    release!(hold)
    register_req(sc_body(hold, "L1-R"), as: "gus") # released hold
    assert_equal reference, [response.status, response.body]
    assert_equal 4, denied_rows.size # open hold, approve, cancel, released hold: one DENIED row each
    [-> { register_req(sc_body(hold + 5000, "L1-N"), as: "gus") }, -> { register_req(ms_body(5000, "L1-N"), as: "gus") },
     -> { approve_req(999_999, as: "gus") }, -> { cancel_req(999_999, as: "gus") }].each do |call|
      call.call
      assert_equal reference, [response.status, response.body]
    end
    assert_equal 4, denied_rows.size, "a missing target is not a refusal: no DENIED row"
    approve_req(id, as: "hal") # another role of the same pair sees the real reason of an existing target
    assert_error 403, "DENIED"
    register_req(sc_body(hold, "L1-H"), as: "hal")
    assert_error 403, "DENIED"
  end

  test "IN03-36 an active outbound check of X is hidden the same way" do
    check = missing_fixture!
    register_req(ms_body(check, "L1-C"), as: "gus")
    assert_error 404, "NOT_FOUND"
    assert_equal [["NO_GRANT", 1, 1]], denied_rows.map { |r| r.values_at(:reason_code, :warehouse_id, :owner_id) }
    register_req(ms_body(check, "L1-C"), as: "hal")
    assert_error 403, "DENIED"
    register_req(ms_body(check + 1000, "L1-C"), as: "gus")
    assert_error 404, "NOT_FOUND"
    assert_equal 2, denied_rows.size
  end

  test "IN03-41 a revoked or disabled approver cannot replay the approval" do
    id = new_evidence("RP-1")
    approve_req(id, as: "vic")
    assert_response :ok
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("vic", "SUPERVISOR"))
    state = [evidence(id), business_state]
    approve_req(id, as: "vic")
    assert_error 403, "DENIED"
    assert_equal 1, denied_rows.size
    assert_equal state, [evidence(id), business_state]
    Wms::UserAdmin.disable!(@admin, user_id: @users["vic"])
    approve_req(id, as: "vic")
    assert_error 403, "FORBIDDEN"
    assert_equal state, [evidence(id), business_state]
    assert_equal @users["vic"], evidence(id)["approved_by"]
  end

  test "IN03-42 an unknown register target answers 404 without calling the service" do
    hold!
    snapshot = [business_state, audit_snapshot]
    calls = 0
    spy = ->(*, **) { calls += 1 }
    Wms::EvidenceService.stub(:register, spy) do
      %w[eve gus alice].each do |name|
        register_req(sc_body(9_999, "UNK-1"), as: name)
        assert_error 404, "NOT_FOUND"
        register_req(ms_body(9_999, "UNK-2"), as: name)
        assert_error 404, "NOT_FOUND"
      end
    end
    assert_equal 0, calls
    assert_equal snapshot, [business_state, audit_snapshot]
    assert_equal ["NOT_FOUND"] * 6, rejection_codes
  end

  test "IN03-43 a released hold: outsider 404, other role 403, the pair's COUNTER 422" do
    hold = hold!
    release!(hold)
    business = business_state
    register_req(sc_body(hold, "REL-1"), as: "gus")
    assert_error 404, "NOT_FOUND"
    assert_equal 1, denied_rows.size
    register_req(sc_body(hold, "REL-2"), as: "hal")
    assert_error 403, "DENIED"
    assert_equal 2, denied_rows.size
    @events.clear
    register_req(sc_body(hold, "REL-3"), as: "alice")
    assert_error 422, "NOT_OPEN_SHORTAGE"
    assert_equal 2, denied_rows.size
    assert_equal ["NOT_OPEN_SHORTAGE"], rejection_codes
    assert_equal business, business_state
  end
end
