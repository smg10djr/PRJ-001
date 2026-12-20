# SV-05/SV-06 independent review (Claude): counterexamples. SQLite in-memory only, no engine/DDL/test change.
#   cd app/prj001; ruby -Eutf-8:utf-8 -rbundler/setup ../labs/review_sv05_06/counterexamples_test.rb --seed 1234
# DISCOVER=1 prints observed outcomes instead of asserting them.
require "minitest/autorun"
require_relative "../../prj001/test/full_setup"
require_relative "../sql_verification/sv03_lab"

class ReviewSv0506Test < Minitest::Test
  include FullSetup
  include BusinessEngine
  DISCOVER = ENV["DISCOVER"] == "1"
  ALLOW = ->(_, s) { s[:owner_id] == 1 && s[:warehouse_id] == 1 }
  COMMON = { warehouse_id: 1, owner_id: 1 }.freeze

  def setup
    boot_lab
    @db.execute("INSERT OR IGNORE INTO warehouse(warehouse_id) VALUES (2)")
    @db.execute("INSERT OR IGNORE INTO party(party_id) VALUES (2)")
    @db.execute("INSERT OR IGNORE INTO product(product_id) VALUES (2)")
  end

  def teardown = refresh_models

  def issue(code, key, items, **extra)
    Executor.call(code, COMMON.merge(request_key: key, lines: items).merge(extra), authorize: ALLOW).fetch("line_ids")
  end

  # One arrival line + passed inspection, ready for a RECEIPT_CONFIRM document (same recipe as test/receipt_document_test.rb).
  def prepare(qty = 40)
    ids = issue("INBOUND_REGISTER", "PZ", [{ product_id: 1, plan_base_qty: qty }], doc_no: "PZ")
    arr = issue("ARRIVAL_REGISTER", "AZ", [{ inbound_line_id: ids[0], actual_product_id: 1, lot_id: nil, arrived_base_qty: qty }], doc_no: "AZ", dock_location_id: 1)
    ins = issue("INSPECTION_REGISTER", "IZ", [{ arrival_line_id: arr[0], portion_no: 1, pass_qty: qty, fail_qty: 0 }])
    [{ arrival_line_id: arr[0], inspection_id: ins[0], confirmed_qty: qty }]
  end

  def doc_input(rows) = { request_key: "DOC1", source_id: "DOC1", effective_date: "2026-12-15", lines: rows }

  # Runs the document call and changes the range columns by direct SQL inside the authorization hook, i.e. after the engine read the
  # scope and before it opens the transaction (the same window SV-T10 uses). Returns [reason, rolled_back, fk_blocked].
  def observe_doc(sql)
    rows = prepare
    digest = nil
    receipts = CommandReceipt.count
    events = WorkEvent.count
    fk = nil
    hook = lambda do
      next ALLOW_RESULT.call if digest
      fk = begin
        @db.execute(sql)
        false
      rescue ActiveRecord::StatementInvalid
        true
      end
      if fk
        @db.execute("PRAGMA foreign_keys = OFF")
        @db.execute(sql)
        @db.execute("PRAGMA foreign_keys = ON")
      end
      digest = Sv03.stock_digest(@db)
    end
    allow = lambda { |_, s| hook.call; s[:owner_id] == 1 && s[:warehouse_id] == 1 && s.fetch(:product_id, 1) == 1 }
    reason = begin
      Executor.call("RECEIPT_CONFIRM", doc_input(rows), authorize: allow)
      "NO_REJECTION"
    rescue BusinessEngine::Error => e
      e.message
    rescue ActiveRecord::RecordNotFound
      "RecordNotFound"
    end
    refute_nil digest, "direct change must have run in the hook"
    [reason, Sv03.stock_digest(@db) == digest && CommandReceipt.count == receipts && WorkEvent.count == events, fk]
  end
  ALLOW_RESULT = -> { true }

  CHANGES = {
    "arrival.warehouse_id" => "UPDATE arrival SET warehouse_id = 2",
    "arrival_line.owner_id" => "UPDATE arrival_line SET owner_id = 2",
    "arrival_line.actual_product_id" => "UPDATE arrival_line SET actual_product_id = 2, lot_id = NULL"
  }.freeze

  # OK-01 (review finding R-05, coverage gap) SV-05 section 7.1 covers 8 Executor paths and the R3 table (7.3) counts business_engine.rb only, yet ADR-DEV-021 names the
  # document path (receipt_document.rb:124, RECEIPT_CONFIRM with :lines). Observe which defence rejects there.
  def test_ok_01_receipt_document_path_rejected_by_basis_before_step6
    got = CHANGES.map { |col, sql| setup if col != CHANGES.keys.first; [col, *observe_doc(sql)] }
    if DISCOVER
      got.each { |c, r, rb, fk| puts "DOC #{c}: #{r}#{rb ? '' : ' NOT_ROLLED_BACK'}#{fk ? ' (fk)' : ''}" }
    else
      assert got.all? { |_, _, rb, _| rb }, got.inspect
      assert_equal EXPECT_DOC, got.map { |_, r, _, _| r }
    end
  end
  EXPECT_DOC = %w[BASIS BASIS BASIS].freeze
end
