# Run repo engine against db003 A7 schema instead of BE's A8 schema
require "minitest/autorun"
load "/tmp/review/be/test/engine_test.rb"
class EngineTest
  alias orig_sql sql
  def sql(file)
    return orig_sql(file) unless file == "01_schema"
    src = File.read("/home/user/PRJ-001/db003/A7-v2.6/01_schema.sql").gsub(/--.*$/, "")
    src.gsub!(/NUMBER\(18,3\)/i, "decimal(18,3)"); src.gsub!(/NUMBER\(\d+\)/i,"integer")
    src.gsub!(/VARCHAR2\(\d+( CHAR)?\)/i,"text"); src.gsub!(/TIMESTAMP\(6\)/i,"datetime")
    src.gsub!(/SYSTIMESTAMP/i,"CURRENT_TIMESTAMP"); src.gsub!(/\b[A-Z][A-Z_0-9]*\b(?!')/) { |w| w.downcase }
    @db.raw_connection.execute_batch(src)
  end
end
