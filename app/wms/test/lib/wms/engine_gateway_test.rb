require "test_helper"

# E4: BUSY is retried a limited number of times with the same input. Business failures are not.
class Wms::EngineGatewayTest < ActiveSupport::TestCase
  include WmsTestDatabase

  INPUT = { request_key: "R-1", source_id: "R-1", effective_date: "2026-12-15", lines: [] }.freeze

  def busy_error
    ActiveRecord::StatementInvalid.new("database is locked").tap do |error|
      error.define_singleton_method(:cause) { SQLite3::BusyException.new("database is locked") }
    end
  end

  def recording_engine(failures:, error:)
    calls = []
    engine = lambda do |code, input, **options|
      calls << [code, input, options.keys.sort]
      raise error.call if calls.size <= failures

      { "receipt_id" => 1, "lines" => [] }
    end
    [calls, engine]
  end

  test "T09 BUSY twice then success: three calls, same input every time" do
    calls, engine = recording_engine(failures: 2, error: -> { busy_error })
    result = BusinessEngine::Executor.stub(:call, engine) { Wms::EngineGateway.receipt_confirm(INPUT) }

    assert_equal({ "receipt_id" => 1, "lines" => [] }, result)
    assert_equal 3, calls.size
    assert_equal [INPUT], calls.map { |_, input, _| input }.uniq
    assert_equal ["RECEIPT_CONFIRM"], calls.map(&:first).uniq
  end

  test "T09 BUSY every time stops after MAX_ATTEMPTS and raises the BUSY error" do
    calls, engine = recording_engine(failures: 99, error: -> { busy_error })
    assert_raises(ActiveRecord::StatementInvalid) do
      BusinessEngine::Executor.stub(:call, engine) { Wms::EngineGateway.receipt_confirm(INPUT) }
    end

    assert_equal Wms::EngineGateway::MAX_ATTEMPTS, calls.size
  end

  test "T09 a business rule failure is never retried" do
    calls, engine = recording_engine(failures: 99, error: -> { BusinessEngine::Error.new("PASS_LIMIT") })
    assert_raises(BusinessEngine::Error) do
      BusinessEngine::Executor.stub(:call, engine) { Wms::EngineGateway.receipt_confirm(INPUT) }
    end

    assert_equal 1, calls.size
  end

  test "E1 the engine always gets server built authorize and business_day" do
    calls, engine = recording_engine(failures: 0, error: -> {})
    BusinessEngine::Executor.stub(:call, engine) { Wms::EngineGateway.receipt_confirm(INPUT) }

    assert_equal [%i[authorize business_day]], calls.map { |_, _, keys| keys }
  end

  test "E1 a business_day inside the input never replaces the server's" do
    seen = nil
    engine = lambda do |_code, _input, **options|
      seen = options
      {}
    end
    BusinessEngine::Executor.stub(:call, engine) do
      Wms::EngineGateway.receipt_confirm(INPUT.merge(business_day: "2000-01-01", "business_day" => "2000-01-01"))
    end

    assert_equal BUSINESS_DAY, seen[:business_day]
  end

  test "DAY-01 the default business day is the earliest open day, not the calendar date" do
    configure_wms(business_day_provider: @saved_wms_config.fetch(:business_day_provider))
    assert_equal "2026-12-15", Wms::BusinessDay.current
    ActiveRecord::Base.connection.execute("INSERT INTO be_period VALUES('2026-12-16','OPEN')")
    travel_to(Time.utc(2026, 12, 20)) { assert_equal "2026-12-15", Wms::BusinessDay.current }
    ActiveRecord::Base.connection.execute("UPDATE be_period SET status='CLOSED' WHERE business_day='2026-12-15'")
    assert_equal "2026-12-16", Wms::BusinessDay.current
  end
end
