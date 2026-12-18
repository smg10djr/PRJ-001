require "minitest/autorun"
require "tmpdir"
require_relative "full_setup"
require_relative "sql_measurement"

class SqlMeasurementTest < Minitest::Test
  include FullSetup
  def setup
    boot_lab
    @meter = MeasuredFullLab.new
  end

  def test_sv_t01_01_phase_totals
    @meter.run
    totals = @meter.totals(:phase)
    assert_equal %w[CHECK FINAL PRE TX], totals.keys.sort
    assert_equal @meter.events.size, totals.values.sum { |v| v[:count] }
  end

  def test_sv_t01_02_steps
    (0..20).each do |n|
      before = @meter.events.size
      @meter.run(n)
      assert_equal @meter.events.size - before, @meter.totals(:step).fetch(n)[:count]
    end
  end

  def test_sv_t01_03_files
    @meter.run
    Dir.mktmpdir do |dir|
      @meter.write(dir)
      read = ->(name) { File.readlines(File.join(dir, "#{name}.jsonl")).map { |line| JSON.parse(line) } }
      business, checks = read.call("business"), read.call("checks")
      assert_equal %w[PRE TX], business.map { |r| r["phase"] }.uniq.sort
      assert_equal %w[CHECK FINAL], checks.map { |r| r["phase"] }.uniq.sort
      assert_equal (1..@meter.events.size).to_a, (business + checks).map { |r| r["sequence"] }.sort
    end
  end

  def test_sv_t01_04_independent_stream
    expected = []
    observer = lambda do |*, p|
      expected << MeasuredFullLab.template(p[:sql]) unless p[:name] == "SCHEMA" || p[:sql].match?(/\A\s*SHOW\b/i)
    end
    ActiveSupport::Notifications.subscribed(observer, "sql.active_record") { @meter.run }
    assert_equal expected, @meter.events.map { |r| r[:sql] }
  end

  def test_sv_t01_05_initial
    @meter.run(0)
    assert_equal [[0, "CHECK"]], @meter.events.map { |r| r.values_at(:step, :phase) }.uniq
  end

  def test_sv_t01_06_full
    @meter.run
    assert_equal (0..20).to_a, @meter.totals(:step).keys
    assert_equal 30, @meter.totals(:phase)["FINAL"][:count]
    assert_equal [28, 78], [@meter.tables.size, @meter.tables.values.sum]
  end

  def test_sv_t01_07_partial
    @meter.run(4)
    assert_equal (0..4).to_a, @meter.totals(:step).keys
    refute_includes @meter.totals(:phase), "FINAL"
  end

  def test_sv_t01_08_rollback
    @meter.run(3)
    def @meter.step(n, **extra)
      super(n, **extra, confirmed_qty: 10000)
    end
    assert_raises(BusinessEngine::Error) { @meter.run(4) }
    assert_equal ["TX", "ROLLBACK"], @meter.events.last.values_at(:phase, :kind)
  end

  def test_sv_t01_09_repeat
    @meter.run(0)
    size = @meter.events.size
    other = MeasuredFullLab.new.run(0)
    assert_equal size, other.events.size
    assert_equal size, @meter.events.size
    refute_equal @meter.run_id, other.run_id
  end

  def test_sv_t01_10_exception_cleanup
    def @meter.compare_step(n)
      super
      ActiveRecord::Base.connection.execute("SELECT * FROM missing_test_table")
    end
    listeners = -> { ActiveSupport::Notifications.notifier.listeners_for("sql.active_record").size }
    before = listeners.call
    assert_raises(ActiveRecord::StatementInvalid) { @meter.run(0) }
    refute @meter.events.last[:success]
    assert_equal before, listeners.call
  end

  def test_sv_t01_11_equivalent
    @lab.run
    boot_trace, tables = @lab.trace, @lab.tables
    boot_lab
    @meter.run
    assert_equal boot_trace, @meter.trace
    assert_equal tables, @meter.tables
  end

  def test_sv_t01_12_legacy
    @meter.run(1)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "legacy.log")
      @meter.write_legacy(path)
      lines = File.readlines(path)
      assert_equal 2, lines.grep(/^-- STEP/).size
      assert_equal @meter.events.size, lines.grep(/^\[\d+\.\d+ms\] /).size
    end
  end

  def test_sv_t01_13_disabled
    ActiveSupport::Notifications.stub(:subscribed, ->(*) { flunk "unexpected subscription" }) { @lab.run(0) }
    assert_instance_of FullLab, @lab
  end

  def test_sv_t01_14_masking
    @meter.run(0)
    assert_equal "SELECT ?, ?", MeasuredFullLab.template("SELECT 'private''token', 123456")
    assert_equal "[REDACTED]", MeasuredFullLab.template("SELECT $tag1$private$tag1$")
    refute @meter.events.any? { |r| r.key?(:binds) || r.key?(:type_casted_binds) }
  end

  # SV-T01-15: 세이브포인트 롤백은 TX를 닫지 않고, COMMIT 뒤에는 업무 SQL이 없다(PRE는 순수 BEGIN 전 조회).
  def test_sv_t01_15_transaction_boundaries
    refute MeasuredFullLab.transaction_end?("ROLLBACK TO SAVEPOINT active_record_1")
    refute MeasuredFullLab.transaction_end?("RELEASE SAVEPOINT active_record_1")
    %w[COMMIT ROLLBACK END].each { |sql| assert MeasuredFullLab.transaction_end?(sql), sql }
    @meter.run
    @meter.events.group_by { |r| r[:step] }.each do |n, rows|
      business = rows.reject { |r| %w[CHECK FINAL].include?(r[:phase]) }
      next if business.empty?
      assert_equal "BEGIN", business.find { |r| r[:phase] == "TX" }[:kind], "STEP #{n}"
      assert_equal "TX", business.last[:phase], "STEP #{n}: business SQL after COMMIT"
      assert_equal "COMMIT", business.last[:kind], "STEP #{n}"
    end
  end
end
