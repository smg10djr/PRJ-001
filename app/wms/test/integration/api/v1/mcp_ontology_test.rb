require "test_helper"
require_relative "../../../support/proposal_support"
require_relative "../../../support/outbound_chain"
require_relative "../../../support/auth_support"
require_relative "../../../support/ontology_checks"

# ONT-06: the ontology map and query of the MCP tools. The scope comes from the grants of the caller only.
class Api::V1::McpOntologyTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include OutboundChain
  include AuthSupport
  include ProposalSupport
  include OntologyChecks

  ROOT = "/api/v1/mcp".freeze
  DEMO = %w[demo-viewer demo-operator demo-manager].freeze

  setup do
    setup_proposals!
    add_masters!
    @mine = chain!("M", owner: 1, qty: 90)
    @theirs = chain!("T", owner: 2, qty: 40)
  end

  def ask(request, name: "demo-viewer", **extra)
    get "#{ROOT}/ontology-query", params: { query: request.is_a?(String) ? request : JSON.generate(request) }.merge(extra), headers: bearer(name)
    response.parsed_body
  end

  def exec(sql) = ActiveRecord::Base.connection.execute(sql)
  def hold(slice, qty, reason) = exec("INSERT INTO stock_hold(slice_id,hold_qty,hold_reason) VALUES (#{slice},#{qty},'#{reason}')")

  # A user of owner 2 only. The demo admin has no pair of owner 2, so the grant is written directly.
  def user_of(name, *owners)
    @users[name] = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: name)
    owners.each { |owner| exec("INSERT INTO scope_grant(user_id,warehouse_id,owner_id,role_code,granted_by,valid_from) VALUES (#{@users[name]},1,#{owner},'VIEWER',#{@admin},1)") }
    @tokens[name] = SecureRandom.urlsafe_base64(32)
    configure_wms(verifier: Wms::DemoTokenVerifier.new(@tokens.to_h { |n, token| [Digest::SHA256.hexdigest(token), n] }))
    name
  end

  STOCK = { find: "재고", totals: ["합계 현재고"] }.freeze
  ORDERS = { find: "출고주문", show: %w[주문번호 소유자.번호] }.freeze

  test "the scope is the grants of the caller: each user reads only their own owner, a user of both reads both" do
    orders = ->(name) { ask(ORDERS, name: name)["rows"].pluck("주문번호").sort }
    DEMO.each { |name| assert_equal ["OM"], orders.(name), name }
    assert_equal ["OT"], orders.(user_of("other", 2))
    assert_equal %w[OM OT], orders.(user_of("both", 1, 2))
    assert_equal 2, response.parsed_body["scope"].size
    assert_equal ["90.000"], ask(STOCK)["rows"].pluck("합계 현재고")
    assert_equal ["40.000"], ask(STOCK, name: "other")["rows"].pluck("합계 현재고")
  end

  test "no request can widen the scope" do
    other = Wms::Sql.value("SELECT name FROM party WHERE party_id=2")
    [[["소유자.번호", "같음", 2]], [["소유자.이름", "같음", other]], [{ "하나이상" => [["소유자.번호", "같음", 2], ["주문번호", "같음", "OT"]] }],
     [["주문번호", "같음", "x' OR 1=1 --"]]].each do |conditions|
      body = ask(ORDERS.merge(conditions: conditions))
      assert_equal [200, [], [Wms::Ontology::EMPTY]], [response.status, body["rows"], body["notes"]], conditions.inspect
    end
    { warehouse_id: 1, owner_id: 2, scope: "1:2" }.each do |key, value|
      ask(STOCK, key => value)
      assert_equal [400, "UNKNOWN_PARAM"], [response.status, error_code], key
      ask(STOCK.merge(key => value))
      assert_equal [400, "QUERY"], [response.status, error_code], key
    end
    assert_empty audits("DENIED")
  end

  test "a user without a pair is refused with one DENIED row, for the map too; a revoked grant counts at once" do
    name = user_of("late", 1)
    ask(STOCK, name: name)
    assert_response :ok
    exec("UPDATE scope_grant SET revoked_at=2, revoked_by=#{@admin} WHERE user_id=#{@users[name]}")
    ask(STOCK, name: name)
    assert_equal [403, "DENIED"], [response.status, error_code]
    get "#{ROOT}/ontology-map", headers: bearer(name)
    assert_equal [403, "DENIED"], [response.status, error_code]
    assert_equal [["STOCK_READ", @users[name], nil, nil]] * 2, audits("DENIED").map { |row| row.values_at(:action_code, :actor_id, :warehouse_id, :owner_id) }
  end

  test "only the MCP credential on this machine, only while the feature is on" do
    get "#{ROOT}/ontology-map"
    assert_response :unauthorized
    configure_wms(llm_propose: false)
    ask(STOCK)
    assert_response :not_found
  end

  test "the map matches the schema and has no table or column name; the numbers are those of the screens" do
    assert_ontology_matches_schema
    assert_ontology_agrees_with_screens
    get "#{ROOT}/ontology-map", headers: bearer("demo-viewer")
    text = response.parsed_body["map"]
    refute_match(/[a-z]+_[a-z]+/, text)
    assert_includes text, "꼭 필요한 조건: 상품.번호"
    refute_includes text, "피킹부족조사중"
  end

  test "availability needs a product, not inside an either-or" do
    show = { find: "가용재고", show: ["가용수량"] }
    [[], [["상품.이름", "포함", " 노 "]], [["상품.이름", "다름", "x"]], [["가용수량", "큼", 0]], [{ "하나이상" => [["상품.번호", "같음", 1], ["가용수량", "이상", 0]] }]].each do |conditions|
      assert_match(/상품\.번호/, ontology_refusal(show.merge(conditions: conditions)), conditions.inspect)
    end
    [["상품.번호", "같음", 1], ["상품.코드", "같음", "NB01"], ["상품.이름", "포함", "노트"]].each { |condition| assert_equal 1, ontology_rows(show.merge(conditions: [condition])).size }
  end

  # ONT-05 E05: the held quantity of a pick shortage was given as the quantity that cannot be used.
  test "holds of a pick shortage are never in the answer and a note says so" do
    hold(@mine[:slice], 3, "QUALITY")
    hold(@mine[:slice], 2, "PICK_SHORTAGE")
    body = ask({ find: "보류", conditions: ["보류중"], group_by: ["사유"], totals: ["합계 보류수량"] })
    assert_equal [["QUALITY", "3.000"]], body["rows"].map { |row| row.values_at("사유", "합계 보류수량") }
    assert_equal [Wms::Ontology.concepts.dig("보류", "알림")], body["notes"]
    assert_empty ask({ find: "보류", conditions: [%w[사유 같음 PICK_SHORTAGE]], show: ["보류수량"] })["rows"]
    # the shortage cases say it as well: an AI that asks for them does not see the note of the holds
    assert_equal [Wms::Ontology::EMPTY, Wms::Ontology.concepts.dig("부족", "알림")], ask({ find: "부족", totals: ["건수"], having: [["건수", "큼", 9]] })["notes"]
    # ONT-09: while it is counted the whole slice cannot be used, not only the held 2; a released hold does not count
    whole = { find: "재고", conditions: ["부족조사중"], totals: ["합계 현재고"] }
    slice = Wms::Sql.one("SELECT on_hand_qty FROM stock_slice WHERE slice_id=?", @mine[:slice])
    assert_equal [Wms::Qty.text(slice[:on_hand_qty])], ask(whole)["rows"].pluck("합계 현재고")
    hold(@theirs[:slice], 1, "PICK_SHORTAGE")
    assert_equal [Wms::Qty.text(slice[:on_hand_qty])], ask(whole)["rows"].pluck("합계 현재고"), "another owner"
    exec("UPDATE stock_hold SET released_at=CURRENT_TIMESTAMP WHERE slice_id=#{@mine[:slice]} AND hold_reason='PICK_SHORTAGE'")
    assert_empty ask(whole)["rows"]
    exec("UPDATE stock_hold SET released_at=NULL WHERE slice_id=#{@mine[:slice]}")
    # the slice itself still counts as held, so "stock without a hold" does not offer it
    exec("DELETE FROM stock_hold WHERE hold_reason='QUALITY'")
    without = ask({ find: "재고", conditions: [["보류", "없음", ["보류중"]]], show: ["현재고"] })["rows"].pluck("번호")
    refute_includes without, @mine[:slice]
  end

  test "a term may stand alone or in a list of its own" do
    count = ->(term) { ask({ find: "출고주문행", conditions: [term], totals: ["건수"] })["rows"] }
    assert_equal [{ "건수" => 1 }], count.("안나간것")
    assert_equal count.("안나간것"), count.(["안나간것"])
  end

  test "a request of the wrong shape is a 400 with an explanation, never a fault" do
    junk = [nil, 1, "x", [], {}, [[]], [nil], [1], ["x"], [[1, 2, 3]], [["번호", "같음", nil]], [["번호", "같음", [1]]], [{ "x" => 1 }], [{ "하나이상" => 1 }], [["보류", "있음", 1]]]
    requests = %w[conditions show group_by totals having order limit find].product(junk).map { |key, value| { "find" => "재고", "totals" => ["건수"] }.merge(key => value) }
    requests += [{ "find" => "재고" }, { "find" => "재고", "show" => ["현재고"], "limit" => 21 }, { "find" => "상품", "show" => ["이름"] }, { "find" => "재고", "sql" => "SELECT 1" }]
    requests.each do |request|
      ask(request)
      assert_includes [200, 400], response.status, request.inspect
      assert_equal "QUERY", error_code, request.inspect if response.status == 400
    end
    ["", "[]", "{", "null", JSON.generate(find: "재고", show: ["가" * 1100])].each do |text|
      ask(text)
      assert_equal [400, "QUERY"], [response.status, error_code], text[0, 20]
    end
  end

  test "at most 20 rows, more says so, and nothing is written" do
    21.times do |i|
      exec("INSERT INTO lot(lot_id,product_id,lot_no) VALUES (#{100 + i},1,'L-#{i}')")
      exec("INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status) VALUES (#{100 + i},1,1,1,1,#{100 + i},'AVAILABLE')")
    end
    before = snapshot
    body = ask({ find: "재고", show: ["현재고"] })
    assert_equal [20, true, "/ui/stock"], [body["rows"].size, body["more"], body["view_path"]]
    assert_equal before, snapshot
  end
end
