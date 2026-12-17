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

  test "F15 another key on the same source gives one 409 SOURCE_CONFLICT whether the content was the same or changed" do
    assert_response_after = lambda { |body| post_as("alice", body); [response.status, response.body, error_code] }
    post_as("alice", two_line_body("K1", source_id: "SRC-1"))
    assert_response :success
    before = business_counts

    same = assert_response_after.call(two_line_body("K2", source_id: "SRC-1"))                       # same content
    changed_last = assert_response_after.call(two_line_body("K3", source_id: "SRC-1", second_qty: 6)) # only a later line differs
    first_changed = assert_response_after.call(receipt_body("K4", [@bases[0].merge(confirmed_qty: 6), @bases[1].merge(confirmed_qty: 5)], source_id: "SRC-1"))

    [same, changed_last, first_changed].each { |r| assert_equal [409, "SOURCE_CONFLICT"], [r[0], r[2]] }
    assert_equal 1, [same[1], changed_last[1], first_changed[1]].uniq.size, "the three bodies must be identical"
    assert_equal({ "error" => { "code" => "SOURCE_CONFLICT" } }, JSON.parse(same[1]))
    post_as("bob", two_line_body("K5", source_id: "SRC-1")) # another executor with a grant gets the same single answer
    assert_equal [409, "SOURCE_CONFLICT"], [response.status, error_code]
    assert_equal before, business_counts
    # internal diagnostics keep the difference
    assert_equal %w[DUPLICATE_EVENT EVENT_CONFLICT EVENT_CONFLICT DUPLICATE_EVENT], @events["wms.business_rejection"].map { |e| e[:code] }
    assert_equal [], audit_rows("DENIED")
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

  test "F17 same request key: stored result for the originator, REQUEST_CONFLICT if changed, 403 for anyone else or without a grant" do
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

    # the originator after losing the permission
    Wms::UserAdmin.revoke!(@admin, grant_id: grant_id_of("alice", "RECEIVER"))
    post_as("alice", body)
    assert_equal [403, "DENIED"], [response.status, error_code]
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
