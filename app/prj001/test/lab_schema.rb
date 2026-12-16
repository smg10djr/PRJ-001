module LabSchema
  def sql(file)
    raise "SQLite lab only" unless @db.adapter_name == "SQLite"
    source = File.read(File.join(__dir__, "../db/#{file}.sql"))
    @db.raw_connection.execute_batch(source)
  end
end
