module Wms
  # 이미 만든 시연 DB 에 llm_proposal 표를 한 번 추가한다 (ADR-DEV-025 "적용과 되돌리기"). 새 DB 는 EngineSchema.load! 가 만든다.
  # 백업(VACUUM INTO)을 확인한 뒤 한 트랜잭션에서 17_llm_proposal.sql 만 실행한다. 01~16 은 다시 실행하지 않는다.
  module LlmSchemaInstall
    class Refused < StandardError; end

    TABLE = "llm_proposal".freeze
    NEEDED = %w[wms_user warehouse party be_doc_request command_receipt].freeze

    class << self
      # {status: :already} 또는 {status: :installed, backup: 경로}
      def call(connection = ActiveRecord::Base.connection, env: Rails.env)
        raise Refused, "demo databases only (development or test)" unless LlmPropose::ENVIRONMENTS.include?(env.to_s)
        raise Refused, "SQLite only" unless connection.adapter_name == "SQLite"

        tables = connection.tables
        missing = NEEDED - tables
        raise Refused, "engine tables missing: #{missing.join(', ')}" if missing.any?

        db = connection.raw_connection
        if tables.include?(TABLE)
          raise Refused, "#{TABLE} exists with another definition" unless definition(db) == expected_definition

          return { status: :already }
        end
        # 이미 문제가 있는 DB 는 백업을 만들기 전에 거절한다.
        raise Refused, "the database already breaks its foreign keys or integrity" unless sound?(db)

        backup = backup!(db)
        install!(db)
        { status: :installed, backup: backup }
      end

      def ddl = File.read(EngineSchema::DIR.join("17_llm_proposal.sql"), encoding: "UTF-8")

      private

      def install!(db)
        db.transaction(:immediate) do
          before = counts(db)
          db.execute_batch(ddl)
          raise Refused, "row counts changed" unless counts(db).except(TABLE) == before
          raise Refused, "foreign keys or integrity" unless sound?(db)
        end
      end

      def backup!(db)
        path = rows(db, "PRAGMA database_list").find { |row| row[1] == "main" }[2]
        raise Refused, "file database only" if path.to_s.empty?

        backup = "#{path}.llm01-backup-#{Time.now.utc.strftime('%Y%m%dT%H%M%S%6NZ')}"
        db.execute("VACUUM INTO '#{backup.gsub("'", "''")}'")
        copy = SQLite3::Database.new(backup, readonly: true)
        raise Refused, "backup check" unless sound?(copy) && counts(copy) == counts(db)

        backup
      ensure
        copy&.close
      end

      # Active Record 의 연결은 행을 Hash 로, 직접 연 연결은 Array 로 준다.
      def rows(db, sql) = db.execute(sql).map { |row| row.is_a?(Hash) ? row.values : row }

      def sound?(db) = rows(db, "PRAGMA foreign_key_check").empty? && rows(db, "PRAGMA integrity_check").flatten == ["ok"]

      def counts(db)
        names = rows(db, "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name").flatten
        names.to_h { |name| [name, db.get_first_value("SELECT count(*) FROM \"#{name}\"")] }
      end

      def definition(db)
        rows(db, "SELECT name, sql FROM sqlite_master WHERE tbl_name='#{TABLE}' AND sql IS NOT NULL ORDER BY name")
      end

      def expected_definition
        db = SQLite3::Database.new(":memory:")
        db.execute_batch(ddl)
        definition(db)
      ensure
        db&.close
      end
    end
  end
end
