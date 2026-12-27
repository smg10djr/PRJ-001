module Wms
  # MST-01 (ADR-DEV-034): 이미 만든 시연 DB 에 기준정보 열과 유일 인덱스를 한 번 추가한다. 새 DB 는 EngineSchema.load! 가 만든다.
  # 백업(VACUUM INTO)을 확인한 뒤 한 트랜잭션에서 18_master_data.sql 만 실행한다. 행은 추가하거나 지우지 않는다.
  # 서버를 끄고 실행한다. 켜져 있던 서버는 표의 옛 열 정보를 기억한다.
  module MasterInstall
    class Refused < StandardError; end

    COLUMNS = { "product" => %w[owner_id active], "party" => %w[owner_id active], "location" => %w[location_code active] }.freeze
    INDEXES = %w[uk_location_code uk_lot_no uk_party_code uk_product_code].freeze

    module_function

    # 엔진 모델이 기억하는 열 정보라 요청마다 DB 를 읽지 않는다.
    def installed? = BusinessEngine::Product.column_names.include?("active")

    # :already 또는 백업 경로
    def call
      raise Refused, "SQLite of development or test only" unless (Rails.env.development? || Rails.env.test?) && Sql.conn.adapter_name == "SQLite"

      db = Sql.conn.raw_connection
      found = state(db)
      return :already if found == :complete
      raise Refused, "the database has a part of the change" unless found == :none
      raise Refused, "the database already breaks its foreign keys or integrity" unless sound?(db)

      path = Sql.conn.pool.db_config.database.to_s
      raise Refused, "file database only" unless File.file?(path)

      backup = "#{path}.mst01-backup-#{Time.now.utc.strftime('%Y%m%d%H%M%S%6N')}"
      db.execute("VACUUM INTO ?", [backup])
      copy = SQLite3::Database.new(backup, readonly: true)
      before = counts(db)
      raise Refused, "backup check" unless sound?(copy) && counts(copy) == before

      db.transaction(:immediate) do
        db.execute_batch(File.read(EngineSchema::DIR.join("18_master_data.sql"), encoding: "UTF-8"))
        raise Refused, "row counts changed" unless counts(db) == before
        raise Refused, "foreign keys or integrity" unless sound?(db) && state(db) == :complete
        raise Refused, "a product or a party is used by several owners: set its owner first" if unowned?(db)
      end
      EngineSchema.reset_models!
      backup
    rescue SQLite3::ConstraintException
      raise Refused, "duplicate codes: correct them first"
    ensure
      copy&.close
    end

    def state(db)
      columns = COLUMNS.flat_map { |table, names| names.map { |name| rows(db, "PRAGMA table_info(#{table})").any? { |row| row[1] == name } } }
      indexes = rows(db, "SELECT name FROM sqlite_master WHERE type='index' AND name IN ('#{INDEXES.join("','")}') ORDER BY name").flatten
      return :none if columns.none? && indexes.empty?

      columns.all? && indexes == INDEXES ? :complete : :partial
    end

    def unowned?(db)
      !db.get_first_value("SELECT 1 FROM product WHERE owner_id IS NULL AND product_id IN (SELECT product_id FROM stock_avail_ctrl) " \
                          "UNION ALL SELECT 1 FROM party WHERE owner_id IS NULL AND party_id NOT IN (SELECT owner_id FROM stock_avail_ctrl) LIMIT 1").nil?
    end

    # Active Record 의 연결은 행을 Hash 로, 직접 연 연결은 Array 로 준다.
    def rows(db, sql) = db.execute(sql).map { |row| row.is_a?(Hash) ? row.values : row }

    def sound?(db) = rows(db, "PRAGMA foreign_key_check").empty? && rows(db, "PRAGMA integrity_check").flatten == ["ok"]

    def counts(db)
      names = rows(db, "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name").flatten
      names.to_h { |name| [name, db.get_first_value("SELECT count(*) FROM \"#{name}\"")] }
    end
  end
end
