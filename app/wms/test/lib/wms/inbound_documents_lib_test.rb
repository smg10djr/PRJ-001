require "test_helper"

# P09-02 pieces that need no database: the allow list, the error table, the routes, the role table (IN02-10, IN02-14).
class Wms::InboundDocumentsLibTest < ActionDispatch::IntegrationTest
  COMMANDS = %w[INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER CUSTODY_RETURN].freeze

  def map(error) = Wms::ErrorMapper.call(error, mode: "legacy")

  test "IN02-10 legacy allow list names exactly the receipt and the four document commands, per allowed pair" do
    configure = Rails.configuration.x.wms
    configure.allowed_scopes = "1:1"
    authorize = Wms::AccessPolicy.authorizer
    (COMMANDS + %w[RECEIPT_CONFIRM]).each do |code|
      assert_equal true, authorize.call(code, { warehouse_id: 1, owner_id: 1 }), code
      assert_equal false, authorize.call(code, { warehouse_id: 1, owner_id: 2 }), "#{code} other owner"
      assert_equal false, authorize.call(code, { warehouse_id: 2, owner_id: 1 }), "#{code} other warehouse"
    end
    %w[INBOUND_REVISE OUTBOUND_REGISTER PICK_TASK_CREATE PUTAWAY_TASK_CREATE OUTBOUND_CHECK SHORTAGE_COUNT CHECK_DISPOSE].each do |code|
      assert_equal false, authorize.call(code, { warehouse_id: 1, owner_id: 1 }), "#{code} must stay refused"
    end
    assert_equal 5, Wms::AccessPolicy::ALLOWED_CODES.size
  ensure
    Rails.configuration.x.wms.allowed_scopes = ""
  end

  test "IN02-10 user mode roles: INBOUND takes plan, arrival and inspection; RETURNER takes the return; the table is unchanged" do
    assert_equal %w[INBOUND], Wms::Roles.roles_for("INBOUND_REGISTER")
    assert_equal %w[INBOUND], Wms::Roles.roles_for("ARRIVAL_REGISTER")
    assert_equal %w[INBOUND], Wms::Roles.roles_for("INSPECTION_REGISTER")
    assert_equal %w[RETURNER], Wms::Roles.roles_for("CUSTODY_RETURN")
    assert_equal %w[RECEIVER], Wms::Roles.roles_for("RECEIPT_CONFIRM")
    assert_equal "auth-v1:#{Digest::SHA256.hexdigest(JSON.generate(Wms::Roles::MAP))[0, 12]}", Wms::Roles::POLICY_VERSION
    assert_equal 20, Wms::Roles::MAP.size # ADR-DEV-034 added MASTER_MANAGER; SCN-02 added EXCEPTION_MANAGER; EXC-01 added ORDER_CANCELLER; MVP S2 added PUTAWAY, S3 OUTBOUND, PICKER and SHIPPER, S4 HOLDER, DAY-01 DAY_MANAGER
  end

  test "IN02-04 IN02-11 the reasons the four document commands can raise are mapped to the contract statuses" do
    {
      "FIELDS" => 400, "LINE_FIELDS" => 400, "KEY" => 400, "DOC_NO" => 400, "LINES" => 400, "ID" => 400, "RANGE" => 400,
      "DATE" => 400, "PRECISION" => 400, "QTY" => 400, "DENIED" => 403, "SCOPE" => 403,
      "REQUEST_CONFLICT" => 409, "INCOMPLETE" => 409,
      "PLAN_REQUIRED" => 422, "DOCK" => 422, "LOT" => 422, "PRODUCT_MISMATCH" => 422, "PLAN_LIMIT" => 422,
      "INSPECTION_LIMIT" => 422, "FAIL_LIMIT" => 422, "CUSTODY" => 422, "CLOSED" => 422, "PERIOD_MISMATCH" => 422,
      "PERIOD_MISSING" => 422, "PERIOD_AMBIGUOUS" => 422, "OUTER_TRANSACTION" => 500, "UNSUPPORTED_LAB_DATABASE" => 500
    }.each do |code, status|
      result = map(BusinessEngine::Error.new(code))
      assert_equal [status, code], [result.status, result.code], code
    end
    # the engine's own setup and consistency checks are never shown by name
    %w[RETURN_BALANCE PROFILE DOCUMENT TYPE HEADER WRITE_CONTRACT UNKNOWN_CODE UNAPPROVED ACTION].each do |code|
      result = map(BusinessEngine::Error.new(code))
      assert_equal [500, "ENGINE_INVARIANT"], [result.status, result.code], code
      assert Wms::ErrorMapper.system_code?(code), "#{code} is a system fault (D18)"
    end
    %w[PLAN_REQUIRED SCOPE DOCK PLAN_LIMIT DOCUMENT_CONFLICT].each { |code| assert_not Wms::ErrorMapper.system_code?(code), code }
  end

  test "IN02-05 only the identified document uniqueness rules are DOCUMENT_CONFLICT; every other unique violation stays DB_ERROR" do
    [
      "SQLite3::ConstraintException: UNIQUE constraint failed: inbound_order.warehouse_id, inbound_order.owner_id, inbound_order.doc_no",
      "SQLite3::ConstraintException: UNIQUE constraint failed: arrival.warehouse_id, arrival.doc_no",
      "SQLite3::ConstraintException: UNIQUE constraint failed: index 'uk_inspection_active'",
      "SQLite3::ConstraintException: UNIQUE constraint failed: inspection.arrival_line_id, inspection.portion_no, inspection.revision_no"
    ].each do |message|
      result = map(ActiveRecord::RecordNotUnique.new(message))
      assert_equal [409, "DOCUMENT_CONFLICT"], [result.status, result.code], message
      assert Wms::ErrorMapper.document_conflict?(ActiveRecord::RecordNotUnique.new(message))
    end
    [
      "SQLite3::ConstraintException: UNIQUE constraint failed: be_doc_request.source_system, be_doc_request.request_key",
      "SQLite3::ConstraintException: UNIQUE constraint failed: stock_slice.slice_id",
      "SQLite3::ConstraintException: UNIQUE constraint failed: arrival_line.arrival_id, arrival_line.line_no"
    ].each do |message|
      result = map(ActiveRecord::RecordNotUnique.new(message))
      assert_equal [500, "DB_ERROR"], [result.status, result.code], message
      assert_not Wms::ErrorMapper.document_conflict?(ActiveRecord::RecordNotUnique.new(message))
    end
    assert_not Wms::ErrorMapper.document_conflict?(ActiveRecord::StatementInvalid.new("UNIQUE constraint failed: arrival.warehouse_id, arrival.doc_no"))
  end

  # P09-03 adds exactly four fixed evidence routes (three POST, one GET). The exact inventory is still asserted, and the
  # only dynamic segment allowed is the evidence id of the two fixed approve and cancel paths: no segment picks a command.
  EVIDENCE_ROUTES = [["POST", "/api/v1/count-evidences"], ["POST", "/api/v1/count-evidences/:id/approve"],
                     ["POST", "/api/v1/count-evidences/:id/cancel"], ["GET", "/api/v1/audit-events"]].freeze
  # P09-04 (Q1-A) adds exactly three fixed read paths, all GET. The inventory stays exact: nothing else may appear.
  READ_ROUTES = [["GET", "/api/v1/stock-availability"], ["GET", "/api/v1/stock-slices"], ["GET", "/api/v1/count-evidences"]].freeze
  # LLM-01 (ADR-DEV-025) adds exactly two proposal paths. The path fixes the proposed command; the id names a proposal.
  # LLM-04 adds one fixed POST path for each of the other three proposed commands.
  PROPOSAL_ROUTES = [*%w[inbound-orders arrivals inspections receipts].map { |name| ["POST", "/api/v1/mcp/proposals/#{name}"] }, ["GET", "/api/v1/mcp/proposals/:id"]].freeze
  # LLM-03 adds exactly five fixed read paths for the MCP tools and LLM-04 three more, all GET. ONT-06 adds two.
  MCP_READ_ROUTES = %w[stock-slices stock-availability audit-events arrival-candidates inbound-candidates inspection-candidates receipt-candidates menus work-brief ontology-map ontology-query].map { |name| ["GET", "/api/v1/mcp/#{name}"] }.freeze

  test "IN02-11 exactly four new POST routes exist; no other verb, no dynamic command or action path" do
    routes = Rails.application.routes.routes.map { |r| [r.verb, r.path.spec.to_s.sub("(.:format)", "")] }
    api = routes.select { |_v, path| path.start_with?("/api") }
    assert_equal [["POST", "/api/v1/receipts"], ["POST", "/api/v1/inbound-orders"], ["POST", "/api/v1/arrivals"],
                  ["POST", "/api/v1/inbound-inspections"], ["POST", "/api/v1/custody-returns"], *EVIDENCE_ROUTES, *READ_ROUTES,
                  *PROPOSAL_ROUTES, *MCP_READ_ROUTES,
                  # P09-05 (ADR-DEV-031)
                  *%w[putaway-tasks putaways outbound-orders reservations allocations pick-tasks picks outbound-checks shipments
                      stock-holds hold-releases].map { |name| ["POST", "/api/v1/#{name}"] }].sort, api.sort
    assert api.none? { |_v, path| path.include?("*") }, "no wildcard route"
    assert_equal [["GET", "/api/v1/mcp/proposals/:id"], ["POST", "/api/v1/count-evidences/:id/approve"], ["POST", "/api/v1/count-evidences/:id/cancel"]],
                 api.select { |_v, path| path.include?(":") }.sort, "no dynamic segment may pick a command"
    controllers = { "/api/v1/inbound-orders" => Api::V1::InboundOrdersController, "/api/v1/arrivals" => Api::V1::ArrivalsController,
                    "/api/v1/inbound-inspections" => Api::V1::InboundInspectionsController,
                    "/api/v1/custody-returns" => Api::V1::CustodyReturnsController }
    gateway = { Api::V1::InboundOrdersController => :inbound_register, Api::V1::ArrivalsController => :arrival_register,
                Api::V1::InboundInspectionsController => :inspection_register, Api::V1::CustodyReturnsController => :custody_return }
    controllers.each_value do |klass|
      assert_equal gateway.fetch(klass), klass::GATEWAY_METHOD
      assert_equal [:create], %i[create index show update destroy].select { |m| klass.public_method_defined?(m) }
    end
  end

  test "IN02-11 the gateway entries fix the command name; nothing takes it from a request" do
    Rails.configuration.x.wms.business_day_provider, saved = -> { "2026-12-15" }, Rails.configuration.x.wms.business_day_provider # this class has no engine tables
    seen = []
    capture = lambda do |code, _input, **_kw|
      seen << code
      {}
    end
    Rails.configuration.x.wms.allowed_scopes = "1:1"
    BusinessEngine::Executor.stub(:call, capture) do
      Wms::EngineGateway.inbound_register({})
      Wms::EngineGateway.arrival_register({})
      Wms::EngineGateway.inspection_register({})
      Wms::EngineGateway.custody_return({})
    end
    assert_equal COMMANDS, seen
  ensure
    Rails.configuration.x.wms.allowed_scopes = ""
    Rails.configuration.x.wms.business_day_provider = saved
  end
end
