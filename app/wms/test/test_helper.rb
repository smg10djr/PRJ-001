ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "minitest/mock"
require_relative "support/wms_test_database"
require_relative "support/auth_support"
require_relative "support/ui_build"

# No fixtures and no parallel workers. Every engine test includes WmsTestDatabase: it turns off
# transactional tests (E2) and builds a fresh SQLite file per test from the engine DDL.
