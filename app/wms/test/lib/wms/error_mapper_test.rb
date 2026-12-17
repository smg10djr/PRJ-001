require "test_helper"

# E4: one table turns engine reasons into statuses. Plain unit tests, no database needed.
class Wms::ErrorMapperTest < ActiveSupport::TestCase
  def map(error) = Wms::ErrorMapper.call(error)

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
end
