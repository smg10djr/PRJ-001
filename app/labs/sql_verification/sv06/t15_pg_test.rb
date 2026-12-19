# SV-06 D-2 (SV-T16): STALE_SCOPE on PostgreSQL with two real sessions (SV-05 §7.1 reproduced it on SQLite with a hook). The engine reads the
# scope, calls the authorization hook, then opens its transaction and re-reads the scope under row locks. A direct SQL change committed by ANOTHER
# session while the engine call waits inside that hook must make the call fail with a business reason and leave the six stock tables as they were
# right after the direct change. Needs DATABASE_URL (superuser). Run from app/prj001:
#   DATABASE_URL=postgres://postgres@localhost:5433/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv06/t15_pg_test.rb --seed 1234
# Ordering uses queues (no sleep decides a verdict). Engine, DDL and existing tests are unchanged.
require "minitest/autorun"
require_relative "../../../prj001/test_pg/pg_concurrency_support"
require_relative "../../../prj001/test/full_lab"
require_relative "recon06"

class Sv06T15Test < Minitest::Test
  include PgTestDatabase
  include PgConcurrency
  include BusinessEngine
  DAY = "2026-12-15"

  # Authorization hook that stops once, after the engine has read its scope and before it opens the transaction.
  class HookGate
    def initialize(allow) = (@allow = allow; @reached = Queue.new; @release = Queue.new; @first = true)
    def call(code, scope)
      if @first
        @first = false
        @reached << true
        @release.pop
      end
      @allow.call(code, scope)
    end

    def begin_attempt!(*) = nil
    def authorize_replay!(*) = nil
    def record_replay!(*) = nil
    def record_success!(*) = nil
    def wait_at_hook = Timeout.timeout(PgConcurrency::TIMEOUT) { @reached.pop }
    def release! = @release << :go
  end

  def setup
    super
    @db.execute("ALTER DATABASE #{@pg_db} SET lock_timeout = '#{TIMEOUT}s'")
    ActiveRecord::Base.connection_pool.disconnect!
    @db = ActiveRecord::Base.connection
    @old_lock = ENV["PRJ001_PERIOD_LOCK"]
    ENV["PRJ001_PERIOD_LOCK"] = "share"
  end

  def teardown
    ENV["PRJ001_PERIOD_LOCK"] = @old_lock
    super
  end

  def lab = @lab ||= FullLab.new
  def run_to(n) = (1..n).each { |i| lab.results[i] = lab.execute_step(i) }
  def allow = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 && s.fetch(:product_id, 1) == 1 }

  def second_owner!
    @db.execute("INSERT INTO party(party_id) VALUES (2) ON CONFLICT DO NOTHING")
    @db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id) VALUES (1,2,1) ON CONFLICT DO NOTHING")
  end

  # Path 1: PUTAWAY, the from-slice scope (A1). The scope read before the hook is {warehouse 1, owner 1, product 1}.
  def test_t16_01_putaway_from_slice_owner_changed_while_the_call_waits
    run_to(6)
    second_owner!
    tl = lab.results[6]["line_ids"].first
    c = PickLab::DATA_SET.fetch(7)
    gate = HookGate.new(allow)
    s = session(:engine) { Executor.call(c["code"], c["input"].merge("task_line_id" => tl), authorize: gate) }
    gate.wait_at_hook
    @db.execute("UPDATE stock_slice SET owner_id = 2 WHERE slice_id = 1") # committed by the test session while the call waits
    after_change = Sv06.digest(@db)
    gate.release!
    res = wait_finished(s).first
    assert_equal :err, res.first
    assert_includes %w[STALE_SCOPE SCOPE], res.last.message.to_s[/\A[A-Z_]+/], "rejected with a business reason: #{res.last.message}"
    assert_equal after_change, Sv06.digest(@db), "the whole transaction rolled back: the six stock tables equal the state right after the direct change"
    puts "SV06-T16-01 PUTAWAY from-slice owner 1->2 during the hook: #{res.last.message}"
  end
end
