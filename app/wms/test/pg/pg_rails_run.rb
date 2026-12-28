require "test_helper"
require_relative "pg_rails_support"
require_relative "../support/inbound_support"
require_relative "../support/outbound_chain"
require_relative "../support/ontology_checks"

# P07-A: the Rails app on PostgreSQL. PG-15 for Rails (adapter, version, session settings), the receipt API end to end,
# SQLSTATE-based error mapping (23505 by constraint name, 55P03/40P01 BUSY, 57014 not BUSY), IDENTITY ids through
# Wms::Sql.insert, and one audited count-evidence consumption in user mode (approval grant, APPROVER_RECHECK).
class PgRailsTest < ActionDispatch::IntegrationTest
  include WmsTestDatabase
  include WmsPgDatabase
  include InboundApi
  include AuthSupport
  include OutboundChain
  include OntologyChecks

  test "ONT-06 the ontology map runs on PostgreSQL with the numbers of the screens" do
    add_masters!
    chain!("M", owner: 1, qty: 90)
    chain!("T", owner: 2, qty: 40)
    engine("INBOUND_REGISTER", { warehouse_id: 1, owner_id: 1, request_key: "OPEN", doc_no: "OPEN", lines: [{ product_id: 1, plan_base_qty: 7 }] }) # still to come
    assert_ontology_matches_schema
    assert_ontology_agrees_with_screens
    assert_equal ["40.000"], ontology_rows({ find: "재고", totals: ["합계 현재고"] }, pairs: OTHER).pluck("합계 현재고")
    day = Wms::Sql.value("SELECT CAST(max(arrived_at) AT TIME ZONE 'Asia/Seoul' AS date) FROM arrival").to_s
    assert_equal [{ "건수" => 1 }], ontology_rows({ find: "도착행", conditions: [["도착문서.도착일", "같음", day]], totals: ["건수"] })
    assert_match(/종류/, ontology_refusal({ find: "재고", conditions: [["번호", "같음", "abc"]], totals: ["건수"] }))
  end

  test "OPS-05 PostgreSQL master screen creates and edits with history" do
    Wms::Demo.seed_users!
    secret = SecureRandom.hex(20)
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: secret)
    headers = { "User-Agent" => "Mozilla/5.0 Chrome/130.0.0.0 Safari/537.36" }
    post "/ui/login", params: { subject: "demo-manager", dev_secret: secret }, headers: headers
    assert_redirected_to "/ui"
    path = "/ui/masters/products?warehouse_id=1&owner_id=1"
    post path, params: { code: "PG-01", name: "원본", base_uom: "BOX" }, headers: headers
    assert_response :see_other
    id = Wms::Sql.value("SELECT product_id FROM product WHERE product_code='PG-01'")
    get "#{path}&id=#{id}", headers: headers
    assert_response :success
    version = css_select("#masters_state input[name=version]").first["value"]
    post "/ui/masters/products/edit?warehouse_id=1&owner_id=1", params: { id: id, name: "수정", version: version }, headers: headers
    assert_response :see_other
    assert_equal "수정", Wms::Sql.value("SELECT name FROM product WHERE product_id=?", id)
    assert_equal 2, Wms::Sql.value("SELECT count(*) FROM sys_event")
  end

  test "OPS-04 PG19 closes daily quantities and carries idle slices into the month" do
    db = ActiveRecord::Base.connection
    skip "PG19 only" unless db.database_version.to_i / 10_000 == 19

    travel_to Date.new(2027, 1, 2)
    BusinessEngine::QuantityClose.install!(db)
    close = lambda do |date|
      BusinessEngine::Executor.call("DAY_CLOSE", { request_key: "close-#{date}", expected_day: date.iso8601,
        confirm_open_work: 100 }, authorize: ->(*) { true })
    end
    first = Date.new(2026, 12, 1)
    last = first.end_of_month
    (first...first+14).each { |date| close.call(date) }
    plan = ok(:plan, plan_body("P", "PO-1", [100]))
    arrival = ok(:arrival, arrival_body("A", "AR-1", [arr_line(plan["line_ids"][0], 100)]))
    insp = ok(:inspection, inspection_body("I", [insp_line(arrival["line_ids"][0], 90, 10)]))
    ok(:receipt, receipt_body("RC", [{ arrival_line_id: arrival["line_ids"][0], inspection_id: insp["line_ids"][0], confirmed_qty: 90 }]))
    service = BusinessEngine::QuantityClose.new(db)
    assert_raises(BusinessEngine::Error) { db.transaction { service.month!(last) } }
    (first+14..last).each { |date| close.call(date) }
    assert_equal 90, db.select_value("SELECT sum(receipt_qty) FROM stock_daily")
    Wms::Demo.seed_users!
    secret = SecureRandom.hex(20)
    configure_wms(auth_mode: "user", dev_login: true, dev_login_secret: secret)
    headers = { "User-Agent" => "Mozilla/5.0 Chrome/130.0.0.0 Safari/537.36" }
    Ui::SessionsController::ATTEMPT_STORE.clear
    %w[demo-viewer demo-manager].each do |subject|
      post "/ui/login", params: { subject: subject, dev_secret: secret }, headers: headers
      assert_redirected_to "/ui"
      2.times do
        post "/ui/business-day/month", params: { month: "2026-12" }, headers: headers
        assert_response(subject == "demo-manager" ? :see_other : :forbidden)
      end
    end
    assert_equal 1, db.select_value("SELECT count(*) FROM sys_event WHERE operation='month_close'")
    get "/ui/business-day?month=2026-12", headers: headers
    assert_response :success
    assert_select "caption", text: "월 확정 수량"
    assert_equal 90, db.select_value("SELECT sum(closing_qty) FROM stock_monthly")
    assert_equal db.select_value("SELECT count(*) FROM stock_slice"), db.select_value("SELECT count(*) FROM stock_monthly")
    assert_equal 31, db.select_value("SELECT count(day_digest) FROM be_period")
    close.call(last+1)
    db.execute("DELETE FROM stock_daily")
    get "/ui/business-day?month=2026-12", headers: headers
    assert_select "caption", text: "월 확정 수량", count: 0
    assert_raises(BusinessEngine::Error) { db.transaction { service.month!(last) } }
  end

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
    board = Wms::ExceptionBoardQuery
    undo = -> { board.detail(**scope, line_id: "o#{order_id}") }
    assert_equal [hold, "0 ~ 20"], query.shortage_hold(hold, **scope).values_at(:hold_id, :range)
    line = "c#{board.case_of_hold(hold)}"
    assert_equal [[line, :count, "등록 대기", 20, 10], ["o#{order_id}", :undo, "예약 대기", nil, nil]], board.rows(**scope).map { |r| [r[:line_id], r[:kind], r[:status][:text], r[:book]&.to_i, r[:short]&.to_i] }
    [{ "doc" => "x" }, { "location" => "9" }, { "product" => "999" }].each { |none| assert_empty board.rows(**scope, filters: none) }
    assert_equal board.rows(**scope).pluck(:line_id), board.rows(**scope, filters: { "product" => "1" }).pluck(:line_id)
    assert_equal [line], board.rows(**scope, filters: { "location" => "2" }).pluck(:line_id)
    assert_equal [%w[pick_return order_cancel], [70, 10], {}], [undo.call[:open], undo.call[:undo].values_at("pick_return", "order_cancel").map(&:to_i), undo.call[:returns]]
    id = register_count("op", hold, qty: 9) # one less than the reported shortage explains (ADR-DEV-028)
    assert_equal({ id => { moved: false, excess: 1 } }, query.count_facts([id]))
    assert_equal ["승인 대기", 9, 1], board.detail(**scope, line_id: line).then { |d| [d[:status][:text], d[:count][:counted].to_i, d[:count][:excess].to_i] }
    Wms::EvidenceService.approve(principal_for("boss"), id)
    assert_equal "11.0", run_as("op", "SHORTAGE_COUNT", count_input(hold, id, qty: 9))["loss_qty"]
    assert_equal ["미해결", %w[assign]], board.detail(**scope, line_id: line).then { |d| [d[:status][:text], d[:open]] }
    picked = undo.call[:returns].values.first.first
    assert_equal 2, picked[:slice_id]
    common = { effective_date: WmsTestDatabase::BUSINESS_DAY, outbound_line_id: order_id }
    run_as("op", "PICK_RETURN", common.merge(request_key: "PR", source_id: "PR", commitment_id: picked[:commitment_id], slice_id: 2, return_qty: 70))
    run_as("boss", "OUTBOUND_CANCEL", common.merge(request_key: "OC", source_id: "OC", cancel_qty: 80))
    assert query.count_facts([id])[id][:moved]
    assert_equal [[line, true]], board.rows(**scope).map { |r| r.values_at(:line_id, :done) }
    assert_equal ["주문 취소로 줄임", "피킹 부족"], board.history(line_id: line).pluck(:verb)
    assert_equal 79, Wms::Sql.value("SELECT on_hand_qty FROM stock_slice WHERE slice_id=2").to_i
    assert_invariants_clean
  end

  test "SCN-02 the added queries and the seven commands run on PostgreSQL in user mode" do
    setup_auth!
    make_user("op", "INBOUND", "OUTBOUND", "PICKER", "SHIPPER", "COUNTER", "LOSS_EXECUTOR")
    make_user("boss", "SUPERVISOR", "EXCEPTION_MANAGER")
    day = { effective_date: WmsTestDatabase::BUSINESS_DAY }
    scope = { warehouse_id: 1, owner_id: 1 }
    query = Wms::ExceptionStatusQuery
    plan = run_as("op", "TRANSFER_PLAN_REGISTER", scope.merge(request_key: "TP", doc_no: "TP", lines: [{ product_id: 1, plan_base_qty: 7 }]))["line_ids"].first
    revise = scope.merge(request_key: "RV", lines: [{ inbound_line_id: plan, revision_no: 1, plan_base_qty: 6 }])
    run_as("op", "INBOUND_REVISE", revise)
    assert_equal "STALE_REVISION", assert_raises(BusinessEngine::Error) { run_as("op", "INBOUND_REVISE", revise.merge(request_key: "RV2")) }.message
    assert_equal ["이동", 2, "6.000"], Wms::InboundStatusQuery.lines(**scope).find { |r| r[:inbound_line_id] == plan }.values_at(:type_name, :revision_no, :plan_qty)

    lab.run(13) # 50 of 80 picked
    line = day.merge(outbound_line_id: order_id)
    board = Wms::ExceptionBoardQuery
    order = -> { board.detail(**scope, line_id: "o#{order_id}") }
    undo = -> { order.call[:undo].values_at("unreserve", "deallocate", "task_cancel", "pick_return", "order_cancel").map(&:to_i) }
    claim = order.call[:claims].find { |c| c[:stage] == "ALLOCATED" }
    assert_equal [0, 0, 30, 50, 30], undo.call
    run_as("op", "PICK_TASK_CANCEL", line.merge(request_key: "TC", source_id: "TC", task_line_id: task_id, cancel_qty: 10))
    assert_equal [0, 10, 20, 50, 30], undo.call
    run_as("op", "STOCK_DEALLOCATE", line.merge(request_key: "DA", source_id: "DA", commitment_id: claim[:commitment_id], release_qty: 10))
    assert_equal [10, 0, 20, 50, 30], undo.call
    run_as("op", "STOCK_UNRESERVE", line.merge(request_key: "UR", source_id: "UR", release_qty: 10))
    assert_equal [0, 0, 20, 50, 30], undo.call

    picked = order.call[:returns].keys.first
    check = run_as("op", "OUTBOUND_CHECK", scope.merge(request_key: "QC", lines: [{ commitment_id: picked, pass_qty: 40, fail_qty: 10 }]))["line_ids"].first
    failed = -> { board.detail(**scope, line_id: "f#{check}") }
    assert_equal ["처분 대기", 10, %w[dispose loss_register]], [failed.call[:status][:text], failed.call[:failed].to_i, failed.call[:open]]
    assert_equal [0, 0, 20, 40, 30], undo.call
    dispose = ->(name, kind, qty, evidence) { run_as(name, "CHECK_DISPOSE", line.merge(request_key: "Q#{kind}", source_id: "Q#{kind}", check_id: check, evidence_id: evidence, disposition: kind, dispose_qty: qty)) }
    assert_equal "DENIED", assert_raises(BusinessEngine::Error) { dispose.call("op", "PASS", 1, check) }.message
    dispose.call("boss", "PASS", 1, check)
    dispose.call("boss", "DAMAGE", 2, check)
    wrong = dispose.call("boss", "WRONG_PICK", 3, check)
    assert_equal [@users["boss"]], Wms::Sql.all("SELECT DISTINCT manager_id FROM check_action").pluck(:manager_id)
    count = Wms::EvidenceService.register(principal_for("op"), purpose: "MISSING", issuer: "T", source_ref: "L1", counted_qty: "1", check_id: check)
    assert_equal({ count => { moved: false, excess: 0, check_id: check } }, query.count_facts([count]))
    assert_equal "분실 승인 대기", failed.call[:status][:text]
    Wms::EvidenceService.approve(principal_for("boss"), count)
    dispose.call("op", "MISSING", 3, count)
    assert_equal 1, failed.call[:failed].to_i
    assert_equal ["분실 처분", "오피킹 처분", "파손 처분", "정상 처분"], board.history(line_id: "f#{check}").pluck(:verb)

    assert_equal %w[분실 오피킹 파손], board.rows(**scope).select { |r| r[:kind] == :short }.pluck(:kind_name)
    run_as("boss", "SHORTAGE_ASSIGN", line.merge(request_key: "AS", source_id: "AS", case_id: wrong["case_id"], assignee_id: @users["op"]))
    assert_includes query.assignees(**scope).pluck(:user_id), @users["op"]
    assert_equal @users["op"], board.detail(**scope, line_id: "c#{wrong["case_id"]}")[:assignee_id]
    assert_invariants_clean
  end

  test "UI-DESIGN-07 the stock screen queries run on PostgreSQL and agree with v_availability" do
    setup_auth!
    make_user("counter", "COUNTER", "COUNT_EXECUTOR")
    shortage_fixture!
    pair = { warehouse_id: 1, owner_id: 1 }
    board = Wms::StockBoardQuery
    product = board.products(**pair, product_id: 1)[:rows].sole
    assert_equal Wms::Sql.value("SELECT raw_available FROM v_availability WHERE warehouse_id=1 AND owner_id=1 AND product_id=1").to_d, product[:available]
    assert_equal product, board.products(**pair, product_id: 1, limit: 1, before_id: 2)[:rows].sole
    slices = board.describe(Wms::StockQuery.slices(**pair, include_empty: false, product_id: 1)[:slices])
    assert_equal product[:on_hand], slices.sum { |s| s[:on_hand] }
    [Wms::InboundBoardQuery, Wms::OutboundBoardQuery, Wms::HoldBoardQuery].each do |list| # UI-LOOKUP-01: the chosen number
      assert_equal [list.rows(**pair).size, 0], %w[1 999].map { |id| list.rows(**pair, filters: { "product" => id }).size }
    end
    [Wms::InboundBoardQuery, Wms::OutboundBoardQuery].each { |list| assert_empty list.rows(**pair, filters: { "party" => "999" }) }
    counting = slices.select { |s| s[:status][:text] == "실사 중" }.sole
    refute counting[:holdable]
    assert_equal counting, board.find_slice(**pair, slice_id: counting[:slice_id])
    assert_equal slices.size, board.slices_of(**pair, product_id: 1)[:rows].size
    assert_equal slices.size, board.tree(**pair).sum { |zone| zone[:count] }
    storage = board.tree(**pair).find { |zone| zone[:type] == "STORAGE" }[:count]
    assert_equal storage, Wms::StockQuery.slices(**pair, include_empty: false, location_type: "STORAGE")[:slices].size
  end

  test "MST-01 the master columns and unique keys exist on PostgreSQL, screens show the location code, and a stopped product is refused" do
    shortage_fixture!
    setup_auth!
    make_user("op", "INBOUND")
    db = ActiveRecord::Base.connection
    pair = { warehouse_id: 1, owner_id: 1 }
    assert_predicate Wms::MasterInstall, :installed?
    assert_equal Wms::MasterInstall::INDEXES, db.select_values("SELECT indexname FROM pg_indexes WHERE schemaname=current_schema() AND indexname IN ('uk_location_code','uk_lot_no','uk_party_code','uk_product_code') ORDER BY 1")
    slice = Wms::StockBoardQuery.describe(Wms::StockQuery.slices(**pair, include_empty: false)[:slices]).first
    assert_equal slice[:location_id].to_s, slice[:location]
    db.execute("UPDATE location SET location_code='A-01-01' WHERE location_id=#{slice[:location_id]}")
    assert_equal "A-01-01", Wms::StockBoardQuery.find_slice(**pair, slice_id: slice[:slice_id])[:location]
    db.execute("UPDATE product SET active=0 WHERE product_id=1")
    plan = pair.merge(request_key: "OFF", doc_no: "OFF", lines: [{ product_id: 1, plan_base_qty: 1 }])
    stopped = ->(code, input) { assert_raises(BusinessEngine::Error) { run_as("op", code, input) }.message }
    assert_equal "PRODUCT_STOPPED", stopped.call("TRANSFER_PLAN_REGISTER", plan)
    db.execute("UPDATE product SET active=1 WHERE product_id=1")
    assert_equal 1, run_as("op", "TRANSFER_PLAN_REGISTER", plan)["line_ids"].size
    party = db.select_value("SELECT party_id FROM party WHERE owner_id=1 ORDER BY 1 LIMIT 1")
    db.execute("UPDATE party SET active=0 WHERE party_id=#{party}")
    assert_equal "PARTY_STOPPED", stopped.call("INBOUND_REGISTER", plan.merge(request_key: "OFF2", doc_no: "OFF2", source_party_id: party))
    dock = db.select_value("SELECT location_id FROM location WHERE location_type='RECEIVING'")
    db.execute("UPDATE location SET active=0 WHERE location_id=#{dock}")
    assert_equal "LOCATION_STOPPED", stopped.call("ARRIVAL_REGISTER", pair.merge(request_key: "OFF3", doc_no: "OFF3", dock_location_id: dock, lines: [{ inbound_line_id: 1, actual_product_id: 1, arrived_base_qty: 1 }]))
    choices = Wms::MasterChoices.new(**pair)
    assert_equal [%w[1], []], [Wms::MasterQuery.lookup(:products, **pair, q: "nb").first.map { |row| row[:id].to_s }, choices.list(:locations, "RECEIVING")]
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
