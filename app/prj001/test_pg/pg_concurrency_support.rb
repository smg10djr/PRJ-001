# PRJ-001 P07-C | two-session ordering on PostgreSQL without sleeps as verdicts (ADR-DEV-018, P07 tests PG-04~).
#
# Each session is a Ruby thread that leases its own pooled connection, so the engine's ActiveRecord::Base.connection in
# that thread is that session. Ordering tools:
#   * GatePolicy: an ExecutionPolicy with all five hooks; record_success! (inside the engine transaction, right before
#     COMMIT, after every lock the command takes) reports "at gate" and waits for release or an injected failure.
#     The engine code is not changed (P07 task doc, "순서 제어").
#   * Holder: a raw PG session that takes row locks from the test side (auxiliary session X / S1 of PG-11).
#   * wait_blocked: repeats pg_blocking_pids(waiter) until it names the holder. Polling is observation only; every
#     verdict is a row count, a reason code or a SQLSTATE read after join.
require "pg"
require_relative "pg_support"

module PgConcurrency
  TIMEOUT = 20 # seconds before an expected state counts as a failure (never used as a verdict)

  class GatePolicy
    attr_reader :calls

    def initialize(allow: ->(_code, _scope) { true }, gate: true)
      @allow = allow
      @gate = gate
      @reached = Queue.new
      @release = Queue.new
      @calls = Hash.new(0)
    end

    def call(code, scope) = @allow.call(code, scope)
    def begin_attempt!(*) = (@calls[:begin_attempt] += 1; nil)
    def authorize_replay!(*) = (@calls[:authorize_replay] += 1; nil)
    def record_replay!(*) = (@calls[:record_replay] += 1; nil)

    def record_success!(*)
      @calls[:record_success] += 1
      return unless @gate
      @reached << true
      action = @release.pop
      raise BusinessEngine::Error, "INJECTED_ROLLBACK" if action == :fail
    end

    def wait_at_gate = Timeout.timeout(TIMEOUT) { @reached.pop }
    def release! = @release << :go
    def fail! = @release << :fail
  end

  Session = Struct.new(:thread, :pid_box) do
    def pid = Timeout.timeout(TIMEOUT) { pid_box.pop.tap { |p| pid_box << p } }
    # [:ok, value] or [:err, exception]
    def result = thread.value
  end

  # Runs the block in a thread on its own pooled connection; the backend pid is published before the block starts.
  def session(name = nil)
    box = Queue.new
    t = Thread.new do
      Thread.current.report_on_exception = false
      Thread.current.name = name.to_s if name
      ActiveRecord::Base.connection_pool.with_connection do |c|
        box << c.select_value("SELECT pg_backend_pid()").to_i
        [:ok, yield]
      rescue StandardError => e
        [:err, e]
      end
    end
    Session.new(t, box)
  end

  # Raw session on the test database (no pool), for locks held from the test side.
  def holder
    c = PG.connect(PgSupport.url_for(@pg_db))
    c.exec("SET application_name='p07c_holder'")
    c
  end

  def holder_pid(conn) = conn.exec("SELECT pg_backend_pid()").getvalue(0, 0).to_i

  def blocking(pid) = @db.select_value("SELECT pg_blocking_pids(#{Integer(pid)})").to_s.delete("{}").split(",").map(&:to_i)

  # Current statement of a backend; tells on which row lock a waiter stands (be_period, stock_avail_ctrl, ...).
  def waiting_sql(pid) = @db.select_value("SELECT query FROM pg_stat_activity WHERE pid=#{Integer(pid)}").to_s

  def wait_blocked(waiter_pid, by:)
    Timeout.timeout(TIMEOUT) do
      sleep 0.005 until (blocking(waiter_pid) & Array(by)).any?
    end
    waiting_sql(waiter_pid)
  end

  def wait_finished(*sessions) = sessions.map(&:result)

  def error_of(res) = res.first == :err ? res.last : nil
  def reason(res) = res.first == :err ? (res.last.is_a?(BusinessEngine::Error) ? res.last.message : res.last.class.name) : :ok

  def sqlstate(err)
    cause = err
    cause = cause.cause while cause && !cause.is_a?(PG::Error)
    cause&.result&.error_field(PG::PG_DIAG_SQLSTATE)
  end

  def table_counts(*tables) = tables.map { |t| @db.select_value("SELECT count(*) FROM #{t}").to_i }
end
