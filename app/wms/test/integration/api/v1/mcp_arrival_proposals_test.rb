require "test_helper"
require_relative "../../../support/proposal_support"

# LLM-01 publish and read over HTTP: LLM-T01, T04, T05, T07 (ADR-DEV-025).
class Api::V1::McpArrivalProposalsTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }

  test "T01 a proposal stores one pending row and changes no business table" do
    arrive_directly("20", 20)
    before = snapshot("llm_proposal")
    body = post_proposal
    assert_response :created
    assert_equal before, snapshot("llm_proposal")
    assert_equal 1, table_count("llm_proposal")
    assert_equal %w[proposal_id status reason action expires_at summary view_path], body.keys
    assert_equal ["PENDING", nil, "ARRIVAL_REGISTER", "/ui/proposals/#{body['proposal_id']}"], body.values_at("status", "reason", "action", "view_path")
    assert_equal({ "line_count" => 1, "totals" => [{ "unit" => "EA", "added" => "30.000" }],
                   "plans" => [{ "inbound_line_id" => @plan_line, "unit" => "EA", "planned" => "100.000", "prior" => "20.000",
                                 "added" => "30.000", "remaining" => "50.000" }] }, body["summary"])
    row = Wms::Sql.one("SELECT * FROM llm_proposal")
    assert_equal 30 * 60 * 1000, row[:expires_at] - row[:created_at]
    assert_equal [@users["demo-operator"], "MCP", BUSINESS_DAY], row.values_at(:proposer_id, :proposal_channel, :business_day)
    refute_includes response.body, row[:request_key]
  end

  test "T01 lines of the same plan line are added up and another unit gets its own total" do
    ActiveRecord::Base.connection.execute("INSERT INTO product(product_id,product_code,base_uom,name) VALUES (2,'BX2','BOX','상자 상품')")
    second = engine_issue("INBOUND_REGISTER", "PLAN2", [{ product_id: 2, plan_base_qty: 5 }], doc_no: "ASN-2").first
    line = ->(id, product, qty, lot = nil) { { "inbound_line_id" => id, "actual_product_id" => product, "lot_id" => lot, "arrived_base_qty" => qty } }
    body = post_proposal(input: arrival_input(lines: [line.(@plan_line, 1, "0.1"), line.(@plan_line, 1, "0.2", 1), line.(second, 2, 5)]))
    assert_response :created, response.body
    assert_equal 3, body["summary"]["line_count"]
    assert_equal [%w[EA 0.300], %w[BOX 5.000]], body["summary"]["totals"].map { |t| t.values_at("unit", "added") }
    assert_equal [%w[0.300 99.700], %w[5.000 0.000]], body["summary"]["plans"].map { |t| t.values_at("added", "remaining") }
  end

  test "T01 wrong input is refused with a code and stores nothing" do
    line = arrival_input["lines"].first
    ActiveRecord::Base.connection.execute("INSERT INTO product(product_id) VALUES (2)")
    ActiveRecord::Base.connection.execute("INSERT INTO lot(lot_id,product_id) VALUES (2,2)")
    arrive_directly("DUP", 1)
    cases = {
      "plan line null" => [arrival_input(lines: [line.merge("inbound_line_id" => nil)]), 422, "PLAN_REQUIRED"],
      "over the plan" => [arrival_input(qty: "99.001"), 422, "PLAN_LIMIT"],
      "two lines over the plan" => [arrival_input(lines: [line.merge("arrived_base_qty" => "50"), line.merge("arrived_base_qty" => "50")]), 422, "PLAN_LIMIT"],
      "float" => [arrival_input(qty: 1.5), 400, "PRECISION"], "four decimals" => [arrival_input(qty: "1.0001"), 400, "PRECISION"],
      "zero" => [arrival_input(qty: "0"), 400, "QTY"], "text id" => [arrival_input(warehouse_id: "1"), 400, "ID"],
      "doc number" => [arrival_input(doc_no: "a b"), 400, "DOC_NO"], "no lines" => [arrival_input(lines: []), 400, "LINES"],
      "101 lines" => [arrival_input(lines: [line] * 101), 400, "LINES"], "line not an object" => [arrival_input(lines: [1]), 400, "LINE_FIELDS"],
      "lot key missing" => [arrival_input(lines: [line.except("lot_id")]), 400, "LINE_FIELDS"], "missing field" => [arrival_input.except("doc_no"), 400, "FIELDS"],
      "storage as dock" => [arrival_input(dock_location_id: 2), 422, "DOCK"], "other product" => [arrival_input(lines: [line.merge("actual_product_id" => 2, "lot_id" => nil)]), 422, "PRODUCT_MISMATCH"],
      "lot of another product" => [arrival_input(lines: [line.merge("lot_id" => 2)]), 422, "LOT"], "unknown plan line" => [arrival_input(lines: [line.merge("inbound_line_id" => 999_999)]), 404, "NOT_FOUND"],
      "used document number" => [arrival_input(doc_no: "DIR-DUP"), 409, "DOCUMENT_CONFLICT"]
    }
    cases.each do |name, (input, status, code)|
      post_proposal(input: input)
      assert_equal [status, code], [response.status, error_code], name
    end
    post_proposal(input: arrival_input(lines: [line, line.merge("lot_id" => 2)]))
    assert_equal 2, response.parsed_body.dig("error", "line_no")
    assert_equal 0, table_count("llm_proposal")
  end

  test "a unit of the source other than the base unit is refused with its line; the same unit is compared and not stored" do
    db = ActiveRecord::Base.connection
    db.execute("INSERT INTO product(product_id,product_code,base_uom) VALUES (2,'BX2','BOX'),(3,'NONE',NULL)")
    box, none = [2, 3].map { |id| engine_issue("INBOUND_REGISTER", "PLAN#{id}", [{ product_id: id, plan_base_qty: 5 }], doc_no: "ASN-#{id}").first }
    line = arrival_input["lines"].first
    boxes = line.merge("inbound_line_id" => box, "actual_product_id" => 2, "lot_id" => nil, "arrived_base_qty" => "1")
    unknown = boxes.merge("inbound_line_id" => none, "actual_product_id" => 3)
    [[line, "상자"], [line, "BOX"], [line, "EA 상자"], [line, "대"], [boxes, "EA"], [boxes, "개"], [unknown, "EA"]].each do |row, unit|
      post_proposal(input: arrival_input(lines: [line.merge("source_unit" => "EA"), row.merge("source_unit" => unit)]))
      assert_equal [422, "UNIT_MISMATCH", 2], [response.status, error_code, response.parsed_body.dig("error", "line_no")], unit
    end
    ["", " ", "x" * 21, 1, ["EA"]].each do |unit|
      post_proposal(input: arrival_input(lines: [line.merge("source_unit" => unit)]))
      assert_equal [400, "UNIT"], [response.status, error_code], unit.inspect
    end
    assert_equal 0, table_count("llm_proposal")
    [[line, "EA"], [line, "ea"], [line, " 개 "], [line, "ＥＡ　"], [line, nil], [boxes, "box"], [unknown, nil]].each_with_index do |(row, unit), i|
      post_proposal("U#{i}", input: arrival_input(doc_no: "U#{i}", lines: [row.merge("source_unit" => unit)]))
      assert_response :created, unit.inspect
    end
    post_proposal("U0", input: arrival_input(doc_no: "U0", lines: [line.merge("source_unit" => "상자")])) # the same submission with another unit
    assert_equal [422, "UNIT_MISMATCH"], [response.status, error_code]
    refute_includes Wms::Sql.all("SELECT input_json, preview_json FROM llm_proposal").to_json, "source_unit"
  end

  test "a line without a unit is marked by the server only, and the mark belongs to the submission" do
    line = arrival_input["lines"].first
    send = ->(id, row, **extra) { post_proposal(id, input: arrival_input(doc_no: "NU", lines: [row]).merge(extra)) }
    first = send.("N1", line.merge("source_unit" => nil))
    assert_response :created
    assert_equal({ "no_unit" => [1] }, JSON.parse(Wms::Sql.value("SELECT input_json FROM llm_proposal")).slice("no_unit"))
    assert_equal first["proposal_id"], send.("N1", line.merge("source_unit" => nil))["proposal_id"]
    assert_response :ok
    [line, line.merge("source_unit" => "EA")].each do |row|
      send.("N1", row)
      assert_equal [409, "REQUEST_CONFLICT"], [response.status, error_code]
    end
    send.("N2", line, "no_unit" => [])
    assert_response :bad_request
    send.("N3", line.merge("no_unit" => 1))
    assert_response :bad_request
    assert_equal 1, table_count("llm_proposal")
  end

  test "T07 a plan line of another owner, a closed day and a day that was never opened are refused at publish" do
    db = ActiveRecord::Base.connection
    db.execute("INSERT OR IGNORE INTO party(party_id) VALUES (2)")
    db.execute("INSERT INTO inbound_order(inbound_id,warehouse_id,owner_id,doc_no,inbound_type) VALUES (9001,1,2,'OTHER','PURCHASE')")
    db.execute("INSERT INTO inbound_line(inbound_line_id,inbound_id,line_no,product_id,plan_base_qty) VALUES (9002,9001,1,1,10)")
    post_proposal(input: arrival_input(lines: [arrival_input["lines"].first.merge("inbound_line_id" => 9002)]))
    foreign = [response.status, response.body]
    assert_equal [404, "NOT_FOUND"], [response.status, error_code]
    post_proposal(input: arrival_input(lines: [arrival_input["lines"].first.merge("inbound_line_id" => 999_999)]))
    assert_equal foreign, [response.status, response.body] # the same answer as a number that does not exist
    configure_wms(business_day_provider: -> { "2026-12-20" })
    post_proposal
    assert_equal [422, "PERIOD_MISSING"], [response.status, error_code]
    configure_wms(business_day_provider: -> { BUSINESS_DAY })
    db.execute("UPDATE be_period SET status='CLOSED'")
    post_proposal
    assert_equal [422, "CLOSED"], [response.status, error_code]
    assert_equal 0, table_count("llm_proposal")
  end

  test "business refusals and faults of a publish reach the operations channel, a denial only the audit" do
    seen = []
    sub = ActiveSupport::Notifications.subscribe(/\Awms\./) { |name, *, p| seen << [name, p[:code] || p[:error_class]] }
    post_proposal(input: arrival_input(qty: "101"))
    post_proposal("v", name: "demo-viewer")
    Wms::ArrivalPreview.stub(:build, ->(*) { raise ActiveRecord::StatementInvalid, "x" }) { post_proposal }
    assert_equal [["wms.business_rejection", "PLAN_LIMIT"], ["wms.system_fault", "ActiveRecord::StatementInvalid"]], seen
    assert_equal 1, audits("DENIED").size
  ensure
    ActiveSupport::Notifications.unsubscribe(sub)
  end

  test "a body that is not valid UTF-8 is BAD_JSON" do
    post PATH, params: %({"submission_id":"s","input":{"\xFF":1}}).b, headers: bearer("demo-operator").merge("Content-Type" => "text/plain")
    assert_equal [400, "BAD_JSON"], [response.status, error_code]
  end

  test "T01 server owned fields, unknown fields and duplicate JSON keys are refused" do
    %w[request_key business_day policy channel proposer_id].each do |name|
      post_proposal(input: arrival_input.merge(name => "x"))
      assert_equal [400, "UNKNOWN_PARAM", [name]], [response.status, error_code, response.parsed_body.dig("error", "params")]
    end
    post_proposal(status: "CONFIRMED")
    assert_equal [400, "UNKNOWN_PARAM"], [response.status, error_code]
    post_proposal(raw: %({"submission_id":"a","submission_id":"b","input":#{JSON.generate(arrival_input)}}))
    assert_equal [400, "BAD_JSON"], [response.status, error_code]
    post_proposal(raw: "[1]")
    assert_equal [400, "BAD_JSON"], [response.status, error_code]
    post_proposal(submission_id: "a b")
    assert_equal [400, "KEY"], [response.status, error_code]
    assert_equal 0, table_count("llm_proposal")
  end

  test "T04 another user's proposal, a revoked grant and a user without the role" do
    id = post_proposal["proposal_id"]
    get "/api/v1/mcp/proposals/#{id}", headers: bearer("demo-manager")
    assert_equal [404, "NOT_FOUND"], [response.status, error_code]
    get "/api/v1/mcp/proposals/p_nothing", headers: bearer("demo-operator")
    assert_equal [404, "NOT_FOUND"], [response.status, error_code]

    post_proposal("v", name: "demo-viewer")
    assert_equal [403, "DENIED"], [response.status, error_code]
    assert_equal [[@users["demo-viewer"], "ARRIVAL_REGISTER", "NO_GRANT", "API"]],
                 audits("DENIED").map { |r| r.values_at(:actor_id, :action_code, :reason_code, :channel) }

    revoke!("demo-operator", "INBOUND")
    get "/api/v1/mcp/proposals/#{id}", headers: bearer("demo-operator")
    assert_equal [403, "DENIED"], [response.status, error_code]
    refute_includes response.body, "30.000"
  end

  test "T04 a pair the user does not hold is refused before anything about it is read" do
    post_proposal(input: arrival_input(owner_id: 2))
    assert_equal [403, "DENIED"], [response.status, error_code]
  end

  test "T05 the same submission returns the first proposal without extending it; other content is a conflict" do
    first = post_proposal
    row = Wms::Sql.one("SELECT * FROM llm_proposal")
    at_ms(row[:created_at] + 60_000) { post_proposal(input: arrival_input(doc_no: "ARR-001", qty: "30")) } # 30 = 30.000
    assert_response :ok
    assert_equal first, response.parsed_body
    assert_equal row, Wms::Sql.one("SELECT * FROM llm_proposal")
    post_proposal(input: arrival_input(doc_no: "ARR-001", qty: "31"))
    assert_equal [409, "REQUEST_CONFLICT"], [response.status, error_code]
    # the submission id belongs to one user: the same text from someone else is another proposal
    other = post_proposal(name: "demo-manager")
    assert_response :created
    refute_equal first["proposal_id"], other["proposal_id"]
  end

  test "T07 the twenty-first live proposal is refused; expired ones do not count" do
    20.times { |i| propose("L#{i}", qty: "1") }
    post_proposal("L20")
    assert_equal [409, "PROPOSAL_LIMIT"], [response.status, error_code]
    post_proposal("M1", name: "demo-manager")
    assert_response :created # the limit is per user
    at_ms(Wms::Clock.now_ms + 30 * 60 * 1000) do
      post_proposal("L20")
      assert_response :created
    end
    assert_equal 20, Wms::Sql.value("SELECT count(*) FROM llm_proposal WHERE status='EXPIRED' AND reason_code='TTL'")
  end

  test "T07 switched off: every proposal path is closed, and switching on again does not revive old proposals" do
    row = propose
    configure_wms(llm_propose: false)
    post_proposal("002")
    assert_response :not_found
    get "/api/v1/mcp/proposals/#{row[:proposal_id]}", headers: bearer("demo-operator")
    assert_response :not_found
    assert_raises(ActiveRecord::RecordNotFound) { confirm(row) }
    login_as "demo-operator"
    press("confirm", row[:proposal_id])
    assert_response :not_found
    assert_equal 0, arrived

    configure_wms(llm_propose: true)
    restart_server! # the switch is read at boot, so on again always means a new server instance
    get "/api/v1/mcp/proposals/#{row[:proposal_id]}", headers: bearer("demo-operator")
    assert_equal %w[CANCELLED INSTANCE_ENDED], response.parsed_body.values_at("status", "reason")
    assert_code("PROPOSAL_CANCELLED") { confirm(row) }
    assert_equal 0, arrived
    assert_equal %w[CANCELLED INSTANCE_ENDED], state(row)
  end

  test "the MCP paths answer 404 to a remote address" do
    post PATH, params: "{}", headers: bearer("demo-operator"), env: { "REMOTE_ADDR" => "10.0.0.8" }
    assert_response :not_found
    post PATH, params: "{}", headers: bearer("demo-operator").merge("X-Forwarded-For" => "127.0.0.1"), env: { "REMOTE_ADDR" => "10.0.0.8" }
    assert_response :not_found
  end
end
