# PRJ-001 P07-A | PostgreSQL test support (ADR-DEV-018). Requires DATABASE_URL=postgres://user@host:port/maintenance_db
# (a superuser: the suite creates and drops databases). One template database per process is built from the
# PostgreSQL bundle (db_pg/loader.rb); each test gets its own copy with CREATE DATABASE ... TEMPLATE (fast, isolated).
# Engine calls are never wrapped in a test transaction (E2).
require "uri"
require "securerandom"
require "active_record"
require_relative "../lib/business_engine"
require_relative "../db_pg/loader"

module PgSupport
  URL = ENV["DATABASE_URL"].to_s
  abort "test_pg: DATABASE_URL is not set (postgres://...). PostgreSQL suite NOT run." if URL.empty?
  abort "test_pg: DATABASE_URL must be postgres:// or postgresql://" unless URL.start_with?("postgres://", "postgresql://")

  module_function

  def url_for(db)
    u = URI.parse(URL)
    u.path = "/#{db}"
    u.to_s
  end

  # Administrative connection on the maintenance database named in DATABASE_URL.
  def admin
    ActiveRecord::Base.establish_connection(URL)
    yield ActiveRecord::Base.connection
  ensure
    ActiveRecord::Base.connection_pool.disconnect!
  end

  def template
    @template ||= begin
      name = "prj001_tpl_#{Process.pid}"
      admin { |c| c.execute("DROP DATABASE IF EXISTS #{name}"); c.execute("CREATE DATABASE #{name}") }
      ActiveRecord::Base.establish_connection(url_for(name))
      PgBundle.load!(ActiveRecord::Base.connection)
      ActiveRecord::Base.connection_pool.disconnect!
      at_exit { drop(name) }
      name
    end
  end

  def drop(name)
    admin { |c| c.execute("DROP DATABASE IF EXISTS #{name} WITH (FORCE)") }
  rescue StandardError => e
    warn "test_pg: could not drop #{name}: #{e.message}"
  end

  # Fresh database copied from the template; connects ActiveRecord::Base to it and resets engine model caches.
  def fresh_database
    name = "prj001_t_#{Process.pid}_#{SecureRandom.hex(3)}"
    tpl = template
    admin { |c| c.execute("CREATE DATABASE #{name} TEMPLATE #{tpl}") }
    ActiveRecord::Base.establish_connection(url_for(name))
    reset_models!
    name
  end

  def reset_models!
    BusinessEngine.constants.map { |n| BusinessEngine.const_get(n) }
      .select { |k| k.is_a?(Class) && k < ActiveRecord::Base }.each(&:reset_column_information)
  end

  INVARIANT_VIEWS = %w[v_invariant_errors v_inbound_errors v_restriction_errors v_ship_errors v_auth_errors].freeze

  # PG-03 ①: every row-lock statement of the whole suite with the lib/ line that issued it.
  LIB = File.expand_path("../lib", __dir__)
  LOCKS = []
  LOCK_RE = /\bFOR (UPDATE|SHARE|NO KEY UPDATE|KEY SHARE)\b/i
  ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
    next unless payload[:sql].match?(LOCK_RE)
    site = caller_locations.find { |l| l.path.start_with?(LIB) }
    LOCKS << [payload[:sql], site && "#{File.basename(site.path)}:#{site.lineno}"]
  end

  def lock_sites
    Dir[File.join(LIB, "*.rb")].flat_map do |f|
      File.readlines(f).each_with_index.select { |l, _| l.match?(/\.lock\b/) }.map { |_, i| "#{File.basename(f)}:#{i + 1}" }
    end
  end

  def lock_report
    all = lock_sites
    reached = LOCKS.map(&:last).compact.uniq & all
    puts "PG-03(1) suite lock statements=#{LOCKS.size} distinct_sql=#{LOCKS.map(&:first).uniq.size}"
    puts "PG-03(1) suite lock call sites reached #{reached.size}/#{all.size}; not reached: #{(all - reached).sort.join(' ')}"
  end
end

module PgTestDatabase
  def setup
    @pg_db = PgSupport.fresh_database
    @db = ActiveRecord::Base.connection
  end

  def teardown
    ActiveRecord::Base.connection_pool.disconnect!
    PgSupport.drop(@pg_db) if @pg_db
  end

  def assert_clean_views(views = PgSupport::INVARIANT_VIEWS)
    views.each { |v| assert_empty @db.select_rows("SELECT * FROM #{v}"), v }
  end
end
