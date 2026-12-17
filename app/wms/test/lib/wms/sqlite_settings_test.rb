require "test_helper"

# E5: records the SQLite settings the engine runs under. This documents the conditions of the
# SQLite results. It is not a concurrency or performance verdict (that is P07/P08, PostgreSQL).
class Wms::SqliteSettingsTest < ActiveSupport::TestCase
  include WmsTestDatabase

  def pragma(name) = ActiveRecord::Base.connection.select_value("PRAGMA #{name}")

  test "foreign keys are enforced and the journal is WAL" do
    assert_equal 1, pragma("foreign_keys")
    assert_equal "wal", pragma("journal_mode")
  end

  # Rails 8.0.2 installs its own busy handler, so PRAGMA busy_timeout reads 0. Check the config.
  test "the configured busy timeout and transaction mode are the recorded ones" do
    config = ActiveRecord::Base.connection_db_config.configuration_hash
    assert_equal 5000, config[:timeout]
    assert_equal "immediate", config[:default_transaction_mode].to_s
  end

  # IMMEDIATE means a write transaction takes the lock when it starts. A reader inside a
  # transaction therefore fails fast while another connection holds the write lock.
  test "transactions start with BEGIN IMMEDIATE" do
    reconnect_with_timeout(30)
    locker = SQLite3::Database.new(wms_db_path.to_s)
    begin
      locker.execute("BEGIN IMMEDIATE")
      error = assert_raises(ActiveRecord::StatementInvalid) do
        ActiveRecord::Base.transaction { BusinessEngine::Party.first }
      end
      assert Wms::Busy.busy?(error)
    ensure
      locker.execute("ROLLBACK") if locker.transaction_active?
      locker.close
    end
  end

  # Rails load_defaults changes some Active Record settings. The engine was verified without
  # those changes, so config/application.rb puts them back. A change here needs a new review.
  test "Active Record settings match the engine's tested conditions" do
    # Some settings live on ActiveRecord::Base, others on the ActiveRecord module.
    setting = lambda do |name|
      ActiveRecord::Base.respond_to?(name) ? ActiveRecord::Base.public_send(name) : ActiveRecord.public_send(name)
    end
    {
      partial_inserts: true,
      belongs_to_required_validates_foreign_key: true,
      has_many_inversing: false,
      automatic_scope_inversing: false,
      time_zone_aware_attributes: false,
      raise_on_assign_to_attr_readonly: false,
      run_after_transaction_callbacks_in_order_defined: false,
      before_committed_on_all_records: false,
      run_commit_callbacks_on_first_saved_instances_in_transaction: true
    }.each { |name, expected| assert_equal expected, setting.call(name), name.to_s }
    assert_not setting.call(:belongs_to_required_by_default)
  end

  # Timestamps are stored in UTC like the engine's own runs. The app only reads dates in Seoul.
  test "storage stays UTC while the application zone is Seoul" do
    assert_equal :utc, ActiveRecord.default_timezone
    assert_equal "Seoul", Time.zone.name
  end

  test "strict strings are off, as in the engine's own tests" do
    assert_equal "abc", ActiveRecord::Base.connection.select_value(%(SELECT "abc"))
  end

  test "the adapter reports SQLite, which the engine requires" do
    assert_equal "SQLite", ActiveRecord::Base.connection.adapter_name
  end
end
