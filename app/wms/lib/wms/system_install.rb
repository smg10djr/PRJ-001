module Wms
  module SystemInstall
    module_function

    def ddl = Rails.root.join("db/system_admin.sql").read(encoding: "UTF-8")

    def call
      raise "개발·시험 SQLite 전용" unless (Rails.env.development? || Rails.env.test?) && Sql.conn.adapter_name == "SQLite"
      db = Sql.conn.raw_connection
      expected = SQLite3::Database.new(":memory:")
      expected.execute_batch(ddl)
      unless definitions(db).empty?
        raise "시스템관리 스키마 불일치" unless definitions(db) == definitions(expected)
        return :already
      end

      raise "기존 WMS DB가 필요합니다" unless (%w[wms_user scope_grant auth_audit] - Sql.conn.tables).empty?
      path = Sql.conn.pool.db_config.database.to_s
      raise "파일 DB가 필요합니다" unless File.file?(path)
      backup = "#{path}.sys-backup-#{Time.now.utc.strftime('%Y%m%d%H%M%S%6N')}"
      db.execute("VACUUM INTO ?", [backup])
      copy = SQLite3::Database.new(backup, readonly: true)
      verify!(copy)
      db.transaction(:immediate) do
        db.execute_batch(ddl)
        verify!(db)
        raise "설치 실패" unless definitions(db) == definitions(expected)
      end
      backup
    ensure
      copy&.close
      expected&.close
    end

    def definitions(db)
      db.execute("SELECT sql FROM sqlite_master WHERE tbl_name GLOB 'sys_*' AND sql IS NOT NULL ORDER BY name").map { |r| r.is_a?(Hash) ? r["sql"] : r.first }
    end

    def verify!(db)
      raise "DB 무결성 확인 실패" unless db.get_first_value("PRAGMA integrity_check") == "ok" && db.execute("PRAGMA foreign_key_check").empty?
    end
  end
end
