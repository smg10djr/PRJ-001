module Wms
  module ShortageUpgrade
    module_function

    def call
      raise "Development or test SQLite only" unless (Rails.env.development? || Rails.env.test?) && Sql.conn.adapter_name == "SQLite"

      db = Sql.conn.raw_connection
      original = db.get_first_value("SELECT sql FROM sqlite_master WHERE name='shortage_entry'")
      ddl = EngineSchema::DIR.join("01_schema.sql").read(encoding: "UTF-8")
      table = ddl[/create table shortage_entry .*?;/mi]
      view = ddl[/create view v_shortage_status .*?;/mi]
      normalize = ->(sql) { sql.downcase.delete('";').gsub(/\s+/, "") }
      actual_view = db.get_first_value("SELECT sql FROM sqlite_master WHERE name='v_shortage_status'")
      if normalize.call(original) == normalize.call(table)
        raise "Unexpected view" unless normalize.call(actual_view) == normalize.call(view)
        return :already
      end
      raise "Unknown shortage schema" unless normalize.call(original) == normalize.call(table.gsub(",'REOPEN'", ""))
      raise "Unexpected dependencies" if db.get_first_value("SELECT 1 FROM sqlite_master WHERE tbl_name='shortage_entry' AND type<>'table' AND sql IS NOT NULL")
      raise "Invalid database" unless MasterInstall.sound?(db)

      path = Sql.conn.pool.db_config.database.to_s
      raise "File required" unless File.file?(path)
      backup = "#{path}.short-#{SecureRandom.hex(6)}"
      db.execute("VACUUM INTO ?", [backup])
      copy = SQLite3::Database.new(backup, readonly: true)
      before = MasterInstall.counts(copy)
      raise "Backup failed" unless MasterInstall.sound?(copy)
      db.transaction(:immediate) do
        db.execute("DROP VIEW v_shortage_status")
        db.execute(table.sub("shortage_entry", "upgraded_entries"))
        db.execute("INSERT INTO upgraded_entries SELECT * FROM shortage_entry")
        raise "History changed" if db.get_first_value("SELECT * FROM shortage_entry EXCEPT SELECT * FROM upgraded_entries")
        db.execute("DROP TABLE shortage_entry")
        db.execute("ALTER TABLE upgraded_entries RENAME TO shortage_entry")
        db.execute(view)
        db.execute("SELECT * FROM v_shortage_status LIMIT 1")
        raise "Verification failed" unless MasterInstall.sound?(db) && MasterInstall.counts(db) == before
      end
      backup
    ensure
      copy&.close
    end
  end
end
