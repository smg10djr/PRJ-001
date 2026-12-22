require "test_helper"
require_relative "../../support/proposal_support"

# ADR-DEV-025: the table rules and the one-time installation into an existing demo database.
class Wms::ProposalSchemaTest < ActiveSupport::TestCase
  include WmsTestDatabase
  include ProposalSupport

  setup { setup_proposals! }
  teardown do
    FileUtils.rm_f(Dir["#{wms_db_path}*"])
  end

  def insert(tag, **over)
    now = 1_000_000
    row = { proposal_id: "p_#{SecureRandom.hex(16)}", instance_id: SecureRandom.uuid, proposer_id: @users["demo-operator"], warehouse_id: 1, owner_id: 1,
            action_code: "ARRIVAL_REGISTER", proposal_channel: "MCP", submission_id: "s-#{tag}", request_key: "K-#{tag}", input_version: 1, input_json: "{}",
            preview_json: "{}", business_day: BUSINESS_DAY, status: "PENDING", created_at: now, expires_at: now + 100 }.merge(over)
    Wms::Sql.insert("llm_proposal", row.compact)
  end

  test "each status accepts its own shape only" do
    doc = Wms::Sql.value("SELECT request_id FROM be_doc_request")
    user = @users["demo-operator"]
    done = { status: "CONFIRMED", processed_at: 1_000_050, processed_by: user, doc_request_id: doc }
    insert("p")
    insert("c", **done)
    insert("u", status: "CANCELLED", processed_at: 1_000_050, processed_by: user, reason_code: "USER_CANCEL")
    insert("b", status: "CANCELLED", processed_at: 1_000_050, reason_code: "BASIS_CHANGED")
    insert("e", status: "EXPIRED", processed_at: 1_000_100, reason_code: "TTL")
    free = engine_issue("INBOUND_REGISTER", "P9", [{ product_id: 1, plan_base_qty: 1 }], doc_no: "P9") && Wms::Sql.value("SELECT max(request_id) FROM be_doc_request")
    done = done.merge(doc_request_id: free)
    { pending_done: { processed_at: 1_000_050 }, pending_result: { doc_request_id: free }, no_result: done.merge(doc_request_id: nil), no_user: done.merge(processed_by: nil),
      other_user: done.merge(processed_by: @admin), late: done.merge(processed_at: 1_000_100), same_result: done.merge(doc_request_id: doc),
      receipt_doc: done.merge(action_code: "RECEIPT_CONFIRM"), cancel_no_reason: { status: "CANCELLED", processed_at: 1_000_050 },
      early_expiry: { status: "EXPIRED", processed_at: 1_000_050, reason_code: "TTL" }, system_cancel_user: { status: "CANCELLED", processed_at: 1_000_050, processed_by: user, reason_code: "INSTANCE_ENDED" },
      action: { action_code: "CUSTODY_RETURN" }, channel: { proposal_channel: "API" }, json: { input_json: "{" }, submission: { submission_id: "s-p" }, key: { request_key: "K-p" },
      user: { proposer_id: 99_999 } }.each do |name, over|
      assert_raises(ActiveRecord::StatementInvalid, name.to_s) { insert("bad-#{name}", **over) }
    end
    insert("last", **done)
  end

  test "the live count uses the index" do
    plan = Wms::Sql.all("EXPLAIN QUERY PLAN #{Wms::Proposals::LIVE_COUNT}", 1, "x", 1).map { |r| r[:detail] }.join
    assert_match(/ix_llm_proposal_pending \(proposer_id=\? AND status=\? AND expires_at>\?\)/, plan)
  end

  test "an existing database gets the table once, with a backup and unchanged rows" do
    conn = ActiveRecord::Base.connection
    conn.execute("DROP TABLE llm_proposal") # a demo database made before LLM-01
    before = table_snapshot
    result = Wms::LlmSchemaInstall.call(conn)
    assert_equal :installed, result[:status]
    assert_equal before, table_snapshot.except("llm_proposal")
    backup = SQLite3::Database.new(result[:backup], readonly: true)
    assert_equal [["ok"]], backup.execute("PRAGMA integrity_check")
    assert_equal 0, backup.get_first_value("SELECT count(*) FROM sqlite_master WHERE name='llm_proposal'")
    backup.close
    files = Dir["#{wms_db_path}*"].size
    row = propose
    assert_equal({ status: :already }, Wms::LlmSchemaInstall.call(conn))
    assert_equal ["PENDING", nil], state(row)
    assert_equal files, Dir["#{wms_db_path}*"].size, "no second backup"
    confirm(row)
    assert_equal 30, arrived
  end

  test "a table of the same name with another definition is refused" do
    conn = ActiveRecord::Base.connection
    conn.execute("DROP INDEX uq_llm_proposal_doc")
    assert_raises(Wms::LlmSchemaInstall::Refused) { Wms::LlmSchemaInstall.call(conn) }
  end

  test "a failed installation leaves the database as it was" do
    conn = ActiveRecord::Base.connection
    conn.execute("DROP TABLE llm_proposal")
    before = table_snapshot
    Wms::LlmSchemaInstall.stub(:ddl, "#{Wms::LlmSchemaInstall.ddl}\nSELECT broken;") do
      assert_raises(SQLite3::Exception) { Wms::LlmSchemaInstall.call(conn) }
    end
    assert_equal before, table_snapshot
  end

  test "a database without the engine tables is refused" do
    other = SQLite3::Database.new(":memory:")
    fake = Struct.new(:adapter_name, :raw_connection, :tables).new("SQLite", other, [])
    assert_raises(Wms::LlmSchemaInstall::Refused) { Wms::LlmSchemaInstall.call(fake) }
  end

  test "production and a database that is already broken are refused without a backup" do
    conn = ActiveRecord::Base.connection
    conn.execute("DROP TABLE llm_proposal")
    assert_raises(Wms::LlmSchemaInstall::Refused) { Wms::LlmSchemaInstall.call(conn, env: "production") }
    conn.disable_referential_integrity { conn.execute("INSERT INTO lot(lot_id,product_id) VALUES (9,999)") }
    assert_raises(Wms::LlmSchemaInstall::Refused) { Wms::LlmSchemaInstall.call(conn) }
    assert_empty Dir["#{wms_db_path}.llm01-backup-*"]
    refute_includes conn.tables, "llm_proposal"
  end
end
