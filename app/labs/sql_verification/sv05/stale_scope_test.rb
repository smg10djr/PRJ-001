# SV-05 C1 (ADR-DEV-021 follow-up 1): STALE_SCOPE counterexample tests. SQLite, lab only: engine, DDL and existing tests unchanged.
# The range columns are changed by direct SQL OUTSIDE the engine, in the authorization hook that the engine calls after it has
# read the scope and before it opens the transaction (business_engine.rb run -> @policy.call). The engine then locks rows and
# re-reads the scope inside the transaction. Per path the test records which defence rejects first and checks that the engine's
# whole transaction rolled back (the six stock tables hold exactly what they held right after the direct change).
#   cd app/prj001; ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/stale_scope_test.rb --seed 1234
#   DISCOVER=1 prints the observed outcome table instead of asserting it.
require "minitest/autorun"
require_relative "../../../prj001/test/full_setup"
require_relative "../sv03_lab" # only Sv03.stock_digest (read-only digest of the six stock tables)

class Sv05StaleScopeTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  DISCOVER = ENV["DISCOVER"] == "1"

  # [path label, steps run before the call, ex007 step data key, extra input, columns to change => table.column and new value]
  # extra input is a lambda evaluated after the setup (ids come from earlier results).
  PATHS = {
    "SHIP A2 outbound_line" => { upto: [*1..14], data: "15_ship", extra: ->(l) { { outbound_line_id: l.results[9]["line_ids"].first, commitment_id: l.results[13]["commitment_id"] } },
                                 change: { "warehouse_id" => "UPDATE outbound_line SET warehouse_id = 2", "owner_id" => "UPDATE outbound_line SET owner_id = 2",
                                           "product_id" => "UPDATE outbound_line SET product_id = 2" } },
    "RESERVE outbound_line" => { upto: [*1..9], data: 10, extra: ->(l) { { outbound_line_id: l.results[9]["line_ids"].first } },
                                 change: { "warehouse_id" => "UPDATE outbound_line SET warehouse_id = 2", "owner_id" => "UPDATE outbound_line SET owner_id = 2",
                                           "product_id" => "UPDATE outbound_line SET product_id = 2" } },
    "ALLOCATE outbound_line" => { upto: [*1..10], data: 11, extra: ->(l) { { outbound_line_id: l.results[9]["line_ids"].first } },
                                  change: { "warehouse_id" => "UPDATE outbound_line SET warehouse_id = 2", "owner_id" => "UPDATE outbound_line SET owner_id = 2",
                                            "product_id" => "UPDATE outbound_line SET product_id = 2" } },
    "PUTAWAY A1 from-slice" => { upto: [*1..6], data: 7, extra: ->(l) { { task_line_id: l.results[6]["line_ids"].first } },
                                 change: { "warehouse_id" => "UPDATE stock_slice SET warehouse_id = 2 WHERE slice_id = 1", "owner_id" => "UPDATE stock_slice SET owner_id = 2 WHERE slice_id = 1",
                                           "product_id" => "UPDATE stock_slice SET product_id = 2 WHERE slice_id = 1" } },
    "PICK A1 from-slice" => { upto: [*1..12], data: 13, extra: ->(l) { { task_line_id: l.results[12]["line_ids"].first } },
                              change: { "warehouse_id" => "UPDATE stock_slice SET warehouse_id = 2 WHERE slice_id = 2", "owner_id" => "UPDATE stock_slice SET owner_id = 2 WHERE slice_id = 2",
                                        "product_id" => "UPDATE stock_slice SET product_id = 2 WHERE slice_id = 2" } },
    "RECEIPT A3 arrival" => { upto: [*1..3], data: 4, extra: ->(l) { { arrival_line_id: l.instance_variable_get(:@aid), inspection_id: l.results[3]["line_ids"].first } },
                              change: { "warehouse_id" => "UPDATE arrival SET warehouse_id = 2", "owner_id" => "UPDATE arrival_line SET owner_id = 2",
                                        "actual_product_id" => "UPDATE arrival_line SET actual_product_id = 2, lot_id = NULL" } },
    "HOLD slice" => { upto: [*1..15], data: nil, code: "STOCK_HOLD", input: ->(_) { { request_key: "H1", source_id: "H1", effective_date: "2026-12-15", slice_id: 2, hold_qty: 5, hold_reason: "RECALL_REVIEW" } },
                      change: { "warehouse_id" => "UPDATE stock_slice SET warehouse_id = 2 WHERE slice_id = 2", "owner_id" => "UPDATE stock_slice SET owner_id = 2 WHERE slice_id = 2",
                                "product_id" => "UPDATE stock_slice SET product_id = 2 WHERE slice_id = 2" } },
    "RELEASE A4 hold->slice" => { upto: [*1..16], data: nil, code: "RELEASE_HOLD", input: ->(l) { { request_key: "R1", source_id: "R1", effective_date: "2026-12-15", hold_id: l.results[16]["hold_id"] } },
                                  change: { "warehouse_id" => "UPDATE stock_slice SET warehouse_id = 2 WHERE slice_id = 2", "owner_id" => "UPDATE stock_slice SET owner_id = 2 WHERE slice_id = 2",
                                            "product_id" => "UPDATE stock_slice SET product_id = 2 WHERE slice_id = 2" } }
  }.freeze

  def boot(upto)
    boot_lab
    @db.execute("INSERT OR IGNORE INTO warehouse(warehouse_id) VALUES (2)")
    @db.execute("INSERT OR IGNORE INTO party(party_id) VALUES (2)")
    @db.execute("INSERT OR IGNORE INTO product(product_id) VALUES (2)")
    upto.each { |i| @lab.results[i] = @lab.execute_step(i) }
  end

  def call_for(spec, hook)
    allow = ->(_, s) { hook&.call; s[:warehouse_id] == 1 && s[:owner_id] == 1 && s.fetch(:product_id, 1) == 1 }
    if spec[:code]
      Executor.call(spec[:code], spec[:input].call(@lab), authorize: allow)
    else
      c = PickLab::DATA_SET.fetch(spec[:data])
      Executor.call(c["code"], c["input"].merge(spec[:extra].call(@lab).stringify_keys), authorize: allow)
    end
  end

  # Control: the same call without any direct change succeeds (otherwise a rejection below would prove nothing).
  def control_ok(spec)
    boot(spec[:upto])
    r = call_for(spec, nil)
    assert r.is_a?(Hash), "control call must succeed"
  end

  OUTCOME = {} # path => { column => [rejection, rolled_back] }

  # Returns [reason, rolled_back]. reason is the engine reason code ("STALE_SCOPE", "ARRIVAL_SCOPE", ...) or the error class name.
  def observe(spec, sql)
    boot(spec[:upto])
    digest = nil
    receipts = CommandReceipt.count
    events = WorkEvent.count
    hook = lambda do
      next if digest # authorize may be called once; the change must happen once
      @fk_blocked = begin
        @db.execute(sql) # first with the constraints on: the composite foreign keys already stop some of these changes
        false
      rescue ActiveRecord::StatementInvalid
        true
      end
      if @fk_blocked
        @db.execute("PRAGMA foreign_keys = OFF") # a correction script that bypasses constraints (outside any transaction here)
        @db.execute(sql)
        @db.execute("PRAGMA foreign_keys = ON")
      end
      digest = Sv03.stock_digest(@db)
    end
    reason = begin
      call_for(spec, hook)
      "NO_REJECTION"
    rescue BusinessEngine::Error => e
      e.message
    rescue ActiveRecord::RecordNotFound
      "RecordNotFound"
    end
    refute_nil digest, "the direct change must have run in the authorization hook"
    rolled = Sv03.stock_digest(@db) == digest && CommandReceipt.count == receipts && WorkEvent.count == events
    [reason, rolled, @fk_blocked]
  end

  # Observed on 2026-12-19 (SQLite, engine at the commit this file was added in). A change of the pin means an engine change:
  # report it, do not edit the table to make the test pass.
  EXPECT = {
    "SHIP A2 outbound_line" => %w[RecordNotFound RecordNotFound RecordNotFound],
    "RESERVE outbound_line" => %w[STALE_SCOPE STALE_SCOPE STALE_SCOPE],
    "ALLOCATE outbound_line" => %w[STALE_SCOPE STALE_SCOPE STALE_SCOPE],
    "PUTAWAY A1 from-slice" => %w[STALE_SCOPE STALE_SCOPE STALE_SCOPE],
    "PICK A1 from-slice" => %w[STALE_SCOPE STALE_SCOPE STALE_SCOPE],
    "RECEIPT A3 arrival" => %w[ARRIVAL_SCOPE ARRIVAL_SCOPE ARRIVAL_SCOPE],
    "HOLD slice" => %w[RecordNotFound RecordNotFound RecordNotFound],
    "RELEASE A4 hold->slice" => %w[RecordNotFound RecordNotFound RecordNotFound]
  }.freeze

  PATHS.each do |label, spec|
    define_method("test_sv_t10_#{label.downcase.gsub(/[^a-z0-9]+/, '_')}") do
      control_ok(spec)
      got = spec[:change].map { |col, sql| [col, *observe(spec, sql)] }
      if DISCOVER
        puts "#{label}: #{got.map { |c, r, rb, fk| "#{c}=#{r}#{rb ? '' : ' NOT_ROLLED_BACK'}#{fk ? '(fk)' : ''}" }.join(' ')}"
      else
        assert got.all? { |_, _, rb| rb }, "#{label}: a rejected call left stock rows changed: #{got.inspect}"
        assert_equal EXPECT.fetch(label), got.map { |_, r, _, _| r }, "#{label}: first defence per column #{spec[:change].keys.inspect}"
      end
    end
  end
end
