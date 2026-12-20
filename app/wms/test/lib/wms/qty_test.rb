require "test_helper"

# ADR-DEV-005 / API contract 2: the text form of quantities. No database.
class QtyTest < ActiveSupport::TestCase
  test "decimal values become three-digit strings without float noise" do
    { 12.5 => "12.500", 3 => "3.000", "0.1" => "0.100", 0.1 + 0.2 => "0.300", -3.25 => "-3.250", -0.0004 => "0.000",
      0 => "0.000", "999999999999.999" => "999999999999.999", 1e-05 => "0.000", 2.0005 => "2.001" }.each do |input, expected|
      assert_equal expected, Wms::Qty.text(input), input.inspect
    end
    assert_nil Wms::Qty.text(nil)
  end

  test "milli units become three-digit strings" do
    { 0 => "0.000", 7 => "0.007", 1000 => "1.000", 12_500 => "12.500", 999_999_999_999_999 => "999999999999.999",
      -1500 => "-1.500" }.each do |input, expected|
      assert_equal expected, Wms::Qty.milli_text(input), input.inspect
    end
    assert_nil Wms::Qty.milli_text(nil)
  end
end
