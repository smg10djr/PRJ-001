require "test_helper"
require_relative "../../../support/proposal_support"

# LLM-03 read paths of the MCP tools: LLM-T09 (columns, rows, text limits, links) and T17 (one role, one kind of read).
# Expected values are written by hand.
class Api::V1::McpReadsTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include ProposalSupport

  ROOT = "/api/v1/mcp".freeze
  PAIR = { warehouse_id: 1, owner_id: 1 }.freeze
  FROM = "2000-01-01T00:00:00Z".freeze

  setup { setup_proposals! }

  def read(path, query = PAIR, name: "demo-manager")
    get "#{ROOT}/#{path}", params: query, headers: bearer(name)
    response.parsed_body
  end

  def candidates(name: "demo-operator", **query) = read("arrival-candidates", { **PAIR, doc_no: "ASN-DEMO-01" }.merge(query), name: name)
  def exec(sql) = ActiveRecord::Base.connection.execute(sql)
  def now_range = { from: (Time.now.utc - 3600).iso8601, to: (Time.now.utc + 3600).iso8601 }

  # A user with exactly one role on warehouse 1, owner 1 and a token of their own.
  def single_role(role, owner_id: 1)
    name = "only-#{role.downcase}-#{owner_id}"
    @users[name] = Wms::UserAdmin.create_user!(@admin, issuer: Wms::DevLogin::ISSUER, subject: name)
    if owner_id == 1
      Wms::UserAdmin.grant!(@admin, user_id: @users[name], warehouse_id: 1, owner_id: 1, role: role)
    else # the demo admin has no pair of owner 2, so this row is written directly
      exec("INSERT INTO scope_grant(user_id,warehouse_id,owner_id,role_code,granted_by,valid_from) VALUES (#{@users[name]},1,#{owner_id},'#{role}',#{@admin},1)")
    end
    @tokens[name] = SecureRandom.urlsafe_base64(32)
    configure_wms(verifier: Wms::DemoTokenVerifier.new(@tokens.to_h { |n, token| [Digest::SHA256.hexdigest(token), n] }))
    name
  end

  test "T09 candidates: open lines of one document with sums, LOTs used here, receiving docks" do
    exec("INSERT INTO product(product_id,product_code,base_uom,name) VALUES (2,'BX2','BOX','상자')")
    exec("INSERT INTO lot(lot_id,product_id,lot_no) VALUES (7,2,'L-OTHER')")
    ids = engine_issue("INBOUND_REGISTER", "PLAN2", [{ product_id: 1, plan_base_qty: 10 }, { product_id: 2, plan_base_qty: "5.5" }, { product_id: 1, plan_base_qty: 3 }],
                       doc_no: "ASN-2", source_party_id: 3)
    engine_issue("ARRIVAL_REGISTER", "A", [{ inbound_line_id: ids[0], actual_product_id: 1, lot_id: 1, arrived_base_qty: "2.5" },
                                           { inbound_line_id: ids[2], actual_product_id: 1, lot_id: nil, arrived_base_qty: 3 }], doc_no: "ARR-A", dock_location_id: 1)
    body = candidates(doc_no: "ASN-2")
    assert_response :ok
    lot = Wms::Sql.value("SELECT lot_no FROM lot WHERE lot_id=1")
    assert_equal({ "doc_no" => "ASN-2", "source_party_name" => "공급업체",
                   "lines" => [{ "inbound_line_id" => ids[0], "line_no" => 1, "product_id" => 1, "product_code" => "NB01", "product_name" => "노트북", "unit" => "EA",
                                 "planned" => "10.000", "prior" => "2.500", "remaining" => "7.500" },
                               { "inbound_line_id" => ids[1], "line_no" => 2, "product_id" => 2, "product_code" => "BX2", "product_name" => "상자", "unit" => "BOX",
                                 "planned" => "5.500", "prior" => "0.000", "remaining" => "5.500" }],
                   "next_after_line_no" => nil, "lots" => [{ "lot_id" => 1, "product_id" => 1, "lot_no" => lot }], "more_lots" => false,
                   "docks" => [{ "location_id" => 1, "name" => "입고장 1" }], "more_docks" => false, "view_path" => "/ui/inbound" }, body)
    # a LOT never used by this owner is found only by its exact number
    assert_equal [7], candidates(doc_no: "ASN-2", lot_no: "L-OTHER")["lots"].pluck("lot_id")
    assert_empty candidates(doc_no: "ASN-2", lot_no: "L-OTHE")["lots"]
    assert_equal [ids[1]], candidates(doc_no: "ASN-2", product_code: "BX2")["lines"].pluck("inbound_line_id")
    empty = candidates(doc_no: "ASN-2", product_code: "NOPE")
    assert_equal [[], []], empty.values_at("lines", "lots")
  end

  test "T09 a candidate can be proposed as it is, and is gone from the list once it is fully arrived" do
    body = candidates
    line = body["lines"].first
    row = propose("C", dock_location_id: body["docks"][0]["location_id"],
                       lines: [{ "inbound_line_id" => line["inbound_line_id"], "actual_product_id" => line["product_id"],
                                 "lot_id" => body["lots"][0]["lot_id"], "arrived_base_qty" => line["remaining"] }])
    assert_equal ["100.000"], candidates["lines"].pluck("remaining"), "a proposal is not an arrival"
    confirm(row)
    assert_empty candidates["lines"]
  end

  test "T09 pages of 20 lines, and at most 20 LOTs and docks" do
    ids = engine_issue("INBOUND_REGISTER", "PLAN3", Array.new(41) { { product_id: 1, plan_base_qty: 1 } }, doc_no: "ASN-3")
    # ADR-DEV-034: a LOT number is unique in its product, so the 21 LOTs have their own numbers and are found by their stock.
    21.times do |i|
      exec("INSERT INTO lot(lot_id,product_id,lot_no) VALUES (#{100 + i},1,'L-#{i}')")
      exec("INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status) VALUES (#{100 + i},1,1,1,1,#{100 + i},'AVAILABLE')")
    end
    20.times { |i| exec("INSERT INTO location(location_id,warehouse_id,location_type) VALUES (#{100 + i},1,'RECEIVING')") }
    first = candidates(doc_no: "ASN-3")
    assert_equal [20, 20, 20, 20, true, true], [first["lines"].size, first["next_after_line_no"], first["lots"].size, first["docks"].size, first["more_lots"], first["more_docks"]]
    second = candidates(doc_no: "ASN-3", after_line_no: 20)
    third = candidates(doc_no: "ASN-3", after_line_no: 40)
    assert_equal ids, [first, second, third].flat_map { |page| page["lines"].pluck("inbound_line_id") }
    assert_equal [40, nil], [second, third].pluck("next_after_line_no")
    one, many = [candidates_sql("ASN-DEMO-01"), candidates_sql("ASN-3")]
    assert_equal one, many, "the number of statements does not follow the number of lines"
  end

  def candidates_sql(doc_no)
    count = 0
    hook = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(hook, "sql.active_record") { Wms::ArrivalCandidates.call(**PAIR, doc_no: doc_no) }
    count
  end

  test "T09 stock and audit reads have only the listed columns and at most 20 rows" do
    prepare_receipt_basis("X", arrived_qty: 5)
    slices = read("stock-slices")
    assert_equal %w[slice_id product_id location_id lot_id stock_status on_hand_qty allocated_qty hold_qty], slices["slices"].first.keys
    assert_equal ["/ui/stock", 20], slices.values_at("view_path", "limit")
    assert_equal %w[warehouse_id owner_id product_id available_qty view_path], read("stock-availability", PAIR.merge(product_id: 1)).keys
    21.times { |i| engine_call_with_audit(i) }
    audit = read("audit-events", PAIR.merge(now_range))
    assert_equal [20, "/ui/audit-events"], [audit["events"].size, audit["view_path"]]
    assert_equal %w[audit_id occurred_at kind action_code decision reason_code actor_id channel], audit["events"].first.keys
    older = read("audit-events", PAIR.merge(now_range, before_id: audit["next_before_id"]))
    assert_operator older["events"].first["audit_id"], :<, audit["events"].last["audit_id"]
  end

  def engine_call_with_audit(index)
    Wms::ReadRefusal.record!(mcp, 1, 1, action: "STOCK_READ", trace: "t#{index}")
  end

  test "T09 a text is cut at 120 characters, in the candidates and in the proposal" do
    exec("UPDATE product SET name='#{'가' * 120}', base_uom='#{'나' * 121}' WHERE product_id=1")
    line = candidates["lines"].first
    assert_equal ["가" * 120, "#{'나' * 119}…"], line.values_at("product_name", "unit")
    get "#{ROOT}/proposals/#{propose[:proposal_id]}", headers: bearer("demo-operator")
    assert_equal "#{'나' * 119}…", response.parsed_body.dig("summary", "plans", 0, "unit")
  end

  test "T09 a proposal summary has at most 20 plan lines and says when there are more" do
    ids = engine_issue("INBOUND_REGISTER", "PLAN4", Array.new(21) { { product_id: 1, plan_base_qty: 1 } }, doc_no: "ASN-4")
    line = ->(id) { { "inbound_line_id" => id, "actual_product_id" => 1, "lot_id" => nil, "arrived_base_qty" => "1" } }
    { 21 => [20, true], 20 => [20, nil] }.each do |count, expected|
      row = propose("P#{count}", lines: ids.first(count).map(&line))
      get "#{ROOT}/proposals/#{row[:proposal_id]}", headers: bearer("demo-operator")
      summary = response.parsed_body["summary"]
      assert_equal [count, *expected], [summary["line_count"], summary["plans"].size, summary["more_plans"]]
    end
  end

  test "T09 bad queries are 400 and read nothing" do
    long = "x" * 121
    { ["stock-slices", PAIR.merge(limit: 21)] => "LIMIT", ["audit-events", PAIR.merge(from: FROM, limit: 21)] => "LIMIT", ["audit-events", PAIR] => "FIELDS",
      ["audit-events", PAIR.merge(from: "2026-01-01T00:00:00Z", to: "2026-03-01T00:00:00Z")] => "RANGE",
      ["arrival-candidates", PAIR] => "DOC_NO", ["arrival-candidates", PAIR.merge(doc_no: "a b")] => "DOC_NO", ["arrival-candidates", { doc_no: "A" }] => "FIELDS",
      ["arrival-candidates", PAIR.merge(doc_no: "A", lot_no: long)] => "TEXT", ["arrival-candidates", PAIR.merge(doc_no: "A", product_code: [1])] => "TEXT",
      ["arrival-candidates", PAIR.merge(doc_no: "A", limit: 100)] => "UNKNOWN_PARAM", ["arrival-candidates", PAIR.merge(doc_no: "A", owner_id: "1 OR 1=1")] => "ID",
      ["arrival-candidates", PAIR.merge(doc_no: "A", lot_no: "a\0b")] => "TEXT", ["menus", { name: " " }] => "TEXT", ["menus", { url: "http://x" }] => "UNKNOWN_PARAM" }.each do |(path, query), code|
      read(path, query)
      assert_equal [400, code], [response.status, error_code], [path, query].inspect
    end
    assert_empty audits("DENIED")
  end

  test "T09 menus: fixed screens the user has a permission for, without values in the link" do
    all = [%w[반입 /ui/inbound], %w[적치 /ui/putaway], %w[출고 /ui/outbound], %w[보류 /ui/holds], ["예외 처리", "/ui/exceptions"], %w[재고·가용량 /ui/stock], %w[기준정보 /ui/masters], ["실사 증빙", "/ui/count-evidences"], ["감사 이벤트", "/ui/audit-events"], %w[업무일 /ui/business-day], ["AI 제안", "/ui/proposals"]]
    pairs = ->(body) { body["menus"].map { |menu| menu.values_at("name", "view_path") } }
    assert_equal all, pairs.(read("menus", {}))
    assert_equal all.values_at(0, 1, 2, 3, 4, 5, 6, 7, 10), pairs.(read("menus", {}, name: "demo-operator"))
    assert_equal all[5..6], pairs.(read("menus", {}, name: "demo-viewer"))
    { "실사증빙" => all[7], "재고/가용량" => all[5], "기준정보" => all[6], "업무일" => all[9], "ai제안" => all[10], "예외" => all[4], "적치" => all[1], "출고" => all[2], "보류" => all[3] }.each { |name, menu| assert_equal [menu], pairs.(read("menus", { name: name })), name }
    assert_empty read("menus", { name: "관리자" })["menus"]
    # the same screens as the menu of the browser
    login_as "demo-manager"
    get "/ui", headers: ProposalSupport::MODERN
    assert_equal all.map(&:last).sort, (css_select("nav a").map { |a| a["href"] } & all.map(&:last)).sort # the browser groups them
  end

  test "T09 reading changes no table" do
    before = snapshot
    candidates
    read("stock-slices")
    read("stock-availability", PAIR.merge(product_id: 1))
    read("audit-events", PAIR.merge(now_range))
    read("menus", {})
    assert_equal before, snapshot
  end

  READS = { "work-brief" => {}, "stock-slices" => {}, "stock-availability" => { product_id: 1 }, "audit-events" => { from: FROM }, "arrival-candidates" => { doc_no: "ASN-DEMO-01" } }.freeze
  ACTION = { "work-brief" => "STOCK_READ", "stock-slices" => "STOCK_READ", "stock-availability" => "STOCK_READ", "audit-events" => "AUDIT_READ", "arrival-candidates" => "ARRIVAL_CANDIDATES" }.freeze

  test "T17 one role opens only its own read; a refusal is one DENIED row and no alarm" do
    alarms = []
    allowed = { "VIEWER" => %w[work-brief stock-slices stock-availability], "INBOUND" => %w[arrival-candidates], "RECEIVER" => [], "AUDITOR" => %w[audit-events] }
    Wms::Ops.stub(:alarm, ->(*a, **) { alarms << a }) do
      allowed.each do |role, open|
        name = single_role(role)
        READS.each do |path, extra|
          before = audits("DENIED").size
          read(path, PAIR.merge(extra), name: name)
          next assert_equal([200, before], [response.status, audits("DENIED").size], "#{role} #{path}") if open.include?(path)

          assert_equal [403, "DENIED"], [response.status, error_code], "#{role} #{path}"
          row = audits("DENIED").last
          assert_equal [before + 1, ACTION[path], "NO_GRANT", @users[name], 1, 1, "API"],
                       [audits("DENIED").size, *row.values_at(:action_code, :reason_code, :actor_id, :warehouse_id, :owner_id, :channel)]
        end
      end
    end
    assert_empty alarms
  end

  test "T17 another owner: no permission is 403, a document of another owner is the same 404 as none" do
    name = single_role("INBOUND", owner_id: 2)
    secret = read("arrival-candidates", { warehouse_id: 1, owner_id: 1, doc_no: "ASN-DEMO-01" }, name: name)
    assert_equal [403, { "error" => { "code" => "DENIED" } }], [response.status, secret]
    bodies = %w[ASN-DEMO-01 NOTHING].map { |doc| read("arrival-candidates", { warehouse_id: 1, owner_id: 2, doc_no: doc }, name: name).tap { assert_response :not_found } }
    assert_equal 1, bodies.uniq.size
    # LOTs used by owner 1 only are not listed for a document of owner 2
    exec("INSERT INTO inbound_order(inbound_id,warehouse_id,owner_id,doc_no,inbound_type) SELECT 9001,1,2,'ASN-Y',inbound_type FROM inbound_order LIMIT 1")
    exec("INSERT INTO inbound_line(inbound_line_id,inbound_id,line_no,product_id,plan_base_qty) VALUES (9002,9001,1,1,5)")
    body = read("arrival-candidates", { warehouse_id: 1, owner_id: 2, doc_no: "ASN-Y" }, name: name)
    assert_equal [[9002], []], [body["lines"].pluck("inbound_line_id"), body["lots"]]
    # a revoked permission closes the read at once
    revoke!("demo-operator", "INBOUND")
    candidates
    assert_equal [403, "DENIED"], [response.status, error_code]
  end

  test "T17 the same owner and document in another warehouse stay apart, with their LOTs and docks" do
    exec("INSERT INTO warehouse(warehouse_id,warehouse_code) VALUES (2,'W2')")
    exec("INSERT INTO location(location_id,warehouse_id,location_type) VALUES (50,2,'RECEIVING')")
    exec("INSERT INTO lot(lot_id,product_id,lot_no) VALUES (51,1,'W2-LOT')")
    exec("INSERT INTO stock_avail_ctrl VALUES (2,1,1,0)")
    exec("INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status) VALUES (52,2,1,1,50,51,'AVAILABLE')")
    exec("INSERT INTO inbound_order(inbound_id,warehouse_id,owner_id,doc_no,inbound_type) SELECT 9001,2,1,doc_no,inbound_type FROM inbound_order WHERE doc_no='ASN-DEMO-01'")
    exec("INSERT INTO inbound_line(inbound_line_id,inbound_id,line_no,product_id,plan_base_qty) VALUES (9002,9001,1,1,5)")
    ids = ->(body) { [body["lines"].pluck("inbound_line_id"), body["lots"].pluck("lot_id"), body["docks"].pluck("location_id")] }
    assert_equal [[@plan_line], [1], [1]], ids.(candidates)
    assert_equal [[9002], [51], [50]], ids.(Wms::ArrivalCandidates.call(warehouse_id: 2, owner_id: 1, doc_no: "ASN-DEMO-01").deep_stringify_keys)
    candidates(warehouse_id: 2)
    assert_equal [403, "DENIED"], [response.status, error_code]
  end

  test "T09 a LOT that only an arrival of the line has used is a candidate" do
    exec("INSERT INTO lot(lot_id,product_id,lot_no) VALUES (60,1,'NEW-LOT')")
    engine_issue("ARRIVAL_REGISTER", "L", [{ inbound_line_id: @plan_line, actual_product_id: 1, lot_id: 60, arrived_base_qty: 1 }], doc_no: "ARR-L", dock_location_id: 1)
    assert_equal [60, 1], candidates["lots"].pluck("lot_id")
  end

  test "T09 document, LOT and product numbers are not in the request log" do
    log = StringIO.new
    Rails.logger.broadcast_to(extra = ActiveSupport::Logger.new(log, level: Logger::INFO)) # the level the switch sets
    candidates(doc_no: "SECRET-DOC", lot_no: "SECRET-LOT", product_code: "SECRET-SKU")
    assert_includes log.string, "arrival-candidates"
    refute_includes log.string, "SECRET"
  ensure
    Rails.logger.stop_broadcasting_to(extra)
  end

  test "T17 the paths need the MCP token, this machine and the switch" do
    READS.each_key do |path|
      get "#{ROOT}/#{path}"
      assert_equal [401, "UNAUTHORIZED"], [response.status, error_code]
      get "#{ROOT}/#{path}", headers: bearer("demo-operator").merge("REMOTE_ADDR" => "10.0.0.9")
      assert_response :not_found
    end
    configure_wms(llm_propose: false)
    READS.merge("menus" => {}).each_key do |path|
      read(path)
      assert_response :not_found
    end
  end
end
