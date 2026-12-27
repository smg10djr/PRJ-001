# PRJ-001 P07-A | ADR-DEV-018 Q5·Q13. PostgreSQL loader for the engine schema (no migration tool, no trigger).
#
# The DDL files that need PostgreSQL syntax are translated in this folder (db_pg/NN_*.sql, same number and name as
# db/). Data and check files that run unchanged on PostgreSQL are read from db/ (test_pg checks that they do).
# db/*.sql is never modified. Used by app/prj001/test_pg and app/wms/test/pg.
module PgBundle
  ROOT = File.expand_path("..", __dir__)
  # PostgreSQL translation exists for these files; every other name is read from db/.
  TRANSLATED = %w[00_sequences 01_schema 02_lab 07_documents 10_shipping 12_ex007 15_count_evidence 16_auth 18_master_data 19_system].freeze
  # Same set and order as Wms::EngineSchema::FILES (Rails) with the sequence file first, except 18_master_data (see WMS)
  # and 17_llm_proposal: LLM proposals run on SQLite only and have no PostgreSQL translation (ADR-DEV-025 A8).
  ENGINE = %w[00_sequences 01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007 15_count_evidence 16_auth].freeze
  # What the WMS service adds (ADR-DEV-034). The engine suites stay on ENGINE, as on SQLite.
  WMS = (ENGINE + %w[18_master_data 19_system]).freeze
  # Tables whose id the database makes (SQLite rowid, PostgreSQL IDENTITY). All other ids come from lab_seq.
  IDENTITY = { "scope_grant" => "grant_id", "auth_audit" => "audit_id" }.freeze

  module_function

  def path(name) = File.join(ROOT, TRANSLATED.include?(name) ? "db_pg" : "db", "#{name}.sql")

  # Runs whole files through the raw PG connection (several statements per file, no bind parameters).
  def load!(connection, names = ENGINE)
    raise "PostgreSQL only" unless connection.adapter_name == "PostgreSQL"
    names.each { |name| connection.raw_connection.exec(File.read(path(name), encoding: "UTF-8")) }
  end

  # Design 4.2 steps 2-4: the next lab_seq value must be above every number already stored. Returns the floor M used.
  # Columns: every single-column bigint primary key except the IDENTITY tables (those get their own setval).
  def sync_sequences!(connection)
    keys = connection.select_rows(<<~SQL)
      SELECT c.relname, a.attname FROM pg_index i
        JOIN pg_class c ON c.oid=i.indrelid JOIN pg_namespace n ON n.oid=c.relnamespace
        JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum=i.indkey[0]
       WHERE i.indisprimary AND i.indnatts=1 AND n.nspname=current_schema() AND a.atttypid='bigint'::regtype
       ORDER BY 1
    SQL
    floor = keys.reject { |t, _| IDENTITY.key?(t) }
                .map { |t, col| connection.select_value("SELECT coalesce(max(#{connection.quote_column_name(col)}),0) FROM #{connection.quote_table_name(t)}").to_i }
                .push(999).max
    connection.select_value("SELECT setval('lab_seq', #{floor.to_i}, true)")
    IDENTITY.each do |table, col|
      seq = connection.select_value("SELECT pg_get_serial_sequence('#{table}', '#{col}')")
      top = connection.select_value("SELECT max(#{col}) FROM #{table}")
      connection.select_value("SELECT setval('#{seq}', #{top.to_i}, true)") if top
    end
    floor
  end
end
