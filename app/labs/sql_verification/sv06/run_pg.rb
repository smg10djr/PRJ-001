# SV-06 PostgreSQL suite entry (harness id sv06_pg): direct history reconciliation on engine data (SV-T13), common close lab model (SV-T14),
# detection matrix I1~I10 (SV-T14-10), single-run guarantee. Needs DATABASE_URL (superuser; creates and drops test databases like test_pg/).
#   cd app/prj001; DATABASE_URL=... BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv06/run_pg.rb --seed 1234
require_relative "t13_pg_test"
require_relative "t14_pg_test"
require_relative "matrix_pg_test"
require_relative "t15_pg_test"
