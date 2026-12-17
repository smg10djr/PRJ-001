require "test_helper"

# E1: the allow list is server configuration, and a typo allows less, never more.
class Wms::AccessPolicyTest < ActiveSupport::TestCase
  test "parses warehouse:owner pairs" do
    assert_equal [[1, 1], [1, 2]], Wms::AccessPolicy.parse("1:1, 1:2")
  end

  test "malformed entries are dropped" do
    assert_equal [[3, 4]], Wms::AccessPolicy.parse("x:1,1:,*,3:4,1:2:3")
    assert_empty Wms::AccessPolicy.parse(nil)
    assert_empty Wms::AccessPolicy.parse("")
  end

  test "only RECEIPT_CONFIRM inside an allowed pair passes" do
    Rails.configuration.x.wms.allowed_scopes = "1:1"
    authorize = Wms::AccessPolicy.authorizer
    assert_equal true, authorize.call("RECEIPT_CONFIRM", { warehouse_id: 1, owner_id: 1, product_id: 9 })
    assert_equal false, authorize.call("RECEIPT_CONFIRM", { warehouse_id: 1, owner_id: 2, product_id: 9 })
    assert_equal false, authorize.call("STOCK_HOLD", { warehouse_id: 1, owner_id: 1, product_id: 9 })
  ensure
    Rails.configuration.x.wms.allowed_scopes = ""
  end
end
