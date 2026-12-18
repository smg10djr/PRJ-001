require "test_helper"
require_relative "pg_rails_support"
require_relative "../support/inbound_support"

# P07-A: the Rails app on PostgreSQL. PG-15 for Rails (adapter, version, session settings), the receipt API end to end,
# SQLSTATE-based error mapping (23505 by constraint name, 55P03/40P01 BUSY, 57014 not BUSY), IDENTITY ids through
# Wms::Sql.insert, and one audited count-evidence consumption in user mode (approval grant, APPROVER_RECHECK).
class PgRailsTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include WmsPgDatabase
  include InboundApi
  include AuthSupport

  test "PG-15 Rails runs on PostgreSQL 16 with the configured session settings" do
    db = ActiveRecord::Base.connection
    assert_equal "PostgreSQL", db.adapter_name
    assert_operator db.select_value("SHOW server_version_num").to_i, :>=, 160_000
    assert_equal @pg_name, db.select_value("SELECT current_database()")
    assert_equal ["5s", "30s", "read committed"], %w[lock_timeout statement_timeout transaction_isolation].map { |v| db.select_value("SHOW #{v}") }
  end

  test "receipt API end to end: plan, arrival, inspection, receipt, return; replay returns the same answer" do
    plan = ok(:plan, plan_body("P", "PO-1", [100]))
    arrival = ok(:arrival, arrival_body("A", "AR-1", [arr_line(plan["line_ids"][0], 100)]))
    insp = ok(:inspection, inspection_body("I", [insp_line(arrival["line_ids"][0], 90, 10)]))
    body = receipt_body("RC", [{ arrival_line_id: arrival["line_ids"][0], inspection_id: insp["line_ids"][0], confirmed_qty: 90 }])
    first = ok(:receipt, body)
    assert_equal first, ok(:receipt, body)
    ok(:return, return_body("RT", [{ arrival_line_id: arrival["line_ids"][0], return_qty: 10 }]))
    assert_equal [1, 1, 1], [BusinessEngine::WorkEvent.count, BusinessEngine::StockLedger.count, BusinessEngine::Receipt.count]
    assert_invariants_clean
  end

  test "23505 on a document rule answers 409 DOCUMENT_CONFLICT by constraint name; other unique keys stay 500" do
    ok(:plan, plan_body("P1", "PO-9", [10]))
    api(:plan, plan_body("P2", "PO-9", [10]))
    assert_response :conflict
    assert_equal "DOCUMENT_CONFLICT", error_code
    db = ActiveRecord::Base.connection
    dup = assert_raises(ActiveRecord::RecordNotUnique) do
      db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES (900,'WMS','x','h'),(901,'WMS','x','h')")
    end
    assert_equal "uk_command_request", Wms::ErrorMapper.constraint_name(dup)
    assert_equal [500, "DB_ERROR"], Wms::ErrorMapper.call(dup).to_a.first(2)
  end

  test "55P03 and 40P01 are BUSY (503), 57014 is not" do
    other = raw_session
    other.exec("BEGIN")
    other.exec("SELECT * FROM be_period FOR UPDATE")
    db = ActiveRecord::Base.connection
    timeout = assert_raises(ActiveRecord::LockWaitTimeout) do
      db.transaction { db.execute("SET LOCAL lock_timeout='50ms'"); db.execute("SELECT * FROM be_period FOR UPDATE") }
    end
    other.exec("ROLLBACK")
    assert_equal "55P03", timeout.cause.result.error_field(PG::PG_DIAG_SQLSTATE)
    assert_equal [503, "BUSY"], Wms::ErrorMapper.call(timeout).to_a.first(2)
    canceled = assert_raises(ActiveRecord::QueryCanceled) do
      db.transaction { db.execute("SET LOCAL statement_timeout='20ms'"); db.execute("SELECT pg_sleep(1)") }
    end
    assert_equal "57014", canceled.cause.result.error_field(PG::PG_DIAG_SQLSTATE)
    refute Wms::Busy.busy?(canceled)
    assert_equal [500, "DB_ERROR"], Wms::ErrorMapper.call(canceled).to_a.first(2)
    assert Wms::Busy.busy?(ActiveRecord::Deadlocked.new("x"))
    assert Wms::Busy.busy?(BusinessEngine::Error.new("DB_ERROR").tap { |e| e.define_singleton_method(:cause) { timeout } })
  ensure
    other&.close
  end

  test "user mode on PostgreSQL: IDENTITY ids, audited approval and one evidence consumption with the approval grant" do
    setup_auth!
    make_user("counter", "COUNTER", "COUNT_EXECUTOR")
    make_user("boss", "SUPERVISOR")
    grants = Wms::Sql.all("SELECT grant_id FROM scope_grant ORDER BY grant_id").map { |r| r[:grant_id] }
    assert_equal grants.size, grants.uniq.size
    assert grants.all? { |g| g.is_a?(Integer) && g.positive? }
    hold = shortage_fixture!
    id = register_count("counter", hold, ref: "R1")
    Wms::EvidenceService.approve(principal_for("boss"), id)
    result = run_as("counter", "SHORTAGE_COUNT", count_input(hold, id))
    assert_equal "SHORTAGE_COUNT", result["scenario"]
    assert_equal "CONSUMED", evidence_status(id)
    assert_equal grant_id_of("boss", "SUPERVISOR"), Wms::Sql.value("SELECT approved_grant_id FROM count_evidence WHERE evidence_id=?", id)
    assert_equal 1, audit_rows("APPROVER_RECHECK").size
    assert_equal 1, audit_rows("COMMAND_COMMITTED").size
    assert_invariants_clean
    assert_auth_clean
  end
end
require_relative "pg_rails_concurrency"
