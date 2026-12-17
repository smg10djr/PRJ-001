require "test_helper"

class Wms::Auth::SmokeTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include AuthSupport

  test "bootstrap, user, grant and audit are consistent" do
    setup_auth!
    u = make_user("alice", "RECEIVER")
    assert_operator u, :>, @admin
    assert_auth_clean
    assert_equal 1, audit_rows("BOOTSTRAP").size
  end
end
