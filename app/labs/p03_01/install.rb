module Integrity
  def self.check!(db)
    raise "unexpected trigger" unless db.select_value("select count(*) from sqlite_master where type='trigger'").zero?
    definitions=db.select_values("select sql from sqlite_master where type='index' and name glob 'p03_*'")
    expected=File.read(File.join(__dir__,"integrity.sql")).lines.reject{|l|l.start_with?("--")}.join.split(";").map(&:strip).reject(&:empty?)
    raise "index definitions differ" unless expected.size==3 && definitions.map(&:downcase).sort==expected.map(&:downcase).sort
  end

  # Test-only: reproduce the old schema in a fresh in-memory database.
  def self.baseline!(db)
    raise "in-memory only" unless db.pool.db_config.database == ":memory:"
    check!(db)
    db.transaction { db.raw_connection.execute_batch(File.read(File.join(__dir__,'down.sql'))) }
  end

  def self.install(db)
    raise 'Use a SQLite sandbox' unless db.adapter_name == 'SQLite'
    raise 'foreign_keys required' unless db.select_value('pragma foreign_keys').to_i == 1
    db.transaction(requires_new: true) do
      errors=db.select_rows('pragma foreign_key_check')+db.select_rows(File.read(File.join(__dir__,'preflight.sql')))
      raise "PREFLIGHT #{errors.first(5).inspect}" unless errors.empty?
      db.raw_connection.execute_batch(File.read(File.join(__dir__,'integrity.sql')))
      check!(db)
    end
  end
end
