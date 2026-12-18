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
      record(payload, (finish - start) * 1000) if Thread.current == owner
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
    # 표식 밖에서 실행된 SQL도 버리지 않고 UNCLASSIFIED로 센다(기대값 0, SV-T01-16).
    phase = @phase || "UNCLASSIFIED"
    @events << {run: run_id, step: @step, scenario: @step && @summary.fetch(@step)[1],
                sequence: events.size + 1, phase: phase, kind: kind, ms: ms,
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
    business, rest = events.partition { |row| %w[PRE TX].include?(row[:phase]) }
    checks, other = rest.partition { |row| %w[CHECK FINAL].include?(row[:phase]) }
    files = {"business" => business, "checks" => checks}
    files["unclassified"] = other unless other.empty?
    files.each do |name, rows|
      File.open(File.join(directory, "#{name}.jsonl"), "w:utf-8") do |io|
        rows.each { |row| io.puts JSON.generate(row) }
      end
    end
    summary = {run: run_id, count: events.size, ms: events.sum { |row| row[:ms] }.round(3),
               phases: totals(:phase), steps: totals(:step), kinds: totals(:kind)}
    File.write(File.join(directory, "summary.json"), JSON.pretty_generate(summary))
  end

  # SV-T01 기준 로그(고정본 test/fixtures/ex007_sql_baseline.log)를 같은 규칙으로 분류한다. 입력 파일은 읽기만 한다.
  # 규칙: STEP 0은 모두 CHECK. 이후 BEGIN 전 PRE, BEGIN~COMMIT/ROLLBACK TX, 종료 뒤 첫 검산 SQL부터 CHECK,
  # STEP 20 검산 뒤 command_receipt 전체 조회부터 FINAL. 그 밖은 UNCLASSIFIED.
  module SqlLog
    CHECK_START = /\ASELECT "stock_slice"\."on_hand_qty", "stock_slice"\."allocated_qty" FROM "stock_slice"/
    FINAL_START = /\ASELECT "command_receipt"\.\* FROM "command_receipt"\z/

    def self.classify(path)
      step = phase = nil
      File.foreach(path, encoding: "UTF-8").filter_map do |line|
        if (m = line.match(/\A-- STEP (\d+)/))
          step = m[1].to_i
          phase = step.zero? ? "CHECK" : "PRE"
          next
        end
        m = line.match(/\A\[(\d+(?:\.\d+)?)ms\] (.*)\z/m) or next
        sql = m[2].strip
        label =
          if phase == "FINAL" || (phase == "CHECK" && sql.match?(FINAL_START)) then phase = "FINAL"
          elsif phase == "CHECK" then "CHECK"
          elsif phase == "TX" then phase = "AFTER" if MeasuredFullLab.transaction_end?(sql); "TX"
          elsif phase == "PRE" && sql.match?(/\A\s*BEGIN\b/i) then phase = "TX"
          elsif phase == "PRE" then "PRE"
          elsif phase == "AFTER" && sql.match?(CHECK_START) then phase = "CHECK"
          else "UNCLASSIFIED"
          end
        {step: step, phase: label, ms: m[1].to_f, sql: sql}
      end
    end

    def self.totals(rows)
      rows.group_by { |r| r[:phase] }.transform_values { |v| {count: v.size, ms: v.sum { |r| r[:ms] }.round(1)} }
    end
  end
end
