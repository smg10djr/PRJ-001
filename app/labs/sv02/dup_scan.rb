# SV-02 조사용(SQLite 메모리 DB, 업무 소스·DDL 수정 없음): EX-007 업무 트랜잭션(BEGIN~COMMIT) 안에서
# 같은 SQL과 같은 바인드가 반복된 조회를 찾는다. 바인드 값은 출력하지 않고 같은지만 해시로 비교한다.
#   app/prj001에서: ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sv02/dup_scan.rb [--steps 15,19]
require "digest"
require_relative "../../prj001/test/full_setup"
require_relative "../../prj001/test/sql_measurement"
# --pg [DB명]: PostgreSQL(DATABASE_URL)의 prj001_manual* DB를 새로 만들어 같은 조사를 한다(끝나면 삭제).
#   SQLite는 FOR UPDATE를 내지 않아 잠금 읽기와 일반 읽기를 구분하지 못하므로 중복 판정은 --pg 결과를 따른다.
#   BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql DATABASE_URL=postgres://postgres@localhost:5433/postgres
USE_PG = ARGV.include?("--pg")
if USE_PG
  require "minitest"
  require "sqlite3"
  require_relative "../../prj001/test_pg/pg_support"
  require_relative "../../prj001/test/lab_schema"
end

class DupScan < MeasuredFullLab
  attr_reader :tx
  def initialize
    super
    @tx = Hash.new { |h, k| h[k] = [] }
  end

  def record(payload, ms)
    before = events.size
    super
    return if events.size == before # SCHEMA·SHOW는 기록하지 않는다
    kind = events.last[:kind]
    return unless events.last[:phase] == "TX"
    raw = payload[:sql].gsub(/\s+/, " ").strip
    binds = Array(payload[:type_casted_binds].respond_to?(:call) ? payload[:type_casted_binds].call : payload[:type_casted_binds])
    @tx[@step] << {kind: kind, sql: events.last[:sql], key: Digest::SHA1.hexdigest(raw + binds.inspect)[0, 8],
                   from: caller_locations.map(&:to_s).find { |l| l.include?("/prj001/lib/") }.to_s.sub(/.*\/lib\//, "")[0, 60], lock: raw.match?(/FOR UPDATE/i), write: %w[INSERT UPDATE DELETE].include?(kind)}
  end
end

class DupScanRun
  include FullSetup
  def pg_boot(name)
    PgSupport.drop(name)
    PgSupport.admin { |c| c.execute("CREATE DATABASE #{name}") }
    ActiveRecord::Base.establish_connection(PgSupport.url_for(name))
    PgBundle.load!(ActiveRecord::Base.connection)
    PgSupport.reset_models!
  end

  def run(steps)
    name = "prj001_manual_sv02_scan"
    USE_PG ? pg_boot(name) : boot_lab
    lab = DupScan.new
    begin
      lab.run
    ensure
      if USE_PG
        ActiveRecord::Base.connection_pool.disconnect!
        PgSupport.drop(name)
      end
    end
    rows = []
    lab.tx.each do |step, list|
      next if steps && !steps.include?(step)
      list.each_with_index.group_by { |e, _| [e[:sql], e[:key]] }.each do |(sql, key), occ|
        next if occ.size < 2 || !sql.start_with?("SELECT") || sql.match?(/nextval|last_insert_rowid/)
        idx = occ.map(&:last)
        # 직전 같은 조회와 사이에 쓰기가 없으면 진짜 중복, 있으면 쓰기 뒤 재조회(검증·최신값 확인)다.
        pure = idx.each_cons(2).count { |x, y| list[x..y].none? { |e| e[:write] } }
        rows << {step: step, count: occ.size, pure: pure, lock: occ.first.first[:lock], sql: sql[0, 110], from: occ.map { |e, _| e[:from][/\w+\.rb:\d+/] }.uniq.join(" / ")}
      end
    end
    [lab, rows]
  end
end

steps = (i = ARGV.index("--steps")) ? ARGV[i + 1].split(",").map(&:to_i) : nil
lab, rows = DupScanRun.new.run(steps)
puts "STEP별 TX 건수: " + lab.tx.map { |s, l| "#{s}=#{l.size}" }.join(" ")
puts "반복 조회(같은 SQL·같은 바인드·TX 안, nextval 제외) #{rows.size}종, 추가 호출 #{rows.sum { |r| r[:count] - 1 }}건"
puts "  그중 쓰기 없이 바로 반복된 진짜 중복 #{rows.sum { |r| r[:pure] }}건, 쓰기 뒤 재조회 #{rows.sum { |r| r[:count] - 1 - r[:pure] }}건"
rows.sort_by { |r| [r[:step], -r[:count]] }.each do |r|
  puts format("STEP %2d x%d 진짜중복=%d 잠금읽기=%-5s %s | %s", r[:step], r[:count], r[:pure], r[:lock], r[:sql], r[:from])
end

if (i = ARGV.index("--sequence"))
  n = ARGV[i + 1].to_i
  lab.tx[n].each_with_index { |e, k| puts format("%2d %-6s %s %s | %s", k, e[:kind], e[:key], e[:sql][0, 90], e[:from]) }
end
