# P07-C (independent review of PR 28, L-1 and L-2), run in the SQLite job through test/a7_test.rb:
#   L-1  bin/check.rb: a suite named with --only that needs a missing environment variable FAILS (CI's PostgreSQL job
#        must not pass on a skip), and the closing line names only what actually ran.
#   L-2  the SQLite >= 3.39 guard (IS NOT DISTINCT FROM) refuses an older SQLite. It also runs in the PostgreSQL suite
#        (test_pg/pg03_schema_test.rb); here it runs where the guard matters, on SQLite.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "rbconfig"
require "active_record"
require_relative "../lib/business_engine"

class HarnessGuardTest < Minitest::Test
  CHECK = File.expand_path("../bin/check.rb", __dir__)
  VAR = "PRJ001_HARNESS_TEST_VAR"

  # check.rb with a temporary harness.yml holding two trivial suites; returns [output, exit status].
  def check(*args, env_value: nil)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "harness.yml"), <<~YAML)
        suites:
          - id: plain_suite
            label: needs nothing
            dir: #{dir}
            command: ["ruby", "-e", "exit 0"]
          - id: env_suite
            label: needs #{VAR}
            dir: #{dir}
            requires_env: #{VAR}
            command: ["ruby", "-e", "exit(ENV['#{VAR}'] ? 0 : 3)"]
      YAML
      env = { "PRJ001_HARNESS" => File.join(dir, "harness.yml"), VAR => env_value }
      out, status = Open3.capture2e(env, RbConfig.ruby, CHECK, *args)
      [out, status.exitstatus]
    end
  end

  def test_only_with_missing_env_fails
    out, code = check("--only", "env_suite")
    assert_equal 1, code, out
    assert_match(/^FAIL\s+env_suite .*#{VAR} not set but --only asked for env_suite/, out)
    assert_match(/CHECK FAIL: env_suite/, out)
  end

  def test_only_with_env_set_runs_and_names_it
    out, code = check("--only", "env_suite", env_value: "x")
    assert_equal 0, code, out
    assert_match(/PostgreSQL suites \(env_suite\) passed/, out)
    assert_match(/SQLite steps did not run\./, out)
    refute_match(/SQLite steps \(/, out)
  end

  def test_only_plain_suite_says_postgresql_not_run
    out, code = check("--only", "plain_suite")
    assert_equal 0, code, out
    assert_match(/SQLite steps \(plain_suite\) passed\. PostgreSQL not run/, out)
  end

  Fake = Struct.new(:adapter_name, :database_version)
  def version(text) = ActiveRecord::ConnectionAdapters::AbstractAdapter::Version.new(text)

  def test_sqlite_minimum_version_guard
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    real = ActiveRecord::Base.connection
    assert_operator real.database_version, :>=, BusinessEngine::SQLITE_MIN_VERSION
    assert BusinessEngine.lab_database?(real)
    refute BusinessEngine.lab_database?(Fake.new("SQLite", version("3.38.5")))
    assert BusinessEngine.lab_database?(Fake.new("SQLite", version("3.39.0")))
    refute BusinessEngine.lab_database?(Fake.new("Mysql2", version("8.0.0")))
  ensure
    ActiveRecord::Base.connection_pool.disconnect!
  end
end
