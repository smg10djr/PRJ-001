module LabSchema
  def sql(file)
    src = File.read(File.join(__dir__, "../db/#{file}.sql")).gsub(/--.*$/, "")
    src.gsub!(/CREATE SEQUENCE.*?;/i,"CREATE TABLE lab_seq (id INTEGER PRIMARY KEY AUTOINCREMENT); INSERT INTO lab_seq VALUES(999);")
    src.gsub!(/NUMBER\(18,3\)/i, "decimal(18,3)")
    src.gsub!(/NUMBER\(\d+\)/i,"integer")
    src.gsub!(/VARCHAR2\(80 CHAR\)/i,"text")
    src.gsub!(/VARCHAR2\(\d+( CHAR)?\)/i,"text")
    src.gsub!(/TIMESTAMP\(6\)/i,"datetime")
    src.gsub!(/SYSTIMESTAMP/i,"CURRENT_TIMESTAMP")
    src.gsub!(/DATE '/,"'")
    src.gsub!(/'[^']*'|[A-Z][A-Z_0-9]*/) { |w| w.start_with?("'") ? w : w.downcase }
    @db.raw_connection.execute_batch(src)
  end
end
