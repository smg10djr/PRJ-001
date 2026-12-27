# P07-A Rails on PostgreSQL. Run with DATABASE_URL=postgres://.../<maintenance db> and BUNDLE_WITH=postgresql:
#   ruby bin/rails test test/pg/pg_rails_run.rb
# These files do not end in _test.rb, so the default SQLite `bin/rails test` (harness id rails) never loads them.
# Every test gets its own database copied from one template built with the engine's PostgreSQL bundle.
require "uri"
require Rails.root.join("..", "prj001", "db_pg", "loader").to_s

module WmsPgDatabase
  def self.url_for(db)
    u = URI.parse(ENV.fetch("DATABASE_URL"))
    u.path = "/#{db}"
    u.to_s
  end

  def self.base_config = ActiveRecord::Base.configurations.configs_for(env_name: "test", name: "primary").configuration_hash

  def self.admin
    ActiveRecord::Base.establish_connection(base_config.merge(url: ENV.fetch("DATABASE_URL")))
    yield ActiveRecord::Base.connection
  ensure
    ActiveRecord::Base.connection_pool.disconnect!
  end

  def self.template
    @template ||= begin
      name = "wms_tpl_#{Process.pid}"
      admin { |c| c.execute("DROP DATABASE IF EXISTS #{name}"); c.execute("CREATE DATABASE #{name}") }
      ActiveRecord::Base.establish_connection(base_config.merge(url: url_for(name)))
      PgBundle.load!(ActiveRecord::Base.connection, PgBundle::WMS)
      ActiveRecord::Base.connection_pool.disconnect!
      at_exit { admin { |c| c.execute("DROP DATABASE IF EXISTS #{name} WITH (FORCE)") } }
      name
    end
  end

  # Replaces WmsTestDatabase#build_wms_database / #drop_wms_database (included after it, so these win).
  def build_wms_database(timeout: nil)
    raise "test/pg needs DATABASE_URL=postgres://..." unless ENV["DATABASE_URL"].to_s.start_with?("postgres")
    @pg_name = "wms_t_#{Process.pid}_#{SecureRandom.hex(3)}"
    tpl = WmsPgDatabase.template
    WmsPgDatabase.admin { |c| c.execute("CREATE DATABASE #{@pg_name} TEMPLATE #{tpl}") }
    ActiveRecord::Base.establish_connection(WmsPgDatabase.base_config.merge(url: WmsPgDatabase.url_for(@pg_name)))
    Wms::EngineSchema.reset_models!
    @saved_wms_config = Rails.configuration.x.wms.to_h
    configure_wms(api_token: WmsTestDatabase::TOKEN, allowed_scopes: "1:1", business_day_provider: -> { WmsTestDatabase::BUSINESS_DAY })
  end

  def drop_wms_database
    (@saved_wms_config || {}).each { |key, value| Rails.configuration.x.wms.public_send("#{key}=", value) }
    ActiveRecord::Base.connection_pool.disconnect!
    WmsPgDatabase.admin { |c| c.execute("DROP DATABASE IF EXISTS #{@pg_name} WITH (FORCE)") } if @pg_name
  end

  # A second raw session on the same database, for holding locks (no ActiveRecord pool involved).
  def raw_session
    PG.connect(WmsPgDatabase.url_for(@pg_name))
  end
end
