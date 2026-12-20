require "test_helper"

# IN04-L09 (boot refusal) and U04: configuration rules of the dev login. No database.
class DevLoginConfigTest < ActiveSupport::TestCase
  SECRET = "s" * 16

  def validate(**over)
    Wms::DevLogin.validate!(**{ enabled: true, env: "development", auth_mode: "user", secret: SECRET }.merge(over))
  end

  test "L09 a valid configuration passes" do
    assert_nil validate
  end

  test "U04 on in production refuses the boot" do
    assert_raises(Wms::DevLogin::BootRefused) { validate(env: "production") }
  end

  test "L09 on with legacy mode refuses the boot" do
    assert_raises(Wms::DevLogin::BootRefused) { validate(auth_mode: "legacy") }
  end

  test "L09 on with a short or blank secret refuses the boot" do
    assert_raises(Wms::DevLogin::BootRefused) { validate(secret: "s" * 15) }
    assert_raises(Wms::DevLogin::BootRefused) { validate(secret: "   ") }
    assert_raises(Wms::DevLogin::BootRefused) { validate(secret: nil) }
  end

  test "off never refuses, whatever the other settings" do
    assert_nil validate(enabled: false, env: "production", auth_mode: "legacy", secret: "")
  end

  test "loopback accepts 127.0.0.1 and ::1 only" do
    assert Wms::DevLogin.loopback?("127.0.0.1")
    assert Wms::DevLogin.loopback?("::1")
    refute Wms::DevLogin.loopback?("10.0.0.5")
    refute Wms::DevLogin.loopback?("192.168.0.2")
    refute Wms::DevLogin.loopback?("")
    refute Wms::DevLogin.loopback?("not-an-address")
  end
end
