require "test_helper"
require_relative "../../support/proposal_support"

# LLM-04: the inbound order, inspection and receipt proposals through the services. T01, T04, T05, T06, T07, T10, T14 and
# T15 for each command. The arrival has its own files. Expected quantities are written by hand.
class Wms::ProposalInboundKindsTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }

  def exec(sql) = ActiveRecord::Base.connection.execute(sql)
  def on_hand = Wms::Sql.value("SELECT ROUND(COALESCE(SUM(on_hand_qty),0),3) FROM stock_slice").to_d

  # One valid proposal input per command. The basis is made once.
  def inputs
    @inputs ||= { "INBOUND_REGISTER" => inbound_input, "INSPECTION_REGISTER" => inspection_input(arrived_line("I", 10)),
                  "RECEIPT_CONFIRM" => receipt_input(prepare_receipt_basis("R", arrived_qty: 10, pass_qty: 7)) }
  end

  def assert_refused(code, action, input, line_no: nil)
    before = snapshot("auth_audit")
    error = assert_code(code, input.inspect) { publish(action, input) }
    assert_equal [line_no], [error.line_no], "#{code} #{input}"
    assert_equal before, snapshot("auth_audit"), code
  end

  test "T01 publishing stores one pending row and no business row; confirming runs the command once and links its result" do
    inputs.each do |action, input|
      before = snapshot("llm_proposal")
      row = publish(action, input)
      assert_equal before, snapshot("llm_proposal"), action
      assert_equal ["PENDING", action, 1, 1], row.values_at(:status, :action_code, :warehouse_id, :owner_id)
      result = confirm(row)
      stored = proposal(row)
      kind = Wms::ProposalKind.fetch(action)
      assert_equal "CONFIRMED", stored[:status]
      assert_equal result, kind.result(stored)
      assert_equal 1, stored.values_at(:doc_request_id, :command_id).compact.size
      after = snapshot("auth_audit")
      assert_equal result, confirm(row), "a second press returns the same result"
      assert_equal after, snapshot("auth_audit")
      assert_equal [action, action], [audits("COMMAND_COMMITTED").last[:action_code], audits("REPLAY_ALLOWED").last[:action_code]]
    end
    assert_invariants_clean
  end

  test "T01 the stored business rows are the proposed ones, and only the receipt adds stock" do
    confirm(publish("INBOUND_REGISTER", inbound_input(source_party_id: 3, effective_date: BUSINESS_DAY, lines: [{ "product_id" => 1, "plan_base_qty" => "2.5" }, { "product_id" => 1, "plan_base_qty" => 3 }])))
    assert_equal [["ASN-NEW", 3, 1, 2.5], ["ASN-NEW", 3, 2, 3]],
                 Wms::Sql.all("SELECT o.doc_no, o.source_party_id, l.line_no, l.plan_base_qty FROM inbound_order o JOIN inbound_line l ON l.inbound_id=o.inbound_id WHERE o.doc_no='ASN-NEW' ORDER BY l.line_no").map(&:values)
    line = arrived_line("I", 10)
    confirm(publish("INSPECTION_REGISTER", inspection_input(line)))
    assert_equal [6, 1, "ACTIVE", 1], Wms::Sql.one("SELECT pass_qty, fail_qty, status, portion_no FROM inspection WHERE arrival_line_id=?", line).values
    assert_equal 0, on_hand
    confirm(publish("RECEIPT_CONFIRM", receipt_input(prepare_receipt_basis("R", arrived_qty: 10, pass_qty: 7))))
    assert_equal [4, 4], [on_hand, Wms::Sql.value("SELECT SUM(on_hand_delta) FROM stock_ledger")]
    assert_invariants_clean
  end

  test "T01 one server value or one missing field is refused for every command" do
    inputs.each do |action, input|
      assert_refused("FIELDS", action, input.merge("request_key" => "x"))
      input.each_key { |name| assert_refused("FIELDS", action, input.except(name)) }
      line = input["lines"].first
      line.each_key { |name| assert_refused("LINE_FIELDS", action, input.merge("lines" => [line, line.except(name)]), line_no: 2) }
      assert_refused("LINES", action, input.merge("lines" => []))
      assert_refused("LINES", action, input.merge("lines" => [line] * 101))
    end
  end

  test "T10 inbound order: what is refused, with the line" do
    line = { "product_id" => 1, "plan_base_qty" => "5" }
    refused = ->(code, no = nil, **over) { assert_refused(code, "INBOUND_REGISTER", inbound_input(**over), line_no: no) }
    refused.("DOCUMENT_CONFLICT", doc_no: "ASN-DEMO-01")
    refused.("NOT_FOUND", source_party_id: 999)
    refused.("NOT_FOUND", 2, lines: [line, line.merge("product_id" => 999)])
    refused.("QTY", 2, lines: [line, line.merge("plan_base_qty" => "0.000")])
    refused.("PRECISION", 1, lines: [line.merge("plan_base_qty" => "1.0001")])
    refused.("DOC_NO", doc_no: "a b")
    refused.("DATE", effective_date: "2026-02-30")
    refused.("PERIOD_MISMATCH", effective_date: (Date.parse(BUSINESS_DAY) - 1).iso8601)
    refused.("PERIOD_MISSING", effective_date: "2031-01-01")
  end

  test "T10 inspection: over the arrived quantity, a used portion, another owner and zero" do
    line = arrived_line("I", 10)
    engine_issue("INSPECTION_REGISTER", "PRE", [{ arrival_line_id: line, portion_no: 1, pass_qty: 2, fail_qty: 1 }])
    row = ->(portion, pass, fail) { { "arrival_line_id" => line, "portion_no" => portion, "pass_qty" => pass, "fail_qty" => fail } }
    refused = ->(code, no, *lines, **over) { assert_refused(code, "INSPECTION_REGISTER", inspection_input(line, lines: lines, **over), line_no: no) }
    refused.("INSPECTION_LIMIT", 2, row.(2, "4", "0"), row.(3, "3", "0.001"))
    refused.("DOCUMENT_CONFLICT", 1, row.(1, "1", "0"))
    refused.("DOCUMENT_CONFLICT", 2, row.(2, "1", "0"), row.(2, "1", "0"))
    refused.("QTY", 1, row.(2, "0", "0.000"))
    refused.("RANGE", 1, row.(10**10, "1", "0"))
    refused.("NOT_FOUND", 1, row.(2, "1", "0").merge("arrival_line_id" => 999))
    preview = JSON.parse(publish("INSPECTION_REGISTER", inspection_input(line, lines: [row.(2, "4", "0"), row.(3, "2.5", "0.5")]))[:preview_json])
    assert_equal %w[10.000 2.000 1.000 7.000 0.000], preview["arrivals"][0].values_at("arrived", "prior_pass", "prior_fail", "added", "remaining")
    assert_equal [{ "unit" => "EA", "pass" => "6.500", "fail" => "0.500" }], preview["totals"]
  end

  test "T10 receipt: over the passed quantity, a used slip, mixed plans, a wrong pair and another day" do
    first = prepare_receipt_basis("R1", arrived_qty: 10, pass_qty: 7).stringify_keys
    other = prepare_receipt_basis("R2", arrived_qty: 10).stringify_keys
    line = ->(basis, qty) { basis.merge("confirmed_qty" => qty) }
    refused = ->(code, no, *lines, **over) { assert_refused(code, "RECEIPT_CONFIRM", receipt_input(first, lines: lines, **over), line_no: no) }
    refused.("PASS_LIMIT", 2, line.(first, "4"), line.(first, "3.001"))
    refused.("MIXED_PLAN", 2, line.(first, "1"), line.(other, "1"))
    refused.("BASIS", 1, line.(first.merge("inspection_id" => other["inspection_id"]), "1"))
    refused.("BASIS", 1, line.(first.merge("inspection_id" => 999), "1"))
    refused.("NOT_FOUND", 2, line.(first, "1"), line.(first.merge("arrival_line_id" => 999), "1"))
    refused.("PERIOD_MISMATCH", nil, line.(first, "1"), effective_date: (Date.parse(BUSINESS_DAY) - 1).iso8601)
    refused.("KEY", nil, line.(first, "1"), source_id: "a b")
    confirm(publish("RECEIPT_CONFIRM", receipt_input(first)))
    refused.("DUPLICATE_EVENT", nil, line.(first, "1"))
    refused.("PASS_LIMIT", 1, line.(first, "3.001"), source_id: "SLIP-2")
    confirm(publish("RECEIPT_CONFIRM", receipt_input(first, qty: "3", source_id: "SLIP-2")))
    assert_equal 7, on_hand
    assert_invariants_clean
  end

  # Rows no engine command makes today. Each is refused at publish with the code the engine gives for the same input.
  test "T10 receipt: a cancelled inspection, a missing control row, an unknown product, a plan that does not match and a closed day" do
    basis = prepare_receipt_basis("R", arrived_qty: 10)
    input = receipt_input(basis)
    line = basis[:arrival_line_id]
    { "UPDATE inspection SET status='CANCELLED'" => ["INACTIVE", 1], "DELETE FROM stock_avail_ctrl" => ["CTRL_MISSING", 1],
      "UPDATE arrival_line SET actual_product_id=NULL WHERE arrival_line_id=#{line}" => ["UNKNOWN_PRODUCT", 1],
      "UPDATE inbound_order SET owner_id=2 WHERE doc_no='PR'" => ["BASIS", 1], "UPDATE be_period SET status='CLOSED'" => ["CLOSED", nil] }.each do |sql, (code, no)|
      Wms::Sql.conn.execute("PRAGMA foreign_keys=OFF")
      ActiveRecord::Base.transaction do
        exec(sql)
        preview = Wms::ReceiptPreview.build(Wms::ProposalInput.normalize("RECEIPT_CONFIRM", input), BUSINESS_DAY)
        error = assert_code(code, sql) { Wms::ReceiptPreview.validate!(input, preview) }
        assert_equal [no], [error.line_no], sql
        raise ActiveRecord::Rollback
      end
      Wms::Sql.conn.execute("PRAGMA foreign_keys=ON")
    end
    # the engine alone answers the same for the first one
    exec("UPDATE inspection SET status='CANCELLED'")
    error = assert_raises(BusinessEngine::Error) { Wms::EngineGateway.receipt_confirm(input.merge("request_key" => "k"), principal: ui) }
    assert_equal "INACTIVE", error.message
  end

  test "T10 receipt: arrivals without a plan belong together by the arrival document" do
    one, two = prepare_receipt_basis("R1", arrived_qty: 10).stringify_keys, prepare_receipt_basis("R2", arrived_qty: 10).stringify_keys
    exec("UPDATE arrival_line SET inbound_line_id=NULL")
    lines = [one, two].map { |basis| basis.merge("confirmed_qty" => "1") }
    assert_refused("MIXED_PLAN", "RECEIPT_CONFIRM", receipt_input(one, lines: lines), line_no: 2)
    exec("UPDATE arrival_line SET arrival_id=(SELECT arrival_id FROM arrival WHERE doc_no='AR1'), line_no=2 WHERE arrival_line_id=#{two['arrival_line_id']}")
    preview = JSON.parse(publish("RECEIPT_CONFIRM", receipt_input(one, lines: lines))[:preview_json])
    assert_equal [[nil, 1], [nil, 1]], preview["arrivals"].map { |a| a.values_at("plan_doc_no", "dock_location_id") }
  end

  test "T10 inspection: a closed day, and a cancelled first revision keeps its portion number" do
    line = arrived_line("I", 10)
    engine_issue("INSPECTION_REGISTER", "PRE", [{ arrival_line_id: line, portion_no: 1, pass_qty: 2, fail_qty: 1 }])
    exec("UPDATE inspection SET status='CANCELLED'")
    assert_refused("DOCUMENT_CONFLICT", "INSPECTION_REGISTER", inspection_input(line), line_no: 1)
    exec("UPDATE be_period SET status='CLOSED'")
    assert_refused("CLOSED", "INSPECTION_REGISTER", inspection_input(line, portion: 2))
  end

  test "T10 receipt: goods that left the dock before the receipt are not received again" do
    basis = prepare_receipt_basis("R", arrived_qty: 10)
    exec("INSERT INTO custody_movement SELECT #{custody_columns} FROM custody_movement WHERE arrival_line_id=#{basis[:arrival_line_id]}")
    assert_refused("CUSTODY", "RECEIPT_CONFIRM", receipt_input(basis, qty: "4"), line_no: 1)
    confirm(publish("RECEIPT_CONFIRM", receipt_input(basis, qty: "3")))
  end

  # A copy of the arrival movement that takes 7 of 10 away from the dock.
  def custody_columns
    Wms::Sql.conn.columns("custody_movement").map(&:name).map do |name|
      { "from_location_id" => "to_location_id", "to_location_id" => "NULL", "qty" => "7" }[name] || (name == Wms::Sql.conn.primary_key("custody_movement") ? "9999" : name)
    end.join(",")
  end

  test "T04 the inbound role proposes orders and inspections, the receiver role receipts, and a revoked role stops the confirmation" do
    all = inputs
    rows = all.to_h { |action, input| [action, publish(action, input)] }
    { "INBOUND" => %w[INBOUND_REGISTER INSPECTION_REGISTER], "RECEIVER" => %w[RECEIPT_CONFIRM] }.each do |role, closed|
      revoke!("demo-operator", role)
      before = snapshot("auth_audit")
      closed.each do |action|
        denied = audits("DENIED").size
        assert_code("DENIED") { publish(action, all[action]) }
        assert_code("DENIED") { confirm(rows[action]) }
        assert_code("DENIED") { cancel(rows[action]) }
        assert_equal [action] * 3, audits("DENIED").drop(denied).pluck(:action_code)
      end
      assert_equal before, snapshot("auth_audit")
      publish("RECEIPT_CONFIRM", all["RECEIPT_CONFIRM"]) if role == "INBOUND"
    end
  end

  test "T07 a receipt over two owners is refused, first by the permission of each" do
    basis = prepare_receipt_basis("R", arrived_qty: 10).stringify_keys
    exec("INSERT INTO arrival_line(arrival_line_id,arrival_id,line_no,owner_id,actual_product_id,arrived_base_qty) SELECT 9001,arrival_id,99,2,1,5 FROM arrival_line WHERE arrival_line_id=#{basis['arrival_line_id']}")
    mixed = receipt_input(basis, lines: [basis.merge("confirmed_qty" => "1"), { "arrival_line_id" => 9001, "inspection_id" => 1, "confirmed_qty" => "1" }])
    assert_code("DENIED") { publish("RECEIPT_CONFIRM", mixed) }
    exec("INSERT INTO scope_grant(user_id,warehouse_id,owner_id,role_code,granted_by,valid_from) VALUES (#{@users['demo-operator']},1,2,'RECEIVER',#{@admin},1)")
    assert_refused("DOCUMENT_SCOPE", "RECEIPT_CONFIRM", mixed)
    assert_refused("SCOPE", "INSPECTION_REGISTER", inspection_input(9001), line_no: 1)
  end

  test "T14 zero updated rows and a failed audit write roll back the work, the proposal and the audit" do
    inputs.each do |action, input|
      row = publish(action, input)
      before = snapshot
      real = Wms::Sql.method(:run)
      Wms::Sql.stub(:run, ->(text, *b) { text.include?("'CONFIRMED'") ? 0 : real.call(text, *b) }) { assert_code("PROPOSAL_BROKEN") { confirm(row) } }
      assert_equal before, snapshot, action
      Wms::Audit.stub(:write!, ->(**) { raise ActiveRecord::StatementInvalid, "audit" }) { assert_raises(ActiveRecord::StatementInvalid) { confirm(row) } }
      assert_equal before, snapshot, action
      confirm(row)
    end
    assert_invariants_clean
  end

  test "T14 the result comes back after a restart and the expiry; an expired or cancelled proposal runs nothing" do
    inputs.each do |action, input|
      rows = Array.new(3) { publish(action, input) }
      cancel(rows[1])
      result = confirm(rows[0])
      restart_server!
      at_ms(rows[0][:expires_at] + 1) { assert_equal result, confirm(rows[0]) }
      before = snapshot("llm_proposal")
      assert_code("PROPOSAL_CANCELLED") { confirm(rows[1]) }
      assert_code("PROPOSAL_CANCELLED") { confirm(rows[2]) }
      assert_equal before, snapshot("llm_proposal"), action
      assert_equal %w[CANCELLED INSTANCE_ENDED], state(rows[2])
    end
  end

  test "T15 a changed basis ends the proposal before the command runs" do
    changes = {
      "INBOUND_REGISTER" => ["UPDATE product SET base_uom='BOX' WHERE product_id=1", "UPDATE product SET name='x' WHERE product_id=1", "UPDATE product SET product_code='x' WHERE product_id=1"],
      "INSPECTION_REGISTER" => ["UPDATE lot SET lot_no='x' WHERE lot_id=1", "UPDATE product SET name='x' WHERE product_id=1", "UPDATE arrival SET doc_no='x' WHERE doc_no='AL-I'"],
      "RECEIPT_CONFIRM" => ["UPDATE product SET name='x' WHERE product_id=1", "UPDATE inbound_order SET doc_no='x' WHERE doc_no='PR'", "UPDATE arrival SET doc_no='x' WHERE doc_no='AR'",
                            "UPDATE inspection SET status='CANCELLED' WHERE status='ACTIVE'"]
    }
    inputs.each do |action, input|
      changes.fetch(action).each do |sql|
        row = publish(action, input)
        saved = snapshot
        exec(sql)
        before = snapshot("llm_proposal")
        assert_code("PROPOSAL_CHANGED", sql) { confirm(row) }
        assert_equal before, snapshot("llm_proposal"), sql
        assert_equal %w[CANCELLED BASIS_CHANGED], state(row)
        restore(saved, sql)
      end
    end
  end

  # Puts the one changed table back.
  def restore(saved, sql)
    table = sql[/UPDATE (\w+)/, 1]
    column = sql[/SET (\w+)/, 1]
    names = Wms::Sql.conn.columns(table).map(&:name)
    key = Wms::Sql.conn.primary_key(table)
    saved[table].each { |values| names.zip(values).to_h.then { |r| exec("UPDATE #{table} SET #{column}=#{Wms::Sql.conn.quote(r[column])} WHERE #{key}=#{r[key]}") } }
  end

  test "T15 work done by another path since the proposal ends it" do
    line = arrived_line("I", 10)
    inspection = publish("INSPECTION_REGISTER", inspection_input(line))
    engine_issue("INSPECTION_REGISTER", "ELSE", [{ arrival_line_id: line, portion_no: 5, pass_qty: 1, fail_qty: 0 }])
    assert_code("PROPOSAL_CHANGED") { confirm(inspection) }
    basis = prepare_receipt_basis("R", arrived_qty: 10)
    first, second = %w[SLIP-1 SLIP-2].map { |id| publish("RECEIPT_CONFIRM", receipt_input(basis, source_id: id)) }
    confirm(first)
    assert_code("PROPOSAL_CHANGED") { confirm(second) }
    assert_equal 4, on_hand
  end

  test "T15 stock moving elsewhere does not end a receipt proposal" do
    basis, other = prepare_receipt_basis("R", arrived_qty: 10), prepare_receipt_basis("S", arrived_qty: 10)
    row = publish("RECEIPT_CONFIRM", receipt_input(basis))
    confirm(publish("RECEIPT_CONFIRM", receipt_input(other, source_id: "SLIP-9")))
    confirm(row)
    assert_equal 8, on_hand
    assert_invariants_clean
  end

  test "T05 the same document or slip registered since the proposal is refused by the command and the proposal stays" do
    order = publish("INBOUND_REGISTER", inbound_input)
    engine_issue("INBOUND_REGISTER", "ELSE", [{ product_id: 1, plan_base_qty: 1 }], doc_no: "ASN-NEW")
    assert_equal "DOCUMENT_CONFLICT", Wms::ErrorMapper.call(assert_raises(ActiveRecord::RecordNotUnique) { confirm(order) }).code
    assert_equal "PENDING", state(order).first
    basis, other = prepare_receipt_basis("R", arrived_qty: 10), prepare_receipt_basis("S", arrived_qty: 10)
    row = publish("RECEIPT_CONFIRM", receipt_input(basis))
    confirm(publish("RECEIPT_CONFIRM", receipt_input(other)))
    before = snapshot
    error = assert_raises(BusinessEngine::Error) { confirm(row) }
    assert_equal "SOURCE_CONFLICT", Wms::ErrorMapper.call(error).code
    assert_equal before, snapshot
  end

  test "T06 a new business day stops every pending proposal" do
    rows = inputs.map { |action, input| publish(action, input) }
    configure_wms(business_day_provider: -> { (Date.parse(BUSINESS_DAY) + 1).iso8601 })
    before = snapshot("llm_proposal")
    codes = rows.map { |row| assert_raises(BusinessEngine::Error) { confirm(row) }.message }
    assert_equal before, snapshot("llm_proposal")
    assert_equal %w[PROPOSAL_CHANGED] * 3, codes
  end
end
