require "test_helper"

# LLM-T07 and T12: the boot rules of the proposal feature (ADR-DEV-025). No database.
class Wms::ProposalConfigTest < ActiveSupport::TestCase
  HASH = Digest::SHA256.hexdigest("a").freeze
  GOOD = { flag: "1", tokens: JSON.generate("demo-operator" => HASH), env: "development", auth_mode: "user", dev_login: true, adapter: "sqlite3" }.freeze

  def boot(**over) = Wms::LlmPropose.boot(**GOOD.merge(over))
  def refused(**over) = assert_raises(Wms::LlmPropose::BootRefused, over.inspect) { boot(**over) }

  test "off by default, and only the value 1 turns it on" do
    [nil, "", "0", "true", "yes"].each { |flag| assert_nil boot(flag: flag, tokens: "") }
    assert_equal({ HASH => "demo-operator" }, boot)
    assert_equal false, Rails.configuration.x.wms.llm_propose
  end

  test "every dangerous setting stops the boot" do
    refused(env: "production")
    refused(env: "production", flag: nil) # tokens alone
    refused(env: "staging")
    refused(auth_mode: "legacy")
    refused(dev_login: false)
    refused(adapter: "postgresql")
  end

  test "a bad token map stops the boot" do
    [nil, "", "{}", "[]", "x", "null", '{"a":"short"}', %({"a":"#{HASH.upcase}"}), %({"":"#{HASH}"}), '{"a":1}',
     %({"a":"#{HASH}","b":"#{HASH}"}), %({"a":"#{HASH}","a":"#{'b' * 64}"})].each { |tokens| refused(tokens: tokens) }
  end

  test "production without any proposal setting boots" do
    assert_nil boot(env: "production", flag: nil, tokens: nil)
  end
end
