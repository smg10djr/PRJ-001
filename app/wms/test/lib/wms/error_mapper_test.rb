require "test_helper"

# E4: one table turns engine reasons into statuses. Plain unit tests, no database needed.
class Wms::ErrorMapperTest < ActiveSupport::TestCase
  def map(error, **kw) = Wms::ErrorMapper.call(error, **kw)

  test "engine reasons map to the documented statuses" do
    {
      "FIELDS" => 400, "PRECISION" => 400, "DENIED" => 403, "NOT_FOUND" => 404,
      "REQUEST_CONFLICT" => 409, "DUPLICATE_EVENT" => 409, "PASS_LIMIT" => 422, "CLOSED" => 422,
      "PERIOD_MISMATCH" => 422, "OUTER_TRANSACTION" => 500, "DB_ERROR" => 500
    }.each do |code, status|
      result = map(BusinessEngine::Error.new(code))
      assert_equal [status, code], [result.status, result.code], code
    end
  end

  test "the engine's own consistency failures answer 500 with one fixed code" do
    Wms::ErrorMapper::INTERNAL.each do |code|
      result = map(BusinessEngine::Error.new(code))
      assert_equal [500, "ENGINE_INVARIANT"], [result.status, result.code], code
    end
  end

  # Every reason the receipt document itself can raise must be listed, so a new reason added to
  # the engine cannot silently fall through to the default.
  test "every reason in receipt_document.rb is mapped" do
    source = File.read(Rails.root.join("..", "prj001", "lib", "receipt_document.rb"), encoding: "UTF-8")
    codes = source.lines.flat_map do |line|
      if line.include?("guard(")
        [line[/"([A-Z][A-Z_]+)"\)\s*(?:if .*)?\z/, 1]]
      elsif line.include?("raise ")
        line.scan(/"([A-Z][A-Z_]+)"/).flatten
      else
        []
      end
    end.compact.uniq

    assert_operator codes.size, :>=, 15, "the scan should find the reasons (found #{codes.inspect})"
    unmapped = codes - Wms::ErrorMapper::STATUS.keys - Wms::ErrorMapper::INTERNAL
    assert_empty unmapped
  end

  test "a reason that is not listed is still a 422 with its own code" do
    result = map(BusinessEngine::Error.new("SOMETHING_NEW"))
    assert_equal [422, "SOMETHING_NEW"], [result.status, result.code]
  end

  test "a line error keeps its line number" do
    result = map(BusinessEngine::ReceiptDocument::LineError.new("PASS_LIMIT", 3))
    assert_equal [422, "PASS_LIMIT", 3], [result.status, result.code, result.line_no]
  end

  test "RecordNotFound is 404 and other database errors are 500" do
    assert_equal [404, "NOT_FOUND"], map(ActiveRecord::RecordNotFound.new("x")).then { |r| [r.status, r.code] }
    assert_equal [500, "DB_ERROR"], map(ActiveRecord::StatementInvalid.new("x")).then { |r| [r.status, r.code] }
  end

  test "BUSY is found through the cause chain, also behind an engine error" do
    inner = SQLite3::BusyException.new("database is locked")
    wrapped = BusinessEngine::ReceiptDocument::LineError.new("DB_ERROR", 1)
    wrapped.define_singleton_method(:cause) { inner }

    result = map(wrapped)
    assert_equal [503, "BUSY"], [result.status, result.code]
  end

  # P09-03 (API contract 7): the evidence codes, written by hand from the contract table.
  test "P09-03 evidence reasons map to the contract statuses and codes" do
    {
      "EVIDENCE_PURPOSE" => [400, "EVIDENCE_PURPOSE"], "EVIDENCE_REF" => [400, "EVIDENCE_REF"], "REASON" => [400, "REASON"],
      "KIND" => [400, "KIND"], "LIMIT" => [400, "LIMIT"], "ID" => [400, "ID"], "PRECISION" => [400, "PRECISION"],
      "DENIED" => [403, "DENIED"], "SELF_APPROVAL" => [403, "SELF_APPROVAL"],
      "EVIDENCE_REQUIRED" => [404, "NOT_FOUND"],
      "EVIDENCE_SOURCE_CONFLICT" => [409, "EVIDENCE_SOURCE_CONFLICT"], "EVIDENCE_STATE" => [409, "EVIDENCE_STATE"],
      "NOT_OPEN_SHORTAGE" => [422, "NOT_OPEN_SHORTAGE"], "CHECK_BASIS" => [422, "CHECK_BASIS"], "FAIL_LIMIT" => [422, "FAIL_LIMIT"],
      "EVIDENCE_QTY" => [422, "EVIDENCE_QTY"], "EVIDENCE_NO_BASIS" => [422, "EVIDENCE_NO_BASIS"],
      "EVIDENCE_ID_COLLISION" => [500, "ENGINE_INVARIANT"], "OUTER_TRANSACTION" => [500, "OUTER_TRANSACTION"]
    }.each do |code, expected|
      result = map(BusinessEngine::Error.new(code))
      assert_equal expected, [result.status, result.code], code
    end
  end

  test "P09-03 a ServiceError is classified; an unknown one is a fixed 500 that names nothing" do
    assert_equal [400, "REASON"], map(Wms::ServiceError.new("REASON")).then { |r| [r.status, r.code] }
    assert_equal [403, "SELF_APPROVAL"], map(Wms::ServiceError.new("SELF_APPROVAL")).then { |r| [r.status, r.code] }
    assert_equal [500, "ENGINE_INVARIANT"], map(Wms::ServiceError.new("USER_EXISTS")).then { |r| [r.status, r.code] }
  end

  test "P09-03 the evidence codes are server faults or business answers in the ops classification" do
    assert_equal true, Wms::ErrorMapper.system_code?("EVIDENCE_ID_COLLISION")
    %w[EVIDENCE_STATE EVIDENCE_SOURCE_CONFLICT NOT_OPEN_SHORTAGE EVIDENCE_REQUIRED SELF_APPROVAL].each do |code|
      assert_equal false, Wms::ErrorMapper.system_code?(code), code
    end
  end

  test "P09-03 mapping the new codes leaves the earlier codes alone" do
    {
      "FIELDS" => 400, "DENIED" => 403, "NOT_FOUND" => 404, "REQUEST_CONFLICT" => 409, "PASS_LIMIT" => 422, "SCOPE" => 403,
      "DOC_NO" => 400, "PERIOD_MISMATCH" => 422, "DB_ERROR" => 500
    }.each { |code, status| assert_equal [status, code], map(BusinessEngine::Error.new(code)).then { |r| [r.status, r.code] }, code }
    assert_equal [409, "SOURCE_CONFLICT"], map(BusinessEngine::Error.new("DUPLICATE_EVENT"), mode: "user").then { |r| [r.status, r.code] }
  end

  test "P09-02 L1 a number of another pair is a missing number in user mode only" do
    assert_equal [404, "NOT_FOUND"], map(BusinessEngine::Error.new("SCOPE"), mode: "user").then { |r| [r.status, r.code] }
    assert_equal [403, "SCOPE"], map(BusinessEngine::Error.new("SCOPE"), mode: "legacy").then { |r| [r.status, r.code] }
  end
  test "IN05-50 the check codes the P09-05 commands can reach answer 500, the two stale codes 409" do
    %w[UNEXPECTED_LEDGER TXN HISTORY RIGHTS RIGHTS_ONLY DUAL_DELTA MISSING_DUAL_LEG PICK_ALLOCATION PICK_ARGUMENT
       PICK_COMPLETED_MISMATCH PICK_HISTORY PICK_TOTALS TASK TRANSFER SHIPMENT SHIP_HISTORY SHIP_TOTAL SLICE_CLAIMS
       STAGE_DRIFT USE_SUM HOLD_LINK HOLD_POSTING PHYSICAL_CHANGE DISPOSAL_LEG].each do |code|
      assert_equal [500, "ENGINE_INVARIANT", nil], map(BusinessEngine::Error.new(code)).to_a, code
      assert Wms::ErrorMapper.system_code?(code), code
    end
    %w[STALE_TASK STALE_HOLD].each { |code| assert_equal [409, code, nil], map(BusinessEngine::Error.new(code)).to_a }
  end

end
