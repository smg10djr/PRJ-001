# PG-15 (P07 test plan): false-green guard. Runs before any other PostgreSQL test; on failure the whole suite stops
# with exit 1, so a SQLite run can never be reported as a PostgreSQL pass.
require_relative "pg_support"

module Pg15
  module_function

  def run!
    name = PgSupport.fresh_database
    db = ActiveRecord::Base.connection
    facts = { adapter: db.adapter_name, server_version_num: db.select_value("SHOW server_version_num").to_i,
              database: db.select_value("SELECT current_database()"), engine_ok: BusinessEngine::LAB_ADAPTERS.include?(db.adapter_name) }
    failures = []
    failures << "adapter_name=#{facts[:adapter]}" unless facts[:adapter] == "PostgreSQL"
    failures << "server_version_num=#{facts[:server_version_num]} (< 160000)" unless facts[:server_version_num] >= 160_000
    failures << "current_database=#{facts[:database]}" unless facts[:database] == name
    failures << "engine refuses adapter" unless facts[:engine_ok]
    ActiveRecord::Base.connection_pool.disconnect!
    PgSupport.drop(name)
    if failures.empty?
      puts "PG-15 PASS adapter=#{facts[:adapter]} server_version_num=#{facts[:server_version_num]} database=#{facts[:database]}"
    else
      puts "PG-15 FAIL #{failures.join(', ')}. PostgreSQL suite stopped."
      exit 1
    end
  end
end
