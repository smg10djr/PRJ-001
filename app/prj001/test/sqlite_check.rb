# Independent verification of the SQLite prototype. Does not write results/ or a persistent DB.
require_relative "full_setup"

class SQLiteCheck
  include FullSetup

  def run
    boot_lab
    raise "foreign_keys disabled" unless @db.select_value("PRAGMA foreign_keys").to_i == 1
    @lab.run
    raise "foreign key violations" unless @db.select_rows("PRAGMA foreign_key_check").empty?
    raise "integrity" unless @db.select_value("PRAGMA integrity_check") == "ok"
    raise "business rows" unless [@lab.tables.size,@lab.tables.values.sum] == [28,78]
    %w[05_check 09_pick_check 11_ship_check 13_full_check 14_event_checks].each do |file|
      source = File.read(File.join(__dir__, "../db/#{file}.sql"))
      @db.raw_connection.execute_batch(source)
    end
    puts "PASS SQLite EX-007: 28 tables, 78 rows, integrity, foreign keys and diagnostic SQL"
  end
end
SQLiteCheck.new.run
