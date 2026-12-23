# PG-03 (P07 test plan): schema and SQL check on one session. Items ①~⑦ of the plan. Boundary inputs (③~⑤) run on a
# SQLite reference database built from db/*.sql and on PostgreSQL, and the accept/reject outcomes must be equal.
require "minitest"
require "sqlite3"
require_relative "pg_support"
require_relative "../test/full_lab"

class PgSqliteRef < ActiveRecord::Base
  self.abstract_class = true
end

class Pg03SchemaTest < Minitest::Test
  include PgTestDatabase
  NAMED_INDEXES = %w[p03_no_lot p03_pool p03_active_hold uk_event_hold_type uk_inspection_active uk_inspection_part uk_arrival_seq
                     uq_grant_open uq_approval_origin uq_command_origin uq_doc_origin uq_bootstrap].freeze
  NAMED_CONSTRAINTS = %w[uk_command_request uk_arrival_doc_no uk_inbound_doc_no uk_doc_request fk_evidence_grant ck_event_hold].freeze
  TYPE_MAP = { "integer" => "bigint", "decimal(18,3)" => "numeric(18,3)", "datetime" => "timestamp with time zone",
               "text" => "text", "date" => "date" }.freeze

  def sqlite_ref
    PgSqliteRef.establish_connection(adapter: "sqlite3", database: ":memory:")
    ref = PgSqliteRef.connection
    (PgBundle::ENGINE - ["00_sequences"]).each do |f|
      ref.raw_connection.execute_batch(File.read(File.join(PgBundle::ROOT, "db", "#{f}.sql"), encoding: "UTF-8"))
    end
    ref
  end

  # ① every row lock the engine issues runs on PostgreSQL, and none is mixed with aggregation. Lock call sites in lib/
  # that the flows reached are counted against all `.lock` lines (coverage is reported, P07-B/C extend it).
  def test_01_lock_sql_runs_and_coverage
    start = PgSupport::LOCKS.size
    lab = FullLab.new
    (1..20).each { |n| lab.results[n] = lab.execute_step(n) }
    locks = PgSupport::LOCKS.drop(start)
    refute_empty locks
    bad = locks.map(&:first).grep(/\b(GROUP BY|DISTINCT|UNION)\b|\b(count|sum|max|min)\(/i)
    assert_empty bad, "row lock mixed with aggregation"
    assert_clean_views
    all_sites = PgSupport.lock_sites
    reached = locks.map(&:last).compact.uniq & all_sites
    tables = locks.map { |sql, _| sql[/FROM\s+"?(\w+)"?/i, 1] }.uniq.sort
    puts "\nPG-03(1) EX-007 inputs: lock statements=#{locks.size} distinct_sql=#{locks.map(&:first).uniq.size} tables=#{tables.join(',')}"
    puts "PG-03(1) EX-007 inputs: lock call sites reached #{reached.size}/#{all_sites.size}"
    assert_equal 43, all_sites.size, "lock call line count changed; update the P07 documents"
  end

  # ② named partial/expression indexes and constraints exist; no user trigger. Drift: tables, views and column order
  # equal the SQLite schema (positional INSERTs in db/03_seed.sql, 04_bridge.sql, 08_bridge.sql depend on it).
  # ⑥ every SQLite column type maps to the approved PostgreSQL type (all numbers bigint).
  def test_02_catalog_drift_and_types
    pg_indexes = @db.select_values("SELECT indexname FROM pg_indexes WHERE schemaname=current_schema()")
    assert_empty NAMED_INDEXES - pg_indexes
    cons = @db.select_values("SELECT conname FROM pg_constraint WHERE connamespace=current_schema()::regnamespace")
    assert_empty NAMED_CONSTRAINTS - cons
    assert_equal 0, @db.select_value("SELECT count(*) FROM pg_trigger WHERE NOT tgisinternal").to_i
    ref = sqlite_ref
    sq_tables = ref.select_values("SELECT name FROM sqlite_master WHERE type='table' AND name NOT IN ('lab_seq','sqlite_sequence') ORDER BY name")
    sq_views = ref.select_values("SELECT name FROM sqlite_master WHERE type='view' ORDER BY name")
    sq_idx = ref.select_values("SELECT name FROM sqlite_master WHERE type='index' AND name NOT LIKE 'sqlite_autoindex%'")
    pg_tables = @db.select_values("SELECT table_name FROM information_schema.tables WHERE table_schema=current_schema() AND table_type='BASE TABLE' ORDER BY 1")
    pg_views = @db.select_values("SELECT table_name FROM information_schema.views WHERE table_schema=current_schema() ORDER BY 1")
    assert_equal sq_tables, pg_tables
    assert_equal sq_views, pg_views
    assert_empty sq_idx - pg_indexes, "SQLite index missing in PostgreSQL"
    mismatched = []
    sq_tables.each do |t|
      sq = ref.select_rows("PRAGMA table_info(#{t})").map { |r| [r[1], r[2].downcase] }
      pg = @db.select_rows(<<~SQL).map { |name, type, prec, scale| [name, type == "numeric" ? "numeric(#{prec},#{scale})" : type] }
        SELECT column_name, data_type, numeric_precision, numeric_scale FROM information_schema.columns
         WHERE table_schema=current_schema() AND table_name='#{t}' ORDER BY ordinal_position
      SQL
      assert_equal sq.map(&:first), pg.map(&:first), "column order of #{t}"
      sq.zip(pg).each { |(n, st), (_, pt)| mismatched << "#{t}.#{n} #{st}->#{pt}" unless TYPE_MAP.fetch(st) == pt }
    end
    assert_empty mismatched
    assert_equal 0, @db.select_value("SELECT count(*) FROM information_schema.columns WHERE table_schema=current_schema() AND table_name IN (#{sq_tables.map { |t| "'#{t}'" }.join(',')}) AND data_type='integer'").to_i
    # ⑥ millisecond times and the 15-digit milli bound are stored as given
    @db.execute("INSERT INTO wms_user(user_id,issuer,subject,status,created_at) VALUES (1,'T','a','ACTIVE',1734000000000)")
    assert_equal 1_734_000_000_000, @db.select_value("SELECT created_at FROM wms_user WHERE user_id=1")
  end

  BOUNDARY = [
    "INSERT INTO arrival(arrival_id,warehouse_id,dock_location_id,doc_no) VALUES (1,1,1,'AR1')",
    "INSERT INTO arrival_line(arrival_line_id,arrival_id,owner_id,actual_product_id,lot_id,line_no,arrived_base_qty) VALUES (1,1,1,1,1,1,100)",
    # ③ uk_inspection_active / uk_inspection_part
    "INSERT INTO inspection(inspection_id,arrival_line_id,pass_qty,fail_qty,status,portion_no,revision_no) VALUES (1,1,10,0,'ACTIVE',1,1)",
    "INSERT INTO inspection(inspection_id,arrival_line_id,pass_qty,fail_qty,status,portion_no,revision_no) VALUES (2,1,10,0,'ACTIVE',1,2)",
    "INSERT INTO inspection(inspection_id,arrival_line_id,pass_qty,fail_qty,status,portion_no,revision_no) VALUES (3,1,10,0,'VOID',1,2)",
    "INSERT INTO inspection(inspection_id,arrival_line_id,pass_qty,fail_qty,status,portion_no,revision_no) VALUES (4,1,10,0,'VOID',1,3)",
    "INSERT INTO inspection(inspection_id,arrival_line_id,pass_qty,fail_qty,status,portion_no,revision_no) VALUES (5,1,10,0,'ACTIVE',2,1)",
    "INSERT INTO inspection(inspection_id,arrival_line_id,pass_qty,fail_qty,status,portion_no,revision_no) VALUES (6,1,10,0,'VOID',1,1)",
    # ③ uk_event_hold_type
    "INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES (1,'WMS','k1','h')",
    "INSERT INTO stock_hold(hold_id,slice_id,hold_qty,hold_reason) VALUES (1,2,5,'R')",
    "INSERT INTO stock_hold(hold_id,slice_id,hold_qty,hold_reason) VALUES (2,2,5,'R')",
    "INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,hold_id,hold_qty_delta) VALUES (1,1,'s1','h','HOLD','2026-12-15',1,5)",
    "INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,hold_id,hold_qty_delta) VALUES (2,1,'s2','h','HOLD','2026-12-15',1,5)",
    "INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,hold_id,hold_qty_delta) VALUES (3,1,'s3','h','RELEASE_HOLD','2026-12-15',1,-5)",
    "INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,hold_id,hold_qty_delta) VALUES (4,1,'s4','h','HOLD','2026-12-15',2,5)",
    "INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) VALUES (5,1,'s5','h','RECEIPT','2026-12-15')",
    "INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) VALUES (6,1,'s6','h','RECEIPT','2026-12-15')",
    # ④ p03_no_lot (NULL lot) and the table unique key; composite FK (lot_id,product_id) with NULL lot is not checked
    "INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status) VALUES (10,1,1,1,2,NULL,'AVAILABLE')",
    "INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status) VALUES (11,1,1,1,2,NULL,'AVAILABLE')",
    "INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status) VALUES (12,1,1,1,2,1,'AVAILABLE')",
    "INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status) VALUES (13,1,1,1,2,99,'AVAILABLE')",
    # ⑤ role_code pattern, num_nonnulls (command XOR document request), uq_command_origin
    "INSERT INTO wms_user(user_id,issuer,subject,status,created_at) VALUES (1,'T','admin','ACTIVE',1734000000000)",
    "INSERT INTO wms_user(user_id,issuer,subject,status,created_at) VALUES (2,'T','op','ACTIVE',1734000000000)",
    "INSERT INTO scope_grant(grant_id,user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) VALUES (1,2,1,1,'OPERATOR',1734000000000,1)",
    "INSERT INTO scope_grant(grant_id,user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) VALUES (2,2,1,1,'operator',1734000000000,1)",
    "INSERT INTO scope_grant(grant_id,user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) VALUES (3,2,1,1,'OP1',1734000000000,1)",
    "INSERT INTO scope_grant(grant_id,user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) VALUES (4,2,1,1,'COUNT_APPROVER',1734000000000,1)",
    "INSERT INTO be_doc_request(request_id,source_system,request_key,payload_hash,result_data) VALUES (1,'WMS','d1','h','{}')",
    "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,command_id,doc_request_id,decision,reason_code,policy_version,channel,occurred_at) VALUES ('a','COMMAND_COMMITTED',2,2,'X',1,1,1,NULL,NULL,'ALLOW','OK','v1','API',1734000000001)",
    "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,command_id,doc_request_id,decision,reason_code,policy_version,channel,occurred_at) VALUES ('a','COMMAND_COMMITTED',2,2,'X',1,1,1,1,1,'ALLOW','OK','v1','API',1734000000001)",
    "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,command_id,doc_request_id,decision,reason_code,policy_version,channel,occurred_at) VALUES ('a','COMMAND_COMMITTED',2,2,'X',1,1,1,1,NULL,'ALLOW','OK','v1','API',1734000000001)",
    "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,command_id,doc_request_id,decision,reason_code,policy_version,channel,occurred_at) VALUES ('b','COMMAND_COMMITTED',2,2,'X',1,1,1,1,NULL,'ALLOW','OK','v1','API',1734000000002)",
    "INSERT INTO auth_audit(attempt_id,kind,actor_id,checked_user_id,action_code,warehouse_id,owner_id,grant_id,command_id,doc_request_id,decision,reason_code,policy_version,channel,occurred_at) VALUES ('c','COMMAND_COMMITTED',2,2,'X',1,1,1,NULL,1,'ALLOW','OK','v1','API',1734000000003)"
  ].freeze
  EXPECTED = %w[ok ok ok reject ok ok ok reject ok ok ok ok reject ok ok ok ok ok reject reject reject
                ok ok ok reject reject ok ok reject reject ok reject ok].freeze

  def outcomes(conn)
    BOUNDARY.map do |sql|
      conn.execute(sql)
      "ok"
    rescue ActiveRecord::StatementInvalid
      "reject"
    end
  end

  # ③④⑤ same accept/reject outcome on SQLite and PostgreSQL for the translated constraints.
  def test_03_constraint_equivalence
    pg = outcomes(@db)
    sq = outcomes(sqlite_ref)
    assert_equal sq, pg, "SQLite and PostgreSQL outcomes differ"
    assert_equal EXPECTED, pg
    assert_empty @db.select_rows("SELECT * FROM v_auth_errors WHERE error IN ('ORIGIN_EVIDENCE_MISMATCH')")
  end

  # P07-A review L4: the engine refuses SQLite older than 3.39 (IS NOT DISTINCT FROM) and accepts PostgreSQL.
  def test_04_sqlite_minimum_version_guard
    ref = sqlite_ref
    assert_operator ref.database_version, :>=, BusinessEngine::SQLITE_MIN_VERSION
    assert BusinessEngine.lab_database?(ref)
    assert BusinessEngine.lab_database?(@db)
    old = Struct.new(:adapter_name, :database_version)
    refute BusinessEngine.lab_database?(old.new("SQLite", ActiveRecord::ConnectionAdapters::AbstractAdapter::Version.new("3.38.5")))
    assert BusinessEngine.lab_database?(old.new("SQLite", ActiveRecord::ConnectionAdapters::AbstractAdapter::Version.new("3.39.0")))
    refute BusinessEngine.lab_database?(old.new("Mysql2", ActiveRecord::ConnectionAdapters::AbstractAdapter::Version.new("8.0.0")))
  end

  # ⑦ sequence: first value 1000 like SQLite, and the design 4.2 migration step puts the next number above every
  # stored number, including rows imported with explicit ids.
  def test_07_sequence_floor
    assert_equal 1000, BusinessEngine.next_id(@db)
    @db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES (5000,'WMS','imported','h')")
    @db.execute("INSERT INTO wms_user(user_id,issuer,subject,status,created_at) VALUES (1,'T','a','ACTIVE',1734000000000),(2,'T','b','ACTIVE',1734000000000)")
    @db.execute("INSERT INTO scope_grant(grant_id,user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) VALUES (40,2,1,1,'OPERATOR',1734000000000,1)")
    assert_equal 5000, PgBundle.sync_sequences!(@db)
    assert_equal 5001, BusinessEngine.next_id(@db)
    assert_equal 41, @db.select_value("INSERT INTO scope_grant(user_id,warehouse_id,owner_id,role_code,valid_from,granted_by) VALUES (2,1,1,'PICKER',1734000000000,1) RETURNING grant_id").to_i
    max_id = @db.select_rows("SELECT max(command_id) FROM command_receipt").flatten.first.to_i
    assert_operator BusinessEngine.next_id(@db), :>, max_id
  end
end
