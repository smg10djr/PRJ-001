require "test_helper"

# MT-10 (ADR-DEV-034): 이미 만든 DB 에 열과 유일 인덱스를 더해도 행과 재고 수량은 그대로다.
class Wms::MasterInstallTest < ActiveSupport::TestCase
  include WmsTestDatabase

  # 18_master_data 가 없던 때의 DB 로 바꾼다.
  def old_database!
    path = wms_db_path
    ActiveRecord::Base.connection_pool.disconnect!
    FileUtils.rm_f(Dir["#{path}*"])
    db = SQLite3::Database.new(path.to_s)
    (Wms::EngineSchema::FILES - ["18_master_data"]).each { |name| db.execute_batch(File.read(Wms::EngineSchema::DIR.join("#{name}.sql"), encoding: "UTF-8")) }
    db.execute_batch(Wms::SystemInstall.ddl)
    yield db if block_given?
    db.close
    Wms::EngineSchema.reset_models!
  end

  def rows(table) = Wms::Sql.all("SELECT * FROM #{table}").map { |r| r.except(:owner_id, :active, :location_code) }
  def backups = Dir["#{wms_db_path}.mst01-backup-*"]

  test "MT-10 install keeps every row, makes a backup and does nothing the second time" do
    old_database!
    refute_predicate Wms::MasterInstall, :installed?
    tables = Wms::Sql.conn.tables.sort
    before = tables.to_h { |t| [t, rows(t)] }
    backup = Wms::MasterInstall.call
    assert_equal [backup], backups
    assert_equal before, tables.to_h { |t| [t, rows(t)] }
    assert_predicate Wms::MasterInstall, :installed?
    assert_equal [[1, 1]], Wms::Sql.all("SELECT owner_id, active FROM product").map(&:values)
    assert_equal [[1, nil], [2, 1], [3, 1]], Wms::Sql.all("SELECT party_id, owner_id FROM party").map(&:values)
    assert_equal :already, Wms::MasterInstall.call
    assert_equal 1, backups.size
    copy = SQLite3::Database.new(backups.first, readonly: true)
    assert_equal 3, copy.get_first_value("SELECT count(*) FROM party")
    copy.close
    assert_invariants_clean
  end

  test "MT-10 an old database and a new one have the same tables and indexes" do
    shape = -> { Wms::Sql.all("SELECT name, sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name") }
    fresh = shape.call
    old_database!
    Wms::MasterInstall.call
    assert_equal fresh, shape.call
  end

  test "MT-10 duplicate codes or a product shared by two owners stop the install and nothing is added" do
    { "duplicate codes" => "INSERT INTO product(product_id,product_code) VALUES(2,'NB01'); INSERT INTO stock_avail_ctrl VALUES(1,1,2,0)",
      "several owners" => "INSERT INTO stock_avail_ctrl VALUES(1,2,1,0)" }.each do |reason, sql|
      old_database! { |db| db.execute_batch(sql) }
      error = assert_raises(Wms::MasterInstall::Refused) { Wms::MasterInstall.call }
      assert_includes error.message, reason
      assert_equal :none, Wms::MasterInstall.state(Wms::Sql.conn.raw_connection), reason
    end
  end
end
