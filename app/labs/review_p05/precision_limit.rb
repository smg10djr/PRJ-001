# P05 review: SQLite REAL behaviour at the 12-integer-digit limit allowed by ADR-DEV-005.
# Stores exact decimal balances (as the engine does from Ruby BigDecimal) and compares
# them with SUM() of ledger legs using the ADR-DEV-005 rule ROUND(a-b,3)<>0.
# Run: ruby app/labs/review_p05/precision_limit.rb   (sqlite3 gem only)
require "sqlite3"
require "bigdecimal"
db=SQLite3::Database.new(":memory:")
db.execute("create table leg(q decimal(18,3))")
puts "|opening balance|legs of -0.001|exact balance|ROUND(balance-SUM,3)|1 missing leg detected?|"
puts "|---:|---:|---:|---:|---|"
["1000.000","1000000000.000","100000000000.000","999999999999.999"].each do |open|
  [1000,100000].each do |n|
    db.execute("delete from leg")
    db.execute("insert into leg values (?)",[open.to_f])
    db.transaction { n.times { db.execute("insert into leg values (-0.001)") } }
    exact=(BigDecimal(open)-BigDecimal("0.001")*n)
    diff=db.get_first_value("select round(?-sum(q),3) from leg",[exact.to_f])
    db.execute("delete from leg where rowid=(select max(rowid) from leg)")   # drop one leg
    miss=db.get_first_value("select round(?-sum(q),3) from leg",[exact.to_f])
    puts "|#{open}|#{n}|#{exact.to_s('F')}|#{diff}|#{miss.abs>0 ? 'yes' : 'NO'} (#{miss})|"
  end
end
