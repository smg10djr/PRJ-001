require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
# require "active_job/railtie"
require "active_record/railtie"
# require "active_storage/engine"
require "action_controller/railtie"
# require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
# require "action_cable/engine"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Wms
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.0

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks wms_mcp])

    # Server business day and logs follow the warehouse's local time.
    config.time_zone = "Seoul"

    # The engine's tables come from app/prj001/db/*.sql, never from Rails migrations
    # (permanent schema changes need an ADR, CLAUDE.md). Rails must not load or compare a schema.
    config.active_record.maintain_test_schema = false
    config.active_record.dump_schema_after_migration = false

    # The engine was verified on plain Active Record 8.0.2 (app/prj001 tests), and runs in this
    # process. load_defaults 8.0 changes some Active Record settings, so put back the ones that
    # touch how the engine saves, associates and reads records. Without partial_inserts, for
    # example, a column with a DEFAULT is inserted as NULL and the engine's DDL rejects it.
    # The full comparison is in docs/50-results/PRJ-001-P09-01-result.md and is guarded by
    # test/lib/wms/sqlite_settings_test.rb. Settings that do not affect the engine (cache
    # versioning, secure token timing, migration checks) keep the Rails values.
    config.active_record.sqlite3_adapter_strict_strings_by_default = false
    config.active_record.partial_inserts = true
    config.active_record.belongs_to_required_by_default = false
    config.active_record.belongs_to_required_validates_foreign_key = true
    config.active_record.has_many_inversing = false
    config.active_record.automatic_scope_inversing = false
    config.active_record.before_committed_on_all_records = false
    config.active_record.raise_on_assign_to_attr_readonly = false
    config.active_record.run_after_transaction_callbacks_in_order_defined = false
    config.active_record.run_commit_callbacks_on_first_saved_instances_in_transaction = true
    config.active_record.time_zone_aware_attributes = false

    # Don't generate system test files.
    config.generators.system_tests = nil
  end
end
