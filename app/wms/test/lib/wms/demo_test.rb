require "test_helper"

# MVP-S0-05~07 (ADR-DEV-024 M3): demo seed on its own empty SQLite file.
class DemoSetupTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup do
    @path = Rails.root.join("tmp", "test_dbs", "demo-#{Process.pid}-#{SecureRandom.hex(4)}.sqlite3")
    FileUtils.mkdir_p(@path.dirname)
    base = ActiveRecord::Base.configurations.configs_for(env_name: "test", name: "primary").configuration_hash
    ActiveRecord::Base.establish_connection(base.merge(database: @path.to_s))
    @saved_admins = Rails.configuration.x.wms.account_admins
  end

  teardown do
    Rails.configuration.x.wms.account_admins = @saved_admins
    ActiveRecord::Base.connection_pool.disconnect!
    FileUtils.rm_f(Dir["#{@path}*"])
    ActiveRecord::Base.establish_connection(:test)
  end

  def allowed?(user_id, action) = Wms::Grants.open_for(user_id, 1, 1, action).any?
  def count(sql) = Wms::Sql.value(sql).to_i

  test "S0-05 empty development database: tables, users, grants and audit rows" do
    users = Wms::Demo.setup!(env: "development")

    assert_equal %w[demo-operator demo-manager demo-viewer], users.keys
    assert_equal "2026-12-15", Wms::Sql.value("SELECT business_day FROM be_period WHERE status='OPEN'")
    assert_equal 5, count("SELECT count(*) FROM wms_user") # system (DISABLED), admin, three bundle users
    assert_equal 4, count("SELECT count(*) FROM wms_user WHERE status='ACTIVE' AND issuer='urn:wms:dev'")
    assert_equal 1 + 12 + 16 + 1, count("SELECT count(*) FROM scope_grant WHERE revoked_at IS NULL")
    assert_equal 3, count("SELECT count(*) FROM auth_audit WHERE kind='USER_CREATED'")
    assert_equal 30, count("SELECT count(*) FROM auth_audit WHERE kind='GRANTED'") # SCN-02: LOSS_EXECUTOR, EXCEPTION_MANAGER; ADR-DEV-034: MASTER_MANAGER
    assert_equal 0, count("SELECT count(*) FROM auth_audit WHERE kind='DENIED'")
    assert_equal @saved_admins, Rails.configuration.x.wms.account_admins, "global authority is not left behind"
  end

  test "S0-06 bundle permissions" do
    u = Wms::Demo.setup!(env: "development")
    op, mg, vw = u.values_at("demo-operator", "demo-manager", "demo-viewer")

    %w[INBOUND_REGISTER ARRIVAL_REGISTER INSPECTION_REGISTER RECEIPT_CONFIRM CUSTODY_RETURN STOCK_READ].each do |action|
      assert allowed?(op, action), "operator #{action}"
      assert allowed?(mg, action), "manager #{action}"
    end
    %w[PUTAWAY_TASK_CREATE PUTAWAY_EXECUTE].each do |action| # MVP S2
      assert allowed?(op, action), "operator #{action}"
      assert allowed?(mg, action), "manager #{action}"
      refute allowed?(vw, action), "viewer #{action}"
    end
    %w[OUTBOUND_REGISTER STOCK_RESERVE STOCK_ALLOCATE PICK_TASK_CREATE PICK_EXECUTE OUTBOUND_CHECK SHIP_CONFIRM].each do |action| # MVP S3
      assert allowed?(op, action), "operator #{action}"
      assert allowed?(mg, action), "manager #{action}"
      refute allowed?(vw, action), "viewer #{action}"
    end
    %w[PICK_SHORTAGE PICK_RETURN].each { |action| assert_equal [true, true, false], [op, mg, vw].map { |id| allowed?(id, action) }, action } # EXC-01
    %w[EVIDENCE_REGISTER SHORTAGE_COUNT].each { |action| assert_equal [true, false, false], [op, mg, vw].map { |id| allowed?(id, action) }, action }
    %w[EVIDENCE_APPROVE EVIDENCE_CANCEL OUTBOUND_CANCEL].each { |action| assert_equal [false, true, false], [op, mg, vw].map { |id| allowed?(id, action) }, action }
    %w[STOCK_HOLD RELEASE_HOLD].each do |action| # MVP S4
      assert allowed?(op, action), "operator #{action}"
      assert allowed?(mg, action), "manager #{action}"
      refute allowed?(vw, action), "viewer #{action}"
    end
    %w[DAY_OPEN DAY_CLOSE].each do |action| # ADR-DEV-026
      assert allowed?(mg, action), "manager #{action}"
      [op, vw].each { |user| refute allowed?(user, action), action }
    end
    refute allowed?(op, "AUDIT_READ")
    assert allowed?(mg, "AUDIT_READ")
    assert allowed?(vw, "STOCK_READ")
    %w[INBOUND_REGISTER RECEIPT_CONFIRM AUDIT_READ USER_ADMIN].each { |action| refute allowed?(vw, action), "viewer #{action}" }
    refute allowed?(op, "USER_ADMIN")
  end

  test "S0-07 refused outside development and on a database that is not empty, without changes" do
    %w[test production].each do |env|
      assert_raises(Wms::Demo::SetupRefused, env) { Wms::Demo.setup!(env: env) }
    end
    assert_empty ActiveRecord::Base.connection.tables, "nothing was created"

    Wms::Demo.setup!(env: "development")
    before = count("SELECT count(*) FROM wms_user")
    assert_raises(Wms::Demo::SetupRefused) { Wms::Demo.setup!(env: "development") }
    assert_equal before, count("SELECT count(*) FROM wms_user")
  end
end
