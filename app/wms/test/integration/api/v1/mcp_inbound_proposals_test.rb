require "test_helper"
require_relative "../../../support/proposal_support"

# LLM-04 paths of the inbound order, inspection and receipt: T01 (HTTP), T09 (candidates) and T17 (one role, one read).
# Expected values are written by hand.
class Api::V1::McpInboundProposalsTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include ProposalSupport

  ROOT = "/api/v1/mcp".freeze
  PAIR = { warehouse_id: 1, owner_id: 1 }.freeze

  setup { setup_proposals! }

  def read(path, query = {}, name: "demo-operator")
    get "#{ROOT}/#{path}", params: PAIR.merge(query), headers: bearer(name)
    response.parsed_body
  end

  def send_proposal(path, input, tag: "1", name: "demo-operator")
    post "#{ROOT}/proposals/#{path}", params: JSON.generate(submission_id: "sub-#{tag}", input: input), headers: bearer(name).merge("Content-Type" => "application/json")
    response.parsed_body
  end

  def exec(sql) = ActiveRecord::Base.connection.execute(sql)

  test "T01 each path stores its own command, answers 200 to the same submission and 409 to other content" do
    line = arrived_line("I", 10)
    basis = prepare_receipt_basis("R", arrived_qty: 10, pass_qty: 7)
    { "inbound-orders" => ["INBOUND_REGISTER", inbound_input], "inspections" => ["INSPECTION_REGISTER", inspection_input(line)],
      "receipts" => ["RECEIPT_CONFIRM", receipt_input(basis)] }.each do |path, (action, input)|
      before = snapshot("llm_proposal")
      body = send_proposal(path, input, tag: path)
      assert_response :created
      assert_equal ["PENDING", action, 1], [*body.values_at("status", "action"), body.dig("summary", "line_count")]
      assert_equal body, send_proposal(path, input, tag: path)
      assert_response :ok
      send_proposal(path, input.merge("lines" => input["lines"] * 2), tag: path)
      assert_equal [409, "REQUEST_CONFLICT"], [response.status, error_code]
      send_proposal(path, input.merge("business_day" => "2026-12-15"), tag: "x")
      assert_response :bad_request
      assert_equal before, snapshot("llm_proposal")
      refute_includes body.to_json, Wms::Sql.value("SELECT request_key FROM llm_proposal WHERE submission_id=?", "sub-#{path}")
    end
    # the input of one command is not accepted on the path of another
    send_proposal("arrivals", inbound_input, tag: "y")
    assert_response :bad_request
  end

  test "the unit of the source is compared on every path, for an inspection and a receipt with the unit of the arrival" do
    line = arrived_line("I", 10)
    basis = prepare_receipt_basis("R", arrived_qty: 10, pass_qty: 7)
    { "inbound-orders" => inbound_input, "inspections" => inspection_input(line), "receipts" => receipt_input(basis) }.each do |path, input|
      with = ->(unit) { input.merge("lines" => input["lines"].map { |row| row.merge("source_unit" => unit) }) }
      send_proposal(path, with.("상자"), tag: path)
      assert_equal [422, "UNIT_MISMATCH"], [response.status, error_code], path
      send_proposal(path, with.("EA"), tag: path)
      assert_response :created, path
    end
    assert_equal 3, table_count("llm_proposal")
  end

  test "T01 a summary has at most 20 rows of a list and says when there are more" do
    body = send_proposal("inbound-orders", inbound_input(lines: Array.new(21) { { "product_id" => 1, "plan_base_qty" => 1 } }))
    assert_equal [21, 20, true, [{ "unit" => "EA", "added" => "21.000" }]], [body["summary"]["line_count"], body["summary"]["lines"].size, *body["summary"].values_at("more_lines", "totals")]
    body = send_proposal("inbound-orders", inbound_input(doc_no: "B", lines: Array.new(20) { { "product_id" => 1, "plan_base_qty" => 1 } }), tag: "2")
    assert_equal [20, false], [body["summary"]["lines"].size, body["summary"].key?("more_lines")]
  end

  test "T09 inbound candidates: an exact product code or supplier name only, never a list" do
    exec("INSERT INTO product(product_id,product_code,base_uom,name) VALUES (2,'NB010','BOX','상자')")
    body = read("inbound-candidates", { product_code: "NB01" })
    assert_equal({ "business_day" => BUSINESS_DAY, "products" => [{ "product_id" => 1, "product_code" => "NB01", "product_name" => "노트북", "unit" => "EA" }], "source_parties" => [] },
                 body.slice("business_day", "products", "source_parties"))
    assert_equal [{ "source_party_id" => 3, "source_party_name" => "공급업체" }], read("inbound-candidates", { source_party_name: "공급업체" })["source_parties"]
    assert_equal [[], []], read("inbound-candidates", { product_code: "nb0", source_party_name: "공급" }).values_at("products", "source_parties")
    assert_equal [[], []], read("inbound-candidates", { product_code: "%", source_party_name: "%" }).values_at("products", "source_parties")
    read("inbound-candidates")
    assert_response :bad_request
  end

  test "DAY-01 with no open business day a new proposal and the candidates that show the day answer PERIOD_MISSING, and a stored one stays readable" do
    id = send_proposal("inbound-orders", inbound_input)["proposal_id"]
    Rails.configuration.x.wms.business_day_provider = -> {}
    send_proposal("inbound-orders", inbound_input(doc_no: "B"), tag: "2")
    assert_equal [422, "PERIOD_MISSING"], [response.status, error_code]
    read("inbound-candidates", { product_code: "NB01" })
    assert_equal [422, "PERIOD_MISSING"], [response.status, error_code]
    view = Wms::ProposalQuery.detail(Wms::Sql.one("SELECT * FROM llm_proposal WHERE proposal_id=?", id))
    assert_equal ["PENDING", false], view.values_at(:status, :confirmable)
    assert_predicate view[:changes], :any?
  end

  test "T09 inspection candidates: what is still open and the next portion, page by page" do
    line = arrived_line("I", 10)
    engine_issue("INSPECTION_REGISTER", "P1", [{ arrival_line_id: line, portion_no: 1, pass_qty: 2, fail_qty: "1.5" }])
    engine_issue("INSPECTION_REGISTER", "P4", [{ arrival_line_id: line, portion_no: 4, pass_qty: 1, fail_qty: 0 }])
    exec("UPDATE inspection SET status='CANCELLED' WHERE portion_no=4")
    body = read("inspection-candidates", { doc_no: "AL-I" })
    assert_equal [{ "arrival_line_id" => line, "line_no" => 1, "product_code" => "NB01", "product_name" => "노트북", "unit" => "EA", "lot_no" => "LOT001",
                    "arrived" => "10.000", "prior" => "3.500", "next_portion_no" => 5, "remaining" => "6.500" }], body["lines"]
    row = publish("INSPECTION_REGISTER", inspection_input(line, pass: "6.5", fail: "0", portion: 5))
    confirm(row)
    assert_empty read("inspection-candidates", { doc_no: "AL-I" })["lines"]
    engine_issue("ARRIVAL_REGISTER", "MANY", Array.new(21) { { inbound_line_id: @plan_line, actual_product_id: 1, lot_id: nil, arrived_base_qty: 1 } }, doc_no: "MANY", dock_location_id: 1)
    first = read("inspection-candidates", { doc_no: "MANY" })
    rest = read("inspection-candidates", { doc_no: "MANY", after_line_no: first["next_after_line_no"] })
    assert_equal [(1..20).to_a, 20, [21], nil], [first["lines"].pluck("line_no"), first["next_after_line_no"], rest["lines"].pluck("line_no"), rest["next_after_line_no"]]
  end

  test "T09 receipt candidates: passed quantity that is not received yet, page by page" do
    basis = prepare_receipt_basis("R", arrived_qty: 10, pass_qty: 7)
    confirm(publish("RECEIPT_CONFIRM", receipt_input(basis)))
    body = read("receipt-candidates", { doc_no: "AR" })
    assert_equal BUSINESS_DAY, body["effective_date"]
    assert_equal [{ "arrival_line_id" => basis[:arrival_line_id], "line_no" => 1, "product_code" => "NB01", "product_name" => "노트북", "unit" => "EA", "lot_no" => nil,
                    "inspection_id" => basis[:inspection_id], "portion_no" => 1, "plan_doc_no" => "PR", "passed" => "7.000", "prior" => "4.000", "remaining" => "3.000" }], body["inspections"]
    confirm(publish("RECEIPT_CONFIRM", receipt_input(basis, qty: "3", source_id: "SLIP-2")))
    assert_empty read("receipt-candidates", { doc_no: "AR" })["inspections"]
    failed = prepare_receipt_basis("F", arrived_qty: 5, pass_qty: 0)
    assert_empty read("receipt-candidates", { doc_no: "AF" })["inspections"], failed.inspect
    cancelled = prepare_receipt_basis("C", arrived_qty: 5)
    exec("UPDATE inspection SET status='CANCELLED' WHERE inspection_id=#{cancelled[:inspection_id]}")
    assert_empty read("receipt-candidates", { doc_no: "AC" })["inspections"]
    many = prepare_receipt_bases("M", [1] * 21).pluck(:inspection_id)
    first = read("receipt-candidates", { doc_no: "AM" })
    rest = read("receipt-candidates", { doc_no: "AM", after_inspection_id: first["next_after_inspection_id"] })
    assert_equal [many.first(20), many.last(1), nil], [first["inspections"].pluck("inspection_id"), rest["inspections"].pluck("inspection_id"), rest["next_after_inspection_id"]]
  end

  READS = { "inbound-candidates" => [{ product_code: "NB01" }, "INBOUND_CANDIDATES"], "inspection-candidates" => [{ doc_no: "AR" }, "INSPECTION_CANDIDATES"],
            "receipt-candidates" => [{ doc_no: "AR" }, "RECEIPT_CANDIDATES"] }.freeze

  test "T17 a viewer reads none of them, and each refusal is one audit row; a read changes nothing" do
    prepare_receipt_basis("R", arrived_qty: 10)
    before = snapshot
    READS.each { |path, (query, _)| read(path, query).tap { assert_response :ok, path } }
    assert_equal before, snapshot
    READS.each do |path, (query, action)|
      read(path, query, name: "demo-viewer")
      assert_equal [403, "DENIED", action], [response.status, error_code, audits("DENIED").last[:action_code]]
    end
    assert_equal 3, audits("DENIED").size
    revoke!("demo-operator", "RECEIVER")
    READS.each { |path, (query, _)| read(path, query).tap { assert_response(path.start_with?("receipt") ? :forbidden : :ok, path) } }
  end

  test "T17 a document of another owner or warehouse is the same 404 as none, and its lines are never mixed in" do
    basis = prepare_receipt_basis("R", arrived_qty: 10)
    exec("INSERT INTO arrival_line(arrival_line_id,arrival_id,line_no,owner_id,actual_product_id,arrived_base_qty) SELECT 9001,arrival_id,99,2,1,5 FROM arrival_line WHERE arrival_line_id=#{basis[:arrival_line_id]}")
    exec("INSERT INTO arrival(arrival_id,warehouse_id,dock_location_id,doc_no) VALUES (9100,1,1,'THEIRS')")
    exec("INSERT INTO arrival_line(arrival_line_id,arrival_id,line_no,owner_id,actual_product_id,arrived_base_qty) VALUES (9101,9100,1,2,1,5)")
    %w[inspection-candidates receipt-candidates].each do |path|
      bodies = %w[THEIRS NOTHING].map { |doc| read(path, { doc_no: doc }).tap { assert_response :not_found } }
      assert_equal 1, bodies.uniq.size
      refute_includes read(path, { doc_no: "AR" }).to_json, "9001"
    end
    assert_nil Wms::InboundCandidates.receipt(warehouse_id: 2, owner_id: 1, doc_no: "AR")
  end

  test "OPEN-02 a receipt proposal answers a line of another owner exactly like a missing one" do
    db = ActiveRecord::Base.connection
    mine, other = prepare_receipt_basis("H", arrived_qty: 10), prepare_receipt_basis("O", arrived_qty: 10)
    db.execute("INSERT OR IGNORE INTO party(party_id) VALUES (2)")
    db.execute("UPDATE arrival_line SET owner_id=2 WHERE arrival_line_id=#{other[:arrival_line_id]}")
    rows = [other, { arrival_line_id: 999_999, inspection_id: 999_999 }].map { |basis| receipt_input(basis)["lines"].first }
    own = receipt_input(mine)["lines"].first
    [->(row) { [row] }, ->(row) { [own, row] }, ->(row) { [row, rows.last] }].each_with_index do |lines, i|
      foreign, missing = rows.map.with_index do |row, j|
        post "/api/v1/mcp/proposals/receipts", params: JSON.generate(submission_id: "h-#{i}-#{j}", input: receipt_input(mine).merge("lines" => lines.(row))),
             headers: bearer("demo-operator").merge("Content-Type" => "application/json")
        [response.status, response.body]
      end
      assert_equal 404, missing.first, missing.last
      assert_equal missing, foreign, i
    end
    assert_equal 2, audits("DENIED").size # with a missing line in the same document no permission is judged
    assert_equal 0, table_count("llm_proposal")
  end

  test "T09 bad queries are 400; the paths need the token and the switch; the values are not in the log" do
    { ["inspection-candidates", {}] => "DOC_NO", ["receipt-candidates", { doc_no: "a b" }] => "DOC_NO", ["receipt-candidates", { doc_no: "A", limit: 5 }] => "UNKNOWN_PARAM",
      ["inbound-candidates", { product_code: "x" * 121 }] => "TEXT", ["inspection-candidates", { doc_no: "A", after_line_no: "x" }] => "ID" }.each do |(path, query), code|
      read(path, query)
      assert_equal [400, code], [response.status, error_code], [path, query].inspect
    end
    log = StringIO.new
    Rails.logger.broadcast_to(extra = ActiveSupport::Logger.new(log, level: Logger::INFO))
    read("inbound-candidates", { product_code: "SECRET-SKU", source_party_name: "SECRET-NAME" })
    Rails.logger.stop_broadcasting_to(extra)
    refute_includes log.string, "SECRET"
    READS.each_key { |path| get("#{ROOT}/#{path}").then { assert_response :unauthorized } }
    configure_wms(llm_propose: false)
    READS.each { |path, (query, _)| read(path, query).tap { assert_response :not_found } }
  end
end
