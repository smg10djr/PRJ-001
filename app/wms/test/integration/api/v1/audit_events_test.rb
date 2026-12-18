require "test_helper"
require_relative "../../../support/evidence_api_support"

# P09-03 IN03: GET /api/v1/audit-events. Expected rows are read from the audit table by hand-written conditions
# (pair, kind, evidence id), not from the code under test.
class Api::V1::AuditEventsTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include EvidenceApi

  FIELDS = %w[audit_id occurred_at kind action_code decision reason_code actor_id checked_user_id warehouse_id owner_id
              grant_id evidence_id command_id doc_request_id policy_version channel].freeze

  setup do
    setup_evidence_world!
    @a = new_evidence("AU-1")                                   # REGISTERED
    approve_req(@a, as: "bob")                                  # APPROVAL_COMMITTED
    @b = new_evidence("AU-2")
    cancel_req(@b, as: "carl", reason: "COUNT_ERROR")           # REGISTERED, CANCELLED
    approve_req(@a, as: "hal")                                  # DENIED (NO_GRANT) on pair X
  end

  teardown do
    assert_response_shapes!
    teardown_evidence_world!
  end

  def x_rows = audit_rows.select { |r| r[:warehouse_id] == 1 && r[:owner_id] == 1 }.reverse
  def events = response.parsed_body["events"]
  def x_query(extra = {}) = { warehouse_id: 1, owner_id: 1 }.merge(extra)

  test "IN03-04 the auditor reads the pair's rows newest first with exactly the 16 allowed fields" do
    audit_get(x_query(limit: 200))
    assert_response :ok
    assert_equal %w[events limit next_before_id], response.parsed_body.keys
    assert_equal x_rows.map { |r| r[:audit_id] }, events.map { |e| e["audit_id"] }
    assert_equal [[1, 1]], events.map { |e| e.values_at("warehouse_id", "owner_id") }.uniq
    assert_equal [FIELDS], events.map { |e| e.keys.sort_by { |k| FIELDS.index(k) } }.uniq
    assert_equal 200, response.parsed_body["limit"]
    assert_nil response.parsed_body["next_before_id"]
    kinds = events.map { |e| e["kind"] }
    %w[REGISTERED APPROVAL_COMMITTED CANCELLED DENIED GRANTED].each { |kind| assert_includes kinds, kind }
    approval = events.find { |e| e["kind"] == "APPROVAL_COMMITTED" }
    assert_equal [@a, @users["bob"], @users["bob"], grant_id_of("bob", "SUPERVISOR"), "EVIDENCE_APPROVE", "ALLOW", "OK", "API", Wms::Roles::POLICY_VERSION],
                 approval.values_at("evidence_id", "actor_id", "checked_user_id", "grant_id", "action_code", "decision", "reason_code", "channel", "policy_version")
    assert_match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z\z/, approval["occurred_at"])
    stored = audit_rows("APPROVAL_COMMITTED").first[:occurred_at]
    assert_equal Time.at(stored / 1000, stored % 1000, :millisecond).utc.strftime("%Y-%m-%dT%H:%M:%S.%LZ"), approval["occurred_at"]

    audit_get(x_query) # default limit
    assert_equal 50, response.parsed_body["limit"]
    assert_equal [x_rows.size, 50].min, events.size
    if x_rows.size > 50
      assert_equal x_rows[49][:audit_id], response.parsed_body["next_before_id"]
    else
      assert_nil response.parsed_body["next_before_id"]
    end
  end

  test "IN03-05 filters combine with AND and paging neither repeats nor skips" do
    audit_get(x_query(kind: "REGISTERED", limit: 200))
    assert_equal audit_rows("REGISTERED").map { |r| r[:audit_id] }.reverse, events.map { |e| e["audit_id"] }
    audit_get(x_query(evidence_id: @a, limit: 200))
    assert_equal x_rows.select { |r| r[:evidence_id] == @a }.map { |r| r[:audit_id] }, events.map { |e| e["audit_id"] }
    assert_equal %w[DENIED APPROVAL_COMMITTED REGISTERED], events.map { |e| e["kind"] }
    audit_get(x_query(evidence_id: @a, kind: "DENIED"))
    assert_equal [["DENIED", @a, "NO_GRANT"]], events.map { |e| e.values_at("kind", "evidence_id", "reason_code") }
    audit_get(x_query(evidence_id: @b, kind: "DENIED"))
    assert_equal [], events

    first, last = audit_rows("REGISTERED").map { |r| r[:occurred_at] }.minmax
    iso = ->(ms) { Time.at(ms / 1000, ms % 1000, :millisecond).utc.strftime("%Y-%m-%dT%H:%M:%S.%LZ") }
    audit_get(x_query(kind: "REGISTERED", from: iso.call(first), to: iso.call(last + 1)))
    assert_equal 2, events.size # from is inclusive
    audit_get(x_query(kind: "REGISTERED", from: iso.call(first + 1), to: iso.call(last + 1)))
    assert_equal(first == last ? 0 : 1, events.size)
    audit_get(x_query(kind: "REGISTERED", from: iso.call(last), to: iso.call(last + 1)))
    assert_equal [audit_rows("REGISTERED").last[:audit_id]], events.map { |e| e["audit_id"] }
    audit_get(x_query(kind: "REGISTERED", from: "2020-01-01T00:00:00Z")) # only one end: the other is 31 days away
    assert_equal [], events
    audit_get(x_query(kind: "REGISTERED", to: iso.call(last + 1)))
    assert_equal 2, events.size

    pages = []
    cursor = nil
    loop do
      audit_get(x_query({ limit: 2 }.merge(cursor ? { before_id: cursor } : {})))
      assert_response :ok
      pages.concat(events.map { |e| e["audit_id"] })
      cursor = response.parsed_body["next_before_id"]
      assert_operator events.size, :<=, 2
      break if cursor.nil?
    end
    assert_equal x_rows.map { |r| r[:audit_id] }, pages
    assert_equal pages.uniq, pages
  end

  test "IN03-12 malformed queries are refused before any read, with no audit row" do
    base = x_query
    rows = audit_rows.size
    [
      [{}, "FIELDS"], [{ warehouse_id: 1 }, "FIELDS"], [{ owner_id: 1 }, "FIELDS"],
      [{ warehouse_id: "x", owner_id: 1 }, "ID"], [{ warehouse_id: 1, owner_id: "1.5" }, "ID"], [{ warehouse_id: 0, owner_id: 1 }, "ID"],
      [{ warehouse_id: "01", owner_id: 1 }, "ID"], [{ warehouse_id: 1, owner_id: "1" * 19 }, "ID"], [{ warehouse_id: "", owner_id: 1 }, "ID"],
      [base.merge(evidence_id: "abc"), "ID"], [base.merge(before_id: "-1"), "ID"],
      [base.merge(kind: "NOPE"), "KIND"], [base.merge(kind: ""), "KIND"],
      [base.merge(limit: 0), "LIMIT"], [base.merge(limit: 201), "LIMIT"], [base.merge(limit: "x"), "LIMIT"], [base.merge(limit: -1), "LIMIT"],
      [base.merge(from: "2026-12-18", to: "2026-12-19T00:00:00Z"), "DATE"], [base.merge(from: "2026-12-18T00:00:00+09:00", to: "2026-12-19T00:00:00Z"), "DATE"],
      [base.merge(from: "2026-13-18T00:00:00Z", to: "2026-12-19T00:00:00Z"), "DATE"], [base.merge(from: "2026-12-18T00:00:00Z", to: "soon"), "DATE"],
      [base.merge(from: "2026-12-19T00:00:00Z", to: "2026-12-19T00:00:00Z"), "RANGE"], [base.merge(from: "2026-12-20T00:00:00Z", to: "2026-12-19T00:00:00Z"), "RANGE"],
      [base.merge(from: "2026-11-01T00:00:00Z", to: "2026-12-02T00:00:01Z"), "RANGE"]
    ].each do |query, code|
      audit_get(query)
      assert_error 400, code
    end
    audit_get(base.merge(from: "2026-11-01T00:00:00Z", to: "2026-12-02T00:00:00Z")) # exactly 31 days is allowed
    assert_response :ok
    audit_get(base.merge(surprise: 1, other: 2))
    assert_error 400, "UNKNOWN_PARAM", params: %w[other surprise] # to_query sorts the names
    audit_get("warehouse_id=1&owner_id=1&kind[]=DENIED")
    assert_error 400, "KIND"
    assert_equal rows, audit_rows.size
  end

  test "IN03-18 and IN03-34 without AUDIT_READ on the pair: the same 403 for every case, one DENIED row each" do
    reference = nil
    [["eve", x_query], ["alice", x_query], ["gus", x_query], ["dina", { warehouse_id: 1, owner_id: 2 }],
     ["dina", { warehouse_id: 99, owner_id: 99 }], ["hal", x_query]].each_with_index do |(name, query), i|
      rows = audit_rows.size
      audit_get(query, as: name)
      assert_error 403, "DENIED"
      reference ||= response.body
      assert_equal reference, response.body
      assert_equal rows + 1, audit_rows.size, "case #{i}"
    end
    recorded = denied_rows.last(6)
    assert_equal ["AUDIT_READ"] * 6, recorded.map { |r| r[:action_code] }
    assert_equal ["NO_GRANT"] * 6, recorded.map { |r| r[:reason_code] }
    assert_equal %w[eve alice gus dina dina hal].map { |n| @users[n] }, recorded.map { |r| r[:actor_id] }
    assert_equal [[1, 1], [1, 1], [1, 1], [1, 2], [nil, nil], [1, 1]], recorded.map { |r| r.values_at(:warehouse_id, :owner_id) }, "a pair that does not exist is recorded as NULL"
    assert_equal ["DENY"] * 6, recorded.map { |r| r[:decision] }
    assert_auth_clean
  end

  test "IN03-28 the refusal row of a refused read: a failing write keeps the 403 and raises one alarm" do
    rows = audit_rows.size
    Wms::Audit.stub(:write!, ->(**) { raise ActiveRecord::StatementInvalid, "injected" }) { audit_get(x_query, as: "eve") }
    assert_error 403, "DENIED"
    assert_equal ["DENIED_AUDIT_WRITE_FAILED"], @events["wms.alarm"].map { |e| e[:event] }
    assert_equal rows, audit_rows.size
  end

  test "IN03-29 a read inside an outer transaction is a server fault" do
    ActiveRecord::Base.connection.stub(:transaction_open?, true) { audit_get(x_query) }
    assert_error 500, "OUTER_TRANSACTION"
  end

  test "IN03-33 only allowed fields, no account rows, no row without a pair" do
    audit_get(x_query(limit: 200))
    assert_equal [], events.reject { |e| e["warehouse_id"] == 1 && e["owner_id"] == 1 }
    refute_includes events.map { |e| e["kind"] }, "BOOTSTRAP"
    refute_includes events.map { |e| e["kind"] }, "USER_CREATED"
    assert_equal true, audit_rows.any? { |r| r[:warehouse_id].nil? }, "the table does hold rows without a pair"
    assert_equal true, events.all? { |e| e.keys.sort == FIELDS.sort }
    %w[attempt_id agent_id issuer source_ref subject counted_qty].each { |name| refute_includes response.body, "\"#{name}\"" }
    refute_includes response.body, AuthSupport::ISSUER
    audit_get(x_query(limit: 200, kind: "DENIED"))
    assert_equal true, events.all? { |e| e["kind"] == "DENIED" }
  end

  test "IN03-34 an evidence id of another pair is an empty list, like an unknown id" do
    audit_get(x_query(evidence_id: 999_999))
    assert_response :ok
    assert_equal [], events
    audit_get({ warehouse_id: 1, owner_id: 2, evidence_id: @a }, as: "gus") # gus audits Y, the evidence belongs to X
    assert_response :ok
    assert_equal [], events
    unknown = response.body
    audit_get({ warehouse_id: 1, owner_id: 2, evidence_id: 999_999 }, as: "gus")
    assert_equal unknown, response.body
    audit_get({ warehouse_id: 1, owner_id: 2 }, as: "dina")
    assert_error 403, "DENIED"
  end

  test "IN03-35 the refused rows of X are not readable from Y" do
    assert_equal true, denied_rows.any? { |r| r[:warehouse_id] == 1 && r[:owner_id] == 1 }
    audit_get(x_query, as: "gus")
    assert_error 403, "DENIED"
    refute_includes response.body, "events"
    audit_get({ warehouse_id: 1, owner_id: 2, limit: 200 }, as: "gus")
    assert_response :ok
    assert_equal [], events.select { |e| e["owner_id"] != 2 }
    assert_equal [[1, 2]] * events.size, events.map { |e| e.values_at("warehouse_id", "owner_id") }
  end

  test "IN03-38 a successful read is not recorded" do
    before = audit_snapshot
    3.times { audit_get(x_query(limit: 200)) }
    assert_response :ok
    assert_equal before, audit_snapshot
  end

  test "IN03-45 account kinds without a pair are a 400, never an empty list" do
    rows = audit_rows.size
    %w[BOOTSTRAP USER_CREATED USER_DISABLED USER_ENABLED].each do |kind|
      audit_get(x_query(kind: kind))
      assert_error 400, "KIND"
    end
    assert_equal rows, audit_rows.size
    %w[REGISTERED APPROVAL_COMMITTED CANCELLED COMMAND_COMMITTED REPLAY_ALLOWED DENIED GRANTED REVOKED APPROVER_RECHECK].each do |kind|
      audit_get(x_query(kind: kind))
      assert_response :ok, kind
    end
  end
end
