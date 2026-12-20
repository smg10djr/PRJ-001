require "test_helper"

# Review P09-04 R-06: Wms::Sql.insert must return the id of its own INSERT, also inside an Active Record query cache scope.
class Wms::SqlInsertTest < ActiveSupport::TestCase
  include WmsTestDatabase

  test "insert returns each new id inside a query cache scope" do
    ids = ActiveRecord::Base.cache do
      [Wms::Sql.insert("party", party_id: 91), Wms::Sql.insert("party", party_id: 92)]
    end
    assert_equal [91, 92], ids
  end

  test "insert returns the new id without a query cache scope" do
    assert_equal [94, 95], [Wms::Sql.insert("party", party_id: 94), Wms::Sql.insert("party", party_id: 95)]
  end
end
