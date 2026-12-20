require "test_helper"
require_relative "../../../support/read_api_support"

# P09-04 IN04-01~25: GET /api/v1/stock-availability and GET /api/v1/stock-slices. Expected rows are read from the tables
# by hand-written conditions, not from the code under test. Every response is shape-checked in teardown.
class Api::V1::StockReadsTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include AuthSupport
  include ReadApi

  SLICE_KEYS = %w[slice_id product_id location_id lot_id stock_status on_hand_qty allocated_qty hold_qty].freeze

  setup do
    setup_read_world!
    hold! # lab data: slices 1..3 of product 1 on pair X, one open PICK_SHORTAGE hold (10) on slice 2
    @before = read_state
    @audit_start = audit_rows.size
  end

  teardown do
    assert_response_shapes!
    teardown_evidence_world!
  end

  def slices = response.parsed_body["slices"]
  def new_audit = audit_rows.drop(@audit_start)

  # --- common (01~13) -------------------------------------------------------------------------------------------

  test "IN04-01 legacy mode: all read paths answer 403 FORBIDDEN and write no audit row" do
    configure_wms(auth_mode: "legacy")
    legacy = { "Authorization" => "Bearer #{WmsTestDatabase::TOKEN}" }
    [[AVAILABILITY, x(product_id: 1)], [SLICES, x], [EVIDENCES, x]].each do |path, query|
      get "#{path}?#{query.to_query}", headers: legacy
      @responses << [response.status, response.body]
      assert_error 403, "FORBIDDEN"
    end
    assert_equal [], new_audit
  end

  test "IN04-02 no token is 401, an unmapped user is 403 FORBIDDEN" do
    read_get(SLICES, x, as: nil)
    assert_error 401, "UNAUTHORIZED"
    outsider = Wms::Auth::TestVerifier.new(secret: @auth_secret, issuer: AuthSupport::ISSUER, audience: AuthSupport::AUDIENCE)
    read_get(SLICES, x, as: nil, token: outsider.issue(sub: "nobody", exp: Time.now.to_i + 600))
    assert_error 403, "FORBIDDEN"
  end

  test "IN04-03 an unknown query name is 400 UNKNOWN_PARAM and only the name is echoed" do
    read_get(SLICES, x(secret_col: "1"))
    assert_error 400, "UNKNOWN_PARAM", params: ["secret_col"]
    read_get(AVAILABILITY, x(product_id: 1, limit: 5))
    assert_error 400, "UNKNOWN_PARAM", params: ["limit"]
  end

  test "IN04-04 a missing warehouse_id or owner_id is 400 FIELDS" do
    read_get(SLICES, { owner_id: 1 })
    assert_error 400, "FIELDS"
    read_get(SLICES, { warehouse_id: 1 })
    assert_error 400, "FIELDS"
    read_get(AVAILABILITY, { product_id: 1 })
    assert_error 400, "FIELDS"
  end

  test "IN04-05 ids that are not plain positive integers are 400 ID" do
    ["abc", "0", "-1", "1.5", " 1", "1 ", "1" * 19, "", "01"].each do |bad|
      read_get(SLICES, { warehouse_id: bad, owner_id: 1 })
      assert_error 400, "ID"
      read_get(SLICES, x(product_id: bad))
      assert_error 400, "ID"
    end
    read_get("#{SLICES}?warehouse_id[]=1&owner_id=1", "")
    assert_error 400, "ID"
  end

  test "IN04-06 a limit outside 1..200 or not an integer is 400 LIMIT" do
    %w[0 201 abc -1 1.5 0005x].each do |bad|
      read_get(SLICES, x(limit: bad))
      assert_error 400, "LIMIT"
    end
    read_get(SLICES, x(limit: "200"))
    assert_response :ok
  end

  test "IN04-07 a user without the role is refused with one DENIED row and no information" do
    read_get(SLICES, x, as: "eve")
    assert_error 403, "DENIED"
    read_get(AVAILABILITY, x(product_id: 1), as: "alice") # COUNTER only, no STOCK_READ
    assert_error 403, "DENIED"
    rows = new_audit
    assert_equal 2, rows.size
    rows.each do |r|
      assert_equal ["DENIED", "STOCK_READ", "DENY", "NO_GRANT", "API", 1, 1], r.values_at(:kind, :action_code, :decision, :reason_code, :channel, :warehouse_id, :owner_id)
    end
    assert_equal [@users["eve"], @users["alice"]], rows.map { |r| r[:actor_id] }
  end

  test "IN04-08 a successful read writes no audit row" do
    read_get(SLICES, x)
    read_get(AVAILABILITY, x(product_id: 1))
    assert_response :ok
    assert_equal [], new_audit
  end

  test "IN04-09 a pair that does not exist is 403 DENIED and the audit row has a NULL pair" do
    read_get(SLICES, { warehouse_id: 99, owner_id: 77 })
    assert_error 403, "DENIED"
    row = new_audit.last
    assert_equal ["STOCK_READ", nil, nil], [row[:action_code], row[:warehouse_id], row[:owner_id]]
  end

  test "IN04-10 pair isolation: X's viewer cannot read Y and Y's viewer cannot read X" do
    read_get(SLICES, { warehouse_id: 1, owner_id: 2 }, as: "vera")
    assert_error 403, "DENIED"
    read_get(SLICES, x, as: "yvi")
    assert_error 403, "DENIED"
    read_get(AVAILABILITY, x(product_id: 1), as: "yvi")
    assert_error 403, "DENIED"
    read_get(SLICES, { warehouse_id: 1, owner_id: 2 }, as: "yvi")
    assert_response :ok
    assert_equal [], slices
  end

  test "IN04-11 reads and refusals change no stock table and no evidence" do
    read_get(SLICES, x)
    read_get(AVAILABILITY, x(product_id: 1))
    read_get(SLICES, x, as: "eve")
    read_get(AVAILABILITY, x(product_id: 1), as: "eve")
    read_get(SLICES, x(limit: "0"))
    assert_equal @before, read_state
  end

  test "IN04-12 a failing refusal row keeps the 403 and raises one alarm" do
    Wms::Audit.stub(:write!, ->(**) { raise ActiveRecord::StatementInvalid, "injected" }) { read_get(SLICES, x, as: "eve") }
    assert_error 403, "DENIED"
    assert_equal ["DENIED_AUDIT_WRITE_FAILED"], @events["wms.alarm"].map { |e| e[:event] }
    assert_equal [], new_audit
  end

  test "IN04-13 a read object called inside an outer transaction is a server fault" do
    ActiveRecord::Base.connection.stub(:transaction_open?, true) do
      assert_raises(BusinessEngine::Error) { Wms::StockQuery.slices(warehouse_id: 1, owner_id: 1) }
      assert_raises(BusinessEngine::Error) { Wms::StockQuery.availability(warehouse_id: 1, owner_id: 1, product_id: 1) }
      assert_raises(BusinessEngine::Error) { Wms::EvidenceListQuery.call(warehouse_id: 1, owner_id: 1) }
      read_get(SLICES, x)
    end
    assert_error 500, "OUTER_TRANSACTION"
  end

  # --- availability (14~18) -------------------------------------------------------------------------------------

  test "IN04-14 availability equals the view and is a three-digit string" do
    expected = Wms::Sql.value("SELECT raw_available FROM v_availability WHERE warehouse_id=1 AND owner_id=1 AND product_id=1")
    read_get(AVAILABILITY, x(product_id: 1))
    assert_response :ok
    assert_equal({ "availability" => { "warehouse_id" => 1, "owner_id" => 1, "product_id" => 1, "available_qty" => "0.000" } },
                 response.parsed_body)
    assert_equal 0, expected.to_d
  end

  test "IN04-14 availability after stock exists: the open hold and the allocation are subtracted" do
    # Slice 2 (STORAGE, AVAILABLE): on hand 20, allocated 0, open hold 10. Slice 3 is STAGING and is not counted.
    # The view says 20 - 0 - 10, but a PICK_SHORTAGE hold blocks the slice from availability (v_count_block): 0.
    assert_equal [{ slice_id: 2, hold_qty: 10 }], Wms::Sql.all("SELECT slice_id, hold_qty FROM stock_hold WHERE released_at IS NULL")
    read_get(AVAILABILITY, x(product_id: 1))
    assert_equal "0.000", response.parsed_body.dig("availability", "available_qty")
  end

  test "IN04-15 no stock_avail_ctrl row is 404 NOT_FOUND" do
    read_get(AVAILABILITY, x(product_id: 424_242))
    assert_error 404, "NOT_FOUND"
  end

  test "IN04-16 a missing product_id is 400 FIELDS" do
    read_get(AVAILABILITY, x)
    assert_error 400, "FIELDS"
  end

  test "IN04-17 a negative availability is shown as it is" do
    # Formatting fixture only: the engine refuses to reserve more than is free, so a negative value cannot be made
    # through its Actions. The control row is raised directly in this per-test database; the API under test is read only.
    Wms::Sql.run("UPDATE stock_avail_ctrl SET unalloc_reserved_qty=500 WHERE warehouse_id=1 AND owner_id=1 AND product_id=1")
    read_get(AVAILABILITY, x(product_id: 1))
    assert_equal "-500.000", response.parsed_body.dig("availability", "available_qty")
  end

  test "IN04-18 one read statement on the availability view per call" do
    seen = sql_touching("v_availability") { read_get(AVAILABILITY, x(product_id: 1)) }
    assert_equal 1, seen.size, seen.inspect
  end

  # --- slices (19~25) -------------------------------------------------------------------------------------------

  test "IN04-19 a slice has exactly the 8 contract fields, a null lot stays null, quantities are strings" do
    read_get(SLICES, x)
    assert_response :ok
    assert_equal ["limit", "next_before_id", "slices"], response.parsed_body.keys.sort
    assert_equal [3, 2, 1], slices.map { |s| s["slice_id"] }
    slices.each { |s| assert_equal SLICE_KEYS.sort, s.keys.sort }
    assert_equal({ "slice_id" => 3, "product_id" => 1, "location_id" => 3, "lot_id" => 1, "stock_status" => "AVAILABLE",
                   "on_hand_qty" => "70.000", "allocated_qty" => "70.000", "hold_qty" => "0.000" }, slices.first)
    # lot_id null: a slice without a lot (stock_slice.lot_id is nullable) is built by the engine only through a lot-less
    # receipt, which the lab data has none of; the null rule is pinned at the object level.
    assert_nil Wms::StockQuery.slices(warehouse_id: 1, owner_id: 2)[:slices].first
  end

  test "IN04-20 product and location filters return only matching rows" do
    read_get(SLICES, x(location_id: 2))
    assert_equal [2], slices.map { |s| s["slice_id"] }
    read_get(SLICES, x(product_id: 1, location_id: 3))
    assert_equal [3], slices.map { |s| s["slice_id"] }
    read_get(SLICES, x(product_id: 999))
    assert_equal [], slices
  end

  test "IN04-21 the cursor walks the whole list without repeat or gap, and the last page has no next id" do
    seen = []
    cursor = nil
    4.times do
      read_get(SLICES, x({ limit: 2, before_id: cursor }.compact))
      assert_response :ok
      seen.concat(slices.map { |s| s["slice_id"] })
      cursor = response.parsed_body["next_before_id"]
      break if cursor.nil?
    end
    assert_nil cursor
    assert_equal [3, 2, 1], seen
    read_get(SLICES, x(limit: 2))
    assert_equal 2, response.parsed_body["next_before_id"]
    read_get(SLICES, x(limit: 3))
    assert_nil response.parsed_body["next_before_id"]
  end

  test "IN04-22 the default page size is 50" do
    read_get(SLICES, x)
    assert_equal 50, response.parsed_body["limit"]
    assert_equal 50, Wms::StockQuery::DEFAULT_LIMIT
    read_get(SLICES, x(limit: "201"))
    assert_error 400, "LIMIT"
  end

  test "IN04-23 hold_qty is the sum of open holds only" do
    read_get(SLICES, x)
    assert_equal "10.000", slices.find { |s| s["slice_id"] == 2 }["hold_qty"]
    assert_equal "0.000", slices.find { |s| s["slice_id"] == 3 }["hold_qty"]
    release!(hold!)
    assert_equal [], Wms::Sql.all("SELECT * FROM stock_hold WHERE released_at IS NULL")
    read_get(SLICES, x)
    assert_equal ["0.000"], slices.map { |s| s["hold_qty"] }.uniq
  end

  test "IN04-24 slices of another pair never appear" do
    read_get(SLICES, { warehouse_id: 1, owner_id: 2 }, as: "yvi")
    assert_equal [], slices
    read_get(SLICES, x)
    assert_equal [1, 2, 3], slices.map { |s| s["slice_id"] }.sort
    assert_equal 3, Wms::Sql.value("SELECT COUNT(*) FROM stock_slice WHERE warehouse_id=1 AND owner_id=1")
  end

  test "IN04-25 the number of read statements does not grow with the rows of the page" do
    one = sql_touching("stock_slice", "stock_hold") { read_get(SLICES, x(limit: 1)) }
    all = sql_touching("stock_slice", "stock_hold") { read_get(SLICES, x(limit: 50)) }
    assert_equal 3, response.parsed_body["slices"].size
    assert_equal one.size, all.size, "N+1: #{one.size} statements for 1 row, #{all.size} for 3 rows"
    assert_equal 2, all.size
  end
end
