require "test_helper"
require_relative "../../../support/read_api_support"

# P09-04 IN04-26~32: GET /api/v1/count-evidences. Expected rows come from hand-written SQL on count_evidence and a
# hand-written milli-to-text rule, not from the code under test. IN04-33 is the existing IN03 suites passing unchanged.
class Api::V1::EvidenceListTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include ReadApi

  FIELDS = %w[evidence_id purpose_code status product_id lot_id location_id slice_id hold_id book_qty counted_qty
              approved_loss_qty counted_by counted_at approved_by approved_at consumed_at].freeze
  HIDDEN = %w[issuer source_ref ledger_mark approved_grant_id consumed_event_id outbound_line_id commitment_id check_id
              evidence_type book_milli counted_milli approved_loss_milli].freeze

  setup do
    setup_read_world!
    @pending = new_evidence("L-PEND")
    @approved = approved_evidence("L-APPR")
    @cancelled = new_evidence("L-CANC")
    cancel_req(@cancelled, as: "carl")
    assert_response :ok, response.body
    @consumed = release!(hold!) # registers, approves and consumes one more evidence through the engine Action
    @all_ids = [@pending, @approved, @cancelled, @consumed]
    @before = read_state
    @audit_start = audit_rows.size
  end

  teardown do
    assert_response_shapes!
    teardown_evidence_world!
  end

  def list(query = {}, as: "dina", **filters) = read_get(EVIDENCES, x(query.merge(filters)), as: as)
  def same(expected, actual) = expected.nil? ? assert_nil(actual) : assert_equal(expected, actual)
  def rows = response.parsed_body["evidences"]
  def ids = rows.map { |r| r["evidence_id"] }
  def db_ids(where) = Wms::Sql.all("SELECT evidence_id FROM count_evidence WHERE warehouse_id=1 AND owner_id=1#{where} ORDER BY evidence_id DESC").map { |r| r[:evidence_id] }
  def milli(m) = m.nil? ? nil : format("%d.%03d", m / 1000, m % 1000)
  def utc(ms) = ms.nil? ? nil : Time.at(ms / 1000, ms % 1000, :millisecond).utc.strftime("%Y-%m-%dT%H:%M:%S.%LZ")

  test "IN04-26 every status is listed, newest first" do
    list
    assert_response :ok
    assert_equal @all_ids.sort.reverse, ids
    assert_equal %w[CONSUMED CANCELLED APPROVED PENDING], rows.map { |r| r["status"] }
    assert_equal %w[limit next_before_id evidences].sort, response.parsed_body.keys.sort
    assert_equal 50, response.parsed_body["limit"]
  end

  test "IN04-27 status, purpose and product filters return only matching rows and combine with AND" do
    list(status: "PENDING")
    assert_equal [@pending], ids
    list(status: "CANCELLED")
    assert_equal [@cancelled], ids
    list(purpose_code: "SHORTAGE_COUNT")
    assert_equal db_ids(" AND purpose_code='SHORTAGE_COUNT'"), ids
    list(purpose_code: "MISSING")
    assert_equal db_ids(" AND purpose_code='MISSING'"), ids
    list(product_id: 1, status: "APPROVED")
    assert_equal [@approved], ids
    list(product_id: 2)
    assert_equal [], ids
    list(status: "PENDING", purpose_code: "MISSING")
    assert_equal [], ids
  end

  test "IN04-28 a status or purpose outside the lists is 400 and no read happens" do
    %w[pending BOGUS].each do |bad|
      list(status: bad)
      assert_error 400, "STATUS"
    end
    list(purpose_code: "shortage_count")
    assert_error 400, "PURPOSE"
    list(status: "")
    assert_error 400, "STATUS"
    assert_equal [], audit_rows.drop(@audit_start)
  end

  test "IN04-29 only the 16 allowed fields leave the server" do
    list(limit: 200)
    assert_response :ok
    rows.each do |row|
      assert_equal FIELDS.sort, row.keys.sort
      HIDDEN.each { |name| refute row.key?(name), name }
    end
    body = response.body
    %w[issuer source_ref ledger_mark CNT L-PEND L-APPR urn: SELECT].each { |word| refute_includes body, word, word }
  end

  test "IN04-30 quantities become three-digit strings from the stored milli units, missing ones stay null" do
    list
    rows.each do |row|
      db = Wms::Sql.one("SELECT * FROM count_evidence WHERE evidence_id=?", row["evidence_id"])
      same milli(db[:book_milli]), row["book_qty"]
      same milli(db[:counted_milli]), row["counted_qty"]
      same milli(db[:approved_loss_milli]), row["approved_loss_qty"]
      same utc(db[:counted_at]), row["counted_at"]
      same utc(db[:approved_at]), row["approved_at"]
      same utc(db[:consumed_at]), row["consumed_at"]
      [[:counted_by, "counted_by"], [:approved_by, "approved_by"], [:hold_id, "hold_id"], [:lot_id, "lot_id"]].each do |col, key|
        same db[col], row[key]
      end
    end
    pending = rows.find { |r| r["evidence_id"] == @pending }
    assert_equal "15.000", pending["counted_qty"]
    assert_nil pending["approved_at"]
    assert_nil pending["approved_by"]
    assert_nil pending["consumed_at"]
    assert_nil pending["approved_loss_qty"]
    consumed = rows.find { |r| r["evidence_id"] == @consumed }
    assert_equal "20.000", consumed["counted_qty"]
    refute_nil consumed["consumed_at"]
    assert_match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z\z/, consumed["consumed_at"])
  end

  test "IN04-31 the role table: COUNTER, SUPERVISOR, CANCELLER and AUDITOR read, VIEWER alone and others are refused" do
    %w[alice bob carl dina vic].each do |name|
      list({}, as: name)
      assert_response :ok, name
    end
    refused = %w[vera eve hal]
    refused.each do |name|
      list({}, as: name)
      assert_error 403, "DENIED"
    end
    rows = audit_rows.drop(@audit_start)
    assert_equal refused.size, rows.size
    rows.each do |r|
      assert_equal ["DENIED", "EVIDENCE_LIST", "DENY", "NO_GRANT", "API", 1, 1], r.values_at(:kind, :action_code, :decision, :reason_code, :channel, :warehouse_id, :owner_id)
    end
    assert_equal refused.map { |n| @users[n] }, rows.map { |r| r[:actor_id] }
  end

  test "IN04-32 paging neither repeats nor skips, and pair Y is separate from pair X" do
    seen = []
    cursor = nil
    5.times do
      list({ limit: 3, before_id: cursor }.compact)
      seen.concat(ids)
      cursor = response.parsed_body["next_before_id"]
      break if cursor.nil?
    end
    assert_nil cursor
    assert_equal @all_ids.sort.reverse, seen
    list(limit: 4)
    assert_nil response.parsed_body["next_before_id"]
    list(limit: 2)
    assert_equal @all_ids.sort.reverse[1], response.parsed_body["next_before_id"]

    read_get(EVIDENCES, { warehouse_id: 1, owner_id: 2 }, as: "gus") # Y: allowed, and empty
    assert_response :ok
    assert_equal [], rows
    read_get(EVIDENCES, x, as: "gus") # gus holds roles on Y only
    assert_error 403, "DENIED"
    read_get(EVIDENCES, { warehouse_id: 1, owner_id: 2 }, as: "alice")
    assert_error 403, "DENIED"
  end

  test "reads and refusals change no stock table and no evidence, and a successful read writes no audit row" do
    list
    list({ status: "APPROVED" }, as: "bob")
    assert_equal [], audit_rows.drop(@audit_start)
    list({}, as: "eve")
    list({ limit: "0" })
    assert_equal @before, read_state
    assert_equal 1, audit_rows.drop(@audit_start).size
  end

  test "a failing refusal row keeps the 403 and raises one alarm" do
    Wms::Audit.stub(:write!, ->(**) { raise ActiveRecord::StatementInvalid, "injected" }) { list({}, as: "eve") }
    assert_error 403, "DENIED"
    assert_equal ["DENIED_AUDIT_WRITE_FAILED"], @events["wms.alarm"].map { |e| e[:event] }
  end

  test "the list reads count_evidence with one statement per page" do
    seen = sql_touching("count_evidence") { list(limit: 50) }
    assert_equal 1, seen.size, seen.inspect
    assert_includes seen.first, "evidence_id DESC LIMIT"
  end
end

# The MISSING purpose needs a failed outbound check, which the shortage fixture of the class above cannot share (both
# drive the same lab data), so it has a world of its own.
class Api::V1::EvidenceListMissingTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include ReadApi

  setup do
    setup_read_world!
    @check = missing_fixture!
    register_req(ms_body(@check, "L-MISS", 0), as: "alice")
    assert_response :ok, response.body
    @missing = response.parsed_body.fetch("evidence_id")
  end

  teardown do
    assert_response_shapes!
    teardown_evidence_world!
  end

  test "IN04-27 the purpose filter separates MISSING from SHORTAGE_COUNT" do
    read_get(EVIDENCES, x(purpose_code: "MISSING"), as: "dina")
    assert_equal [@missing], response.parsed_body["evidences"].map { |r| r["evidence_id"] }
    row = response.parsed_body["evidences"].first
    assert_equal ["MISSING", "PENDING", nil], [row["purpose_code"], row["status"], row["hold_id"]]
    assert_equal Wms::Sql.value("SELECT book_milli FROM count_evidence WHERE evidence_id=?", @missing).then { |m| format("%d.%03d", m / 1000, m % 1000) }, row["book_qty"]
    assert_equal "0.000", row["counted_qty"]
    read_get(EVIDENCES, x(purpose_code: "SHORTAGE_COUNT"), as: "dina")
    assert_equal [], response.parsed_body["evidences"]
    read_get(EVIDENCES, x, as: "dina")
    assert_equal [@missing], response.parsed_body["evidences"].map { |r| r["evidence_id"] }
    assert_equal ["check_id", "approved_loss_milli"] - response.parsed_body["evidences"].first.keys, %w[check_id approved_loss_milli]
  end
end
