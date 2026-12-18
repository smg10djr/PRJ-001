require_relative "full_lab"
require "json"
require "securerandom"
require "fileutils"

# FullLab controls the execution order and all comparisons.
class MeasuredFullLab < FullLab
  attr_reader :events, :run_id

  def initialize
    super
    @events = []
    @run_id = SecureRandom.uuid
  end

  def run(last = 20)
    owner = Thread.current
    listener = lambda do |_, start, finish, _, payload|
      record(payload, (finish - start) * 1000) if Thread.current == owner && @phase
    end
    ActiveSupport::Notifications.subscribed(listener, "sql.active_record", monotonic: true) { super }
  ensure
    @phase = nil
  end

  def execute_step(n)
    @step, @phase = n, "PRE"
    super
  end

  def compare_step(n)
    @step, @phase = n, "CHECK"
    super
  end

  def compare_tables
    @phase = "FINAL"
    super
  end

  def record(payload, ms)
    raw = payload.fetch(:sql)
    return if payload[:name] == "SCHEMA" || raw.match?(/\A\s*SHOW\b/i)
    kind = raw.lstrip[/\A[A-Za-z]+/].to_s.upcase
    @phase = "TX" if @phase == "PRE" && kind == "BEGIN"
    sql = self.class.template(raw)
    @events << {run: run_id, step: @step, scenario: @summary.fetch(@step)[1],
                sequence: events.size + 1, phase: @phase, kind: kind, ms: ms,
                sql: sql, success: !payload[:exception] && !payload[:exception_object]}
    @phase = "PRE" if @phase == "TX" && self.class.transaction_end?(raw)
  end

  # COMMIT, END, ROLLBACK만 트랜잭션 종료다. ROLLBACK TO SAVEPOINT는 TX 안에 남는다.
  def self.transaction_end?(raw) = raw.match?(/\A\s*(?:COMMIT|END|ROLLBACK)\b(?!\s+TO\b)/i)

  # The EX-007 adapters use ordinary single-quoted literals and placeholders.
  # Suppress the whole statement for unsupported quoting or comment syntax.
  def self.template(sql)
    return "[REDACTED]" if sql.match?(/--|\/\*|\\|\$(?:[a-z_][a-z0-9_]*)?\$|`|\[/i)
    masked = sql.gsub(/'(?:''|[^'])*'/, "?")
    return "[REDACTED]" if masked.include?("'")
    masked.gsub(/\b\d+(?:\.\d+)?\b/, "?").gsub(/\s+/, " ").strip
  end

  def totals(key)
    events.group_by { |event| event.fetch(key) }.transform_values do |rows|
      {count: rows.size, ms: rows.sum { |row| row[:ms] }.round(3)}
    end
  end

  def write_legacy(path)
    FileUtils.mkdir_p(File.dirname(path))
    File.open(path, "w:utf-8") do |io|
      events.group_by { |row| row[:step] }.each do |n, rows|
        io.puts "", "-- STEP #{n}#{n.zero? ? ' (준비)' : ''}"
        rows.each { |row| io.puts "[#{row[:ms].round(1)}ms] #{row[:sql]}" }
      end
    end
  end

  def write(directory)
    FileUtils.mkdir_p(directory)
    business, checks = events.partition { |row| %w[PRE TX].include?(row[:phase]) }
    {"business" => business, "checks" => checks}.each do |name, rows|
      File.open(File.join(directory, "#{name}.jsonl"), "w:utf-8") do |io|
        rows.each { |row| io.puts JSON.generate(row) }
      end
    end
    summary = {run: run_id, count: events.size, ms: events.sum { |row| row[:ms] }.round(3),
               phases: totals(:phase), steps: totals(:step), kinds: totals(:kind)}
    File.write(File.join(directory, "summary.json"), JSON.pretty_generate(summary))
  end
end
