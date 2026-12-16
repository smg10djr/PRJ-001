module Integrity
  def self.install(db)
    raise 'Use a SQLite sandbox' unless db.adapter_name == 'SQLite'
    raise 'foreign_keys required' unless db.select_value('pragma foreign_keys').to_i == 1
    # The sandbox uses one connection. Every additional connection needs these settings.
    db.execute("PRAGMA recursive_triggers=ON")
    raise 'recursive triggers required' unless db.select_value('PRAGMA recursive_triggers').to_i == 1
    db.transaction(requires_new: true) do
      errors=db.select_rows('pragma foreign_key_check')+db.select_rows(File.read(File.join(__dir__,'preflight.sql')))
      raise "PREFLIGHT #{errors.first(5).inspect}" unless errors.empty?
      db.raw_connection.execute_batch(File.read(File.join(__dir__,'integrity.sql')))
    end
  end
end
