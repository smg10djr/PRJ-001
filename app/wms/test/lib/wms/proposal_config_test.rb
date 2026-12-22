require "test_helper"
require "open3"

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

  test "a raw token written by mistake is not repeated in the boot error" do
    error = refused(tokens: "RAW-TOKEN-VALUE")
    assert_nil error.cause
    refute_includes error.full_message, "RAW-TOKEN-VALUE"
  end

  # The initializer itself, in a server process of its own. No table is read.
  test "a real boot turns the feature on at log level info, and a bad setting stops it" do
    env = { "RAILS_ENV" => "development", "WMS_AUTH_MODE" => "user", "WMS_DEV_LOGIN" => "1", "WMS_DEV_LOGIN_SECRET" => SecureRandom.hex(16),
            "WMS_LLM_PROPOSE" => "1", "WMS_LLM_TOKENS" => GOOD[:tokens], "DATABASE_URL" => nil }
    code = "c = Rails.configuration.x.wms; puts [c.llm_propose, c.llm_instance_id.size, c.verifier.class, Rails.logger.level].join(',')"
    run = ->(over) { Open3.capture2e(env.merge(over), RbConfig.ruby, "bin/rails", "runner", code, chdir: Rails.root.to_s) }
    out, status = run.({})
    assert status.success?, out
    assert_includes out, "true,36,Wms::DemoTokenVerifier,#{Logger::INFO}"
    out, status = run.({ "WMS_LLM_TOKENS" => "" })
    refute status.success?
    assert_includes out, "BootRefused"
  end

  test "production without any proposal setting boots" do
    assert_nil boot(env: "production", flag: nil, tokens: nil)
  end
end
