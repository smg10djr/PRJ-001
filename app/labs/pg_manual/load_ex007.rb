# PRJ-001 수동 확인용: PostgreSQL에 EX-007 데이터가 들어 있는 DB를 만들어 눈으로 조회한다. 시험이 아니다.
# 업무 소스·DDL·시험은 수정하지 않는다. test_pg/pg_support.rb(관리용 접속)와 db_pg/loader.rb(DDL 적재),
# test/full_lab.rb(EX-007 STEP 01~20을 엔진 Action으로 실행)를 그대로 재사용한다.
#
#   app/prj001에서:
#   $env:BUNDLE_GEMFILE="../wms/Gemfile"; $env:BUNDLE_WITH="postgresql"
#   $env:DATABASE_URL="postgres://postgres:<인코딩한 비밀번호>@localhost:5433/postgres"
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/pg_manual/load_ex007.rb [--db prj001_manual] [--steps 20] [--recreate | --drop] [--log-sql [파일]]
#
# --log-sql: 엔진이 단계마다 실행한 SQL을 파일에 남긴다(기본 app/labs/pg_manual/out/ex007_sql_<DB>.log, git 제외).
#   형식: "-- STEP n" 머리글 아래에 "[소요 ms] SQL" 한 줄씩, 다음 줄에 "--   바인드: [...]". 스키마 조회와 SHOW는 뺀다.
#   DDL 적재 SQL은 기록하지 않는다. DB를 새로 만들 때만 의미가 있다(이미 있으면 --recreate 함께).
#
# DB 이름은 prj001_manual로 시작해야 하며, 그 이름 외의 DB는 만들거나 지우지 않는다.
require "fileutils"
require "minitest"
require "sqlite3"
require_relative "../../prj001/test_pg/pg_support"
require_relative "../../prj001/test/full_lab"
require_relative "../../prj001/test/lab_schema"

args = ARGV.dup
name = (i = args.index("--db")) ? args[i + 1].to_s : "prj001_manual"
steps = (i = args.index("--steps")) ? Integer(args[i + 1]) : 20
abort "DB 이름은 prj001_manual로 시작하고 영문·숫자·_만 쓴다: #{name}" unless name.match?(/\Aprj001_manual\w*\z/)
abort "--steps는 0~20" unless (0..20).cover?(steps)

exists = nil
PgSupport.admin { |c| exists = c.select_value("SELECT 1 FROM pg_database WHERE datname = '#{name}'") }

if args.include?("--drop")
  PgSupport.drop(name)
  puts "DB #{name} 삭제함(없었으면 변화 없음)."
  exit
end

if exists
  abort "DB #{name}가 이미 있다. 지우고 다시 만들려면 --recreate, 지우기만 하려면 --drop." unless args.include?("--recreate")
  PgSupport.drop(name)
end

PgSupport.admin { |c| c.execute("CREATE DATABASE #{name}") }
ActiveRecord::Base.establish_connection(PgSupport.url_for(name))
PgBundle.load!(ActiveRecord::Base.connection)
PgSupport.reset_models!
log_file = nil
if (i = args.index("--log-sql"))
  nxt = args[i + 1]
  path = nxt && !nxt.start_with?("--") ? nxt : File.join(__dir__, "out", "ex007_sql_#{name}.log")
  FileUtils.mkdir_p(File.dirname(path))
  log_file = File.open(path, "w", encoding: "UTF-8")
  counts = Hash.new(0)
  current = 0
  header = ->(n) { log_file.puts "", "-- STEP #{n}#{n.zero? ? ' (준비)' : ''}" }
  subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |_n, t0, t1, _id, p|
    next if p[:name] == "SCHEMA" || p[:sql].match?(/\A\s*SHOW\b/i)
    counts[current] += 1
    log_file.puts "[#{((t1 - t0) * 1000).round(1)}ms] #{p[:sql].gsub(/\s+/, ' ')}"
    binds = Array(p[:type_casted_binds].respond_to?(:call) ? p[:type_casted_binds].call : p[:type_casted_binds])
    log_file.puts "--   바인드: #{binds.map { |b| b.to_s[0, 60] }.inspect}" unless binds.empty?
  end
  header.call(0)
  lab = FullLab.new
  lab.run(0)
  (1..steps).each { |n| current = n; header.call(n); lab.run(n) }
  ActiveSupport::Notifications.unsubscribe(subscription)
  log_file.close
  puts "SQL 기록: #{File.expand_path(path)}"
  puts "  단계별 SQL 수: " + counts.sort.map { |k, v| "#{k}=#{v}" }.join(" ")
else
  lab = FullLab.new.run(steps)
end
c = ActiveRecord::Base.connection
puts "DB #{name}: EX-007 STEP 01~#{steps} 적용 완료"
puts "  사건 #{c.select_value('SELECT count(*) FROM work_event')}, 원장 #{c.select_value('SELECT count(*) FROM stock_ledger')}, " \
     "오류 뷰 합계 #{PgSupport::INVARIANT_VIEWS.sum { |v| c.select_value("SELECT count(*) FROM #{v}").to_i }}"
puts "  표 #{lab.tables.size}개 / 행 #{lab.tables.values.sum}" if lab.tables
ActiveRecord::Base.connection_pool.disconnect!
u = URI.parse(PgSupport::URL)
puts "접속: psql -h #{u.host} -p #{u.port} -U #{u.user} -d #{name}   (끝나면 --drop)"
