require "test_helper"

class Wms::ShortageUpgradeTest < ActiveSupport::TestCase
  include WmsTestDatabase

  test "OPS-01 legacy constraints are replaced once and the original remains readable" do
    db = Wms::Sql.conn.raw_connection
    table = db.get_first_value("SELECT sql FROM sqlite_master WHERE name='shortage_entry'")
    db.execute("DROP VIEW v_shortage_status")
    db.execute("DROP TABLE shortage_entry")
    db.execute(table.gsub(",'REOPEN'", ""))
    db.execute("CREATE VIEW v_shortage_status AS SELECT case_id FROM shortage_entry")
    before = Wms::MasterInstall.counts(db)
    path = Wms::ShortageUpgrade.call
    backup = SQLite3::Database.new(path, readonly: true)
    refute_includes backup.get_first_value("SELECT sql FROM sqlite_master WHERE name='shortage_entry'"), "REOPEN"
    assert_equal before, Wms::MasterInstall.counts(db)
    assert_equal :already, Wms::ShortageUpgrade.call
    assert_empty db.execute("SELECT reopened_qty FROM v_shortage_status")
  ensure
    backup&.close
    File.delete(path) if path.is_a?(String) && File.file?(path)
  end
end
