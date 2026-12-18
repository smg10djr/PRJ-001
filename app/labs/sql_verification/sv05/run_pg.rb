# SV-05 PostgreSQL suite entry (harness id sv05_pg): xmin horizon with a long open transaction, baseline overlap with an open-day command.
#   cd app/prj001; DATABASE_URL=... BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/run_pg.rb --seed 1234
require_relative "sv05_pg_test"
