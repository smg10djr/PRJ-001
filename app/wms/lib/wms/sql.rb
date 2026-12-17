module Wms
  # Small bound-parameter helpers over the shared Active Record connection (the same one the engine uses, so
  # audit rows join the engine's transaction). No string interpolation of values.
  module Sql
    module_function

    def conn = ActiveRecord::Base.connection

    def bind(text, binds) = ActiveRecord::Base.sanitize_sql_array([text, *binds])

    def one(text, *binds) = conn.select_one(bind(text, binds))&.symbolize_keys

    def all(text, *binds) = conn.select_all(bind(text, binds)).map(&:symbolize_keys)

    def value(text, *binds) = conn.select_value(bind(text, binds))

    def run(text, *binds) = conn.exec_update(bind(text, binds))

    def insert(table, row)
      cols = row.keys
      conn.exec_update(bind("INSERT INTO #{table}(#{cols.join(',')}) VALUES(#{(['?'] * cols.size).join(',')})", row.values))
      conn.select_value("SELECT last_insert_rowid()").to_i
    end
  end
end
