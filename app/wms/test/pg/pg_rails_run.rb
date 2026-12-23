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

  # MVP-FIX-01 (FIX-01~03): 적치·피킹 지시 번호(warehouse_task)와 출고 지시 번호(outbound_order) 중복은 409.
  # 실제 명령 경로는 S2·S3 화면 시험(SQLite)이 덮는다. 여기서는 마스터·재고 준비 없이 제약 위반만 직접 일으킨다.
  # 한 문장에 두 행을 넣으면 유일 위반이 외래키 검사보다 먼저 나므로 마스터 행이 없어도 된다.
  DOC_UNIQUE_DEFS = {
    "warehouse_task" => "UNIQUE (warehouse_id, owner_id, task_no)",
    "outbound_order" => "UNIQUE (warehouse_id, owner_id, source_system, ext_order_no, split_no)"
  }.freeze

  def document_constraint_names
    DOC_UNIQUE_DEFS.transform_values do |definition|
      table = DOC_UNIQUE_DEFS.key(definition)
      ActiveRecord::Base.connection.select_values(
        "SELECT conname FROM pg_constraint WHERE contype='u' AND conrelid='#{table}'::regclass AND pg_get_constraintdef(oid)='#{definition}'"
      )
    end
  end

  test "FIX-03 the catalog names of the task and outbound order document keys are in DOCUMENT_CONSTRAINTS" do
    names = document_constraint_names
    names.each do |table, found|
      assert_equal 1, found.size, "#{table}: expected one unique constraint #{DOC_UNIQUE_DEFS[table]}, found #{found.inspect}"
      assert_includes Wms::ErrorMapper::DOCUMENT_CONSTRAINTS, found.first, "#{table}: catalog name #{found.first.inspect} is not in DOCUMENT_CONSTRAINTS"
    end
  end

  test "FIX-01 FIX-02 duplicate outbound order, putaway task and pick task numbers answer 409 DOCUMENT_CONFLICT; a primary key stays 500" do
    db = ActiveRecord::Base.connection
    statements = {
      "outbound_order" => "INSERT INTO outbound_order(outbound_id,warehouse_id,owner_id,ship_to_party_id,ext_order_no,source_system,split_no,status) " \
                          "VALUES (9001,1,1,2,'DUP','WMS',1,'ISSUED'),(9002,1,1,2,'DUP','WMS',1,'ISSUED')",
      "warehouse_task PUTAWAY" => "INSERT INTO warehouse_task(task_id,task_type,status,warehouse_id,owner_id,task_no,assigned_user_id) " \
                                  "VALUES (9001,'PUTAWAY','OPEN',1,1,'DUP',1),(9002,'PUTAWAY','OPEN',1,1,'DUP',1)",
      "warehouse_task PICK" => "INSERT INTO warehouse_task(task_id,task_type,status,warehouse_id,owner_id,task_no,assigned_user_id) " \
                               "VALUES (9003,'PICK','OPEN',1,1,'DUP2',1),(9004,'PICK','OPEN',1,1,'DUP2',1)"
    }
    statements.each do |label, sql|
      error = assert_raises(ActiveRecord::RecordNotUnique, label) { db.execute(sql) }
      result = Wms::ErrorMapper.call(error)
      assert_equal [409, "DOCUMENT_CONFLICT"], result.to_a.first(2), "#{label}: constraint #{Wms::ErrorMapper.constraint_name(error).inspect}"
    end
    pk = assert_raises(ActiveRecord::RecordNotUnique) do
      db.execute("INSERT INTO warehouse_task(task_id,task_type,status,warehouse_id,owner_id,task_no,assigned_user_id) VALUES (9005,'PICK','OPEN',1,1,'A',1),(9005,'PICK','OPEN',1,1,'B',1)")
    end
    assert_equal [500, "DB_ERROR"], Wms::ErrorMapper.call(pk).to_a.first(2), "primary key constraint #{Wms::ErrorMapper.constraint_name(pk).inspect}"
  end

  # MVP-FIX-02 R3 (F2-03): the real registration path (user mode, OUTBOUND role, engine command OUTBOUND_REGISTER), twice with the
  # same order number and a new request key. The second call must end as 409 DOCUMENT_CONFLICT and leave no business row behind.
  test "F2-03 the same outbound order number with a new request key answers 409 DOCUMENT_CONFLICT through the real command path; nothing changes" do
    setup_auth!
    make_user("shipper", "OUTBOUND")
    order = lambda do |key|
      { "request_key" => key, "warehouse_id" => 1, "owner_id" => 1, "ship_to_party_id" => 2, "ext_order_no" => "SO-DUP", "split_no" => 1,
        "lines" => [{ "product_id" => 1, "request_qty" => "5" }] }
    end
    first = run_as("shipper", "OUTBOUND_REGISTER", order.call("OR-1"))
    assert_equal 1, Array(first["line_ids"]).size
    tables = %w[outbound_order outbound_line be_doc_request work_event stock_ledger]
    counts = -> { tables.map { |t| Wms::Sql.value("SELECT count(*) FROM #{t}").to_i } }
    before = counts.call
    assert_equal 1, before.first
    # Row values, not only counts: the first order's rows and its stored result must stay as they were (first column is each table's id).
    rows = -> { tables.to_h { |t| [t, Wms::Sql.all("SELECT * FROM #{t} ORDER BY 1")] } }
    rows_before = rows.call
    assert_equal 1, Wms::Sql.value("SELECT count(*) FROM be_doc_request WHERE request_key='OR-1'").to_i
    error = assert_raises(ActiveRecord::RecordNotUnique) { run_as("shipper", "OUTBOUND_REGISTER", order.call("OR-2")) }
    result = Wms::ErrorMapper.call(error)
    assert_equal [409, "DOCUMENT_CONFLICT"], result.to_a.first(2), "constraint #{Wms::ErrorMapper.constraint_name(error).inspect}"
    assert_equal before, counts.call
    assert_equal rows_before, rows.call, "the first order's rows and be_doc_request.result_data are unchanged"
    assert_equal 0, Wms::Sql.value("SELECT count(*) FROM be_doc_request WHERE request_key='OR-2'").to_i, "the second request key is not kept"
    assert_invariants_clean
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

  test "EXC-01 the exception screen queries and its four commands run on PostgreSQL in user mode" do
    hold = shortage_fixture!
    setup_auth!
    make_user("op", "PICKER", "COUNTER", "COUNT_EXECUTOR")
    make_user("boss", "SUPERVISOR", "ORDER_CANCELLER")
    scope = { warehouse_id: 1, owner_id: 1 }
    query = Wms::ExceptionStatusQuery
    assert_equal [[hold, "0.000 ~ 20.000"]], query.shortage_holds(**scope).map { |r| r.values_at(:hold_id, :range) }
    assert_equal hold, query.shortage_hold(hold, **scope)[:hold_id]
    assert_empty query.pick_lines(**scope)
    assert_equal [["70.000", nil]], query.picked(**scope).map { |r| r.values_at(:open_qty, :return_slice_id) }
    assert_equal [["80.000", "70.000", "10.000"]], query.orders(**scope).map { |r| r.values_at(:request_qty, :picked_qty, :cancellable_qty) }
    id = register_count("op", hold, qty: 9) # one less than the reported shortage explains (ADR-DEV-028)
    assert_equal({ id => { moved: false, excess: 1 } }, query.count_facts([id]))
    Wms::EvidenceService.approve(principal_for("boss"), id)
    assert_equal "11.0", run_as("op", "SHORTAGE_COUNT", count_input(hold, id, qty: 9))["loss_qty"]
    picked = query.picked(**scope).first
    assert_equal 2, picked[:return_slice_id]
    common = { effective_date: WmsTestDatabase::BUSINESS_DAY, outbound_line_id: order_id }
    run_as("op", "PICK_RETURN", common.merge(request_key: "PR", source_id: "PR", commitment_id: picked[:commitment_id], slice_id: 2, return_qty: 70))
    run_as("boss", "OUTBOUND_CANCEL", common.merge(request_key: "OC", source_id: "OC", cancel_qty: 80))
    assert query.count_facts([id])[id][:moved]
    assert_empty query.orders(**scope)
    assert_equal 79, Wms::Sql.value("SELECT on_hand_qty FROM stock_slice WHERE slice_id=2").to_i
    assert_invariants_clean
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
