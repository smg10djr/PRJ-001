require "test_helper"

# AUTH-04 F4 (D20, D21) on POST /api/v1/receipts. F15~F18.
#  F15 user mode: another key + same source -> one outward answer (409 SOURCE_CONFLICT) whatever the stored content was.
#  F16 legacy keeps DUPLICATE_EVENT and EVENT_CONFLICT.
#  F17 same request_key: the replay policy comes first (403 / stored result / 409 REQUEST_CONFLICT).
#  F18 a client-issued key (UUID v4 or an ERP style key) is reused after a lost response and runs once.
class Api::V1::ReceiptsF4Test < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport

  JSON_HEADERS = { "Content-Type" => "application/json" }.freeze

  setup do
    setup_auth!
    make_user("alice", "RECEIVER")
    make_user("bob", "RECEIVER")
    @events = Hash.new { |h, k| h[k] = [] }
    @sub = ActiveSupport::Notifications.subscribe("wms.business_rejection") { |n, _s, _f, _i, payload| @events[n] << payload }
  end

  teardown { ActiveSupport::Notifications.unsubscribe(@sub) }

  def post_as(name, body)
    post "/api/v1/receipts", params: JSON.generate(body), headers: JSON_HEADERS.merge("Authorization" => "Bearer #{token_for(name)}")
  end

  def post_legacy(body)
    configure_wms(auth_mode: "legacy")
    post "/api/v1/receipts", params: JSON.generate(body), headers: JSON_HEADERS.merge("Authorization" => "Bearer #{WmsTestDatabase::TOKEN}")
  end

  def error_code = response.parsed_body.dig("error", "code")

  def two_line_body(key, source_id: key, second_qty: 5, bases: (@bases ||= prepare_receipt_bases("x", [40, 40])))
    receipt_body(key, [bases[0].merge(confirmed_qty: 5), bases[1].merge(confirmed_qty: second_qty)], source_id: source_id)
  end

  SOURCE_CONFLICT_JSON = '{"error":{"code":"SOURCE_CONFLICT"}}'.freeze

  # The whole outward answer: status, parsed JSON and the exact text. An added line_no, params, message or id fails it.
  def assert_source_conflict(status, raw, label = nil)
    assert_equal 409, status, label
    assert_equal({ "error" => { "code" => "SOURCE_CONFLICT" } }, JSON.parse(raw), label)
    assert_equal SOURCE_CONFLICT_JSON, raw, label
  end

  def line(bases, index, qty) = bases[index].merge(confirmed_qty: qty)

  test "F15 user mode: single or multi line, same executor or another, same or changed body: one identical 409 SOURCE_CONFLICT" do
    shapes = {
      "single" => { source: "SRC-S", bases: prepare_receipt_bases("s", [40]), qtys: [5], changed: [6] },
      "multi" => { source: "SRC-M", bases: prepare_receipt_bases("m", [40, 40]), qtys: [5, 5], changed_last: [5, 6], changed_first: [6, 5] }
    }
    answers = []
    key = 0
    shapes.each do |shape, spec|
      lines = ->(qtys) { qtys.each_with_index.map { |q, i| line(spec[:bases], i, q) } }
      post_as("alice", receipt_body("ORIG-#{shape}", lines.call(spec[:qtys]), source_id: spec[:source]))
      assert_response :success
      before = business_counts
      bodies = { same: spec[:qtys], changed: spec[:changed] || spec[:changed_last] }
      bodies[:changed_first] = spec[:changed_first] if spec[:changed_first]
      %w[alice bob].each do |who|
        bodies.each do |kind, qtys|
          post_as(who, receipt_body("K#{key += 1}", lines.call(qtys), source_id: spec[:source]))
          assert_source_conflict(response.status, response.body, "#{shape}/#{who}/#{kind}")
          answers << [shape, who, kind, response.status, response.body]
        end
      end
      assert_equal before, business_counts, "#{shape}: a source conflict must not run the business"
    end
    assert_equal 1, answers.map { |a| a[3..4] }.uniq.size, "every answer must be byte-identical"
    assert_equal 2 * 2 + 2 * 3, answers.size # single: 2 users x 2 bodies, multi: 2 users x 3 bodies
    # internal diagnostics keep the difference
    internal = @events["wms.business_rejection"].map { |e| e[:code] }
    assert_equal answers.size, internal.size
    assert_equal %w[DUPLICATE_EVENT EVENT_CONFLICT], internal.uniq.sort
    assert_equal [], audit_rows("DENIED")
  end

  test "F15 the answer check itself fails on a line number, params, a message or another status" do
    ok = SOURCE_CONFLICT_JSON
    assert_source_conflict(409, ok)
    [JSON.generate(error: { code: "SOURCE_CONFLICT", line_no: 1 }), JSON.generate(error: { code: "SOURCE_CONFLICT", params: ["x"] }),
     JSON.generate(error: { code: "SOURCE_CONFLICT", message: "dup" }), JSON.generate(error: { code: "DUPLICATE_EVENT" }),
     JSON.generate(error: { code: "SOURCE_CONFLICT" }, extra: 1), '{"error": {"code":"SOURCE_CONFLICT"}}'].each do |raw|
      assert_raises(Minitest::Assertion, raw) { assert_source_conflict(409, raw) }
    end
    assert_raises(Minitest::Assertion) { assert_source_conflict(422, ok) }
  end

  test "F16 legacy mode keeps both codes and the mapper still separates them when asked for legacy" do
    legacy_ok = prepare_receipt_bases("y", [40, 40])
    post_legacy(two_line_body("L1", source_id: "SRC-L", bases: legacy_ok))
    assert_response :success
    post_legacy(two_line_body("L2", source_id: "SRC-L", bases: legacy_ok))
    assert_equal [409, "DUPLICATE_EVENT"], [response.status, error_code]
    post_legacy(two_line_body("L3", source_id: "SRC-L", second_qty: 6, bases: legacy_ok))
    assert_equal [409, "EVENT_CONFLICT"], [response.status, error_code]
    assert_equal "DUPLICATE_EVENT", Wms::ErrorMapper.call(BusinessEngine::Error.new("DUPLICATE_EVENT"), mode: "legacy").code
    assert_equal "EVENT_CONFLICT", Wms::ErrorMapper.call(BusinessEngine::Error.new("EVENT_CONFLICT"), mode: "legacy").code
    assert_equal "SOURCE_CONFLICT", Wms::ErrorMapper.call(BusinessEngine::Error.new("EVENT_CONFLICT"), mode: "user").code
  end

  test "F17 same request key: stored result for the originator, REQUEST_CONFLICT if changed, 403 for anyone else, 404 without any role" do
    body = two_line_body("RK1")
    post_as("alice", body)
    assert_response :success
    stored = response.parsed_body
    commands = business_counts

    post_as("alice", body) # the originator, same body
    assert_equal [200, stored], [response.status, response.parsed_body]
    post_as("alice", two_line_body("RK1", second_qty: 6)) # the originator, changed body
    assert_equal [409, "REQUEST_CONFLICT"], [response.status, error_code]

    post_as("bob", body) # someone else, same body
    assert_equal [403, "DENIED"], [response.status, error_code]
    post_as("bob", two_line_body("RK1", second_qty: 6)) # someone else, changed body: no hint that it differs
    assert_equal [403, "DENIED"], [response.status, error_code]
    assert_equal %w[NOT_OWNER NOT_OWNER], audit_rows("DENIED").map { |r| r[:reason_code] }

    # a command that has no origin evidence (made before user mode)
    legacy_body = two_line_body("RK2", source_id: "RK2", bases: prepare_receipt_bases("z", [40, 40]))
    BusinessEngine::Executor.call("RECEIPT_CONFIRM", legacy_body, authorize: allow_all, business_day: WmsTestDatabase::BUSINESS_DAY)
    post_as("alice", legacy_body)
    assert_equal [403, "DENIED"], [response.status, error_code]
    assert_equal "NOT_ORIGIN", audit_rows("DENIED").last[:reason_code]

    # the originator after losing the only role on the pair: the line is hidden like a missing one (OPEN-02), the audit row stays
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("alice", "RECEIVER"))
    post_as("alice", body)
    assert_equal [404, "NOT_FOUND"], [response.status, error_code]
    assert_equal "NO_GRANT", audit_rows("DENIED").last[:reason_code]
    assert_equal commands.first + 1, business_counts.first # only the legacy command was added by the test
    assert_equal 1, audit_rows("REPLAY_ALLOWED").size
    assert_auth_clean
  end

  test "F18 a UUID v4 key and an ERP style key sent again after a lost response run once and return the stored result" do
    uuid = SecureRandom.uuid
    assert_match(/\A\h{8}-\h{4}-4\h{3}-[89ab]\h{3}-\h{12}\z/, uuid)
    keys = [uuid, "ERP-2026-000123"]
    keys.each_with_index do |key, i|
      bases = prepare_receipt_bases("k#{i}", [40])
      body = receipt_body(key, [bases[0].merge(confirmed_qty: 5)], source_id: "SRC-#{key}")
      post_as("alice", body) # the response is "lost": the client keeps key, source_id and body
      assert_response :success
      lost = response.parsed_body
      before = business_counts
      post_as("alice", body)
      assert_equal [200, lost], [response.status, response.parsed_body]
      assert_equal before, business_counts, "the retry must not run the business again"
      assert_equal key, BusinessEngine::CommandReceipt.find_by(request_key: key)&.request_key # the server kept the client's key
    end
    assert_equal 2, audit_rows("COMMAND_COMMITTED").size
    assert_equal 2, audit_rows("REPLAY_ALLOWED").size
    # a known, non-UUID key is accepted: nothing in the server prefers or blocks a format
    post_as("alice", receipt_body("short", [prepare_receipt_bases("k9", [40])[0].merge(confirmed_qty: 5)]))
    assert_response :success
  end
end
