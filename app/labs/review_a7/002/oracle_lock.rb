require "bundler/setup"
require "active_record"
ActiveRecord::Base.establish_connection(adapter:"sqlite3",database:":memory:")
c=ActiveRecord::Base.connection
c.execute("create table stock_slice(slice_id integer primary key, k integer)")
c.execute("insert into stock_slice values(1,1)")
class StockSlice<ActiveRecord::Base; self.table_name="stock_slice"; self.primary_key="slice_id"; end
sqls=[]; ActiveSupport::Notifications.subscribe("sql.active_record"){|*,p| sqls<<p[:sql] unless p[:name]=="SCHEMA"}
StockSlice.lock.find(1); StockSlice.lock.find_by!(k:1); StockSlice.lock.where(k:1).to_a
puts "SQLite SQL actually sent (lock clause dropped by SQLite adapter):"; sqls.each{|s| puts "  "+s}
load "/tmp/r2/gemsrc/x/lib/arel/visitors/oracle12.rb"
v=Arel::Visitors::Oracle12.new(c)
[["lock.find(1) / find_by!", StockSlice.lock.where(slice_id:1).limit(1)], ["lock.where(...).to_a", StockSlice.lock.where(k:1)]].each do |label,rel|
  begin
    sql=v.accept(rel.arel.ast, Arel::Collectors::SQLString.new).value
    puts "Oracle12 visitor #{label}: OK -> #{sql}"
  rescue ArgumentError => e
    puts "Oracle12 visitor #{label}: ArgumentError -> #{e.message.lines.first.strip}"
  end
end
load "/tmp/r2/gemsrc/x/lib/arel/visitors/oracle.rb"
o=Arel::Visitors::Oracle.new(ActiveRecord::Base.connection)
puts "Oracle(old, 8.0.0 default) visitor lock.find: "+o.accept(StockSlice.lock.where(slice_id:1).limit(1).arel.ast, Arel::Collectors::SQLString.new).value
