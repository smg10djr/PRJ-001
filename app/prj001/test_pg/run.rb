# PRJ-001 P07 PostgreSQL suite entry point (harness.yml id pg_engine). PG-15 first, then the minitest files.
#   DATABASE_URL=postgres://postgres@localhost:5432/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#     ruby -Eutf-8:utf-8 -rbundler/setup test_pg/run.rb --seed 1234
require_relative "pg15_adapter_check"
Pg15.run!
require "minitest/autorun"
Dir[File.join(__dir__, "pg*_test.rb")].sort.each { |f| require f }
Minitest.after_run { PgSupport.lock_report }
