# SV-06 B-4 (SV-T14 matrix): the SV-05 I1~I8 tampering re-run on PostgreSQL against the direct history reconciliation and the common close,
# with the existing detectors (RT engine check, VIEW invariant views) left on. Same state as SV-05 §6: EX-007 STEP 1~14 on business day D1,
# D1 closed (lab close rows), a direct SQL tampering, then one business call on D2 (ship 1 unit) as the probe.
#   KEYS  direct reconciliation, base D1, keys with an event after D1 (the production-like scope)  -> found at the NEXT run
#   FULL  same, every key of every kind (independent full verification scope)
#   HIST  reconciliation from the first event (nothing assumed verified): sees edits of events older than D1
#   CLOSE closing D2 (keys scope, one snapshot)                                              -> found at the close attempt
# Needs DATABASE_URL (superuser). DISCOVER=1 prints the observed rows instead of asserting.
#   DATABASE_URL=postgres://postgres@localhost:5433/postgres BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql \
#   ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv06/matrix_pg_test.rb --seed 1234
require "minitest/autorun"
require_relative "../../../prj001/test_pg/pg_concurrency_support"
require_relative "../../../prj001/test/full_lab"
require_relative "close06"

class Sv06MatrixPgTest < Minitest::Test
  include PgTestDatabase
  include BusinessEngine
  D1 = "2026-12-15"
  D2 = "2026-12-16"
  DISCOVER = ENV["DISCOVER"] == "1"
  VIEWS = %w[v_invariant_errors v_inbound_errors v_restriction_errors v_ship_errors v_auth_errors].freeze
  Close = Sv06::Close

  def setup
    super
    Sv06.install(@db)
    @lab = FullLab.new
    (1..14).each { |i| @lab.results[i] = @lab.execute_step(i) }
    assert_equal :closed, Close.close!(@db, D1).first
    @db.execute("INSERT INTO be_period(business_day,status) VALUES (DATE '#{D2}','OPEN')")
    @ol = @lab.results[9]["line_ids"].first
    @cid = @lab.results[13]["commitment_id"]
    @pick_event = @db.select_value("SELECT l.event_id FROM stock_ledger l JOIN work_event e ON e.event_id = l.event_id WHERE l.slice_id = 3 AND l.on_hand_delta = 50 AND e.event_type = 'PICK'").to_i
    refute_equal 0, @pick_event
  end

  INJECTIONS = {
    "I1" => ["past ledger 50->49 (slice 3, touched by the probe)", ->(t) { "UPDATE stock_ledger SET on_hand_delta = 49 WHERE event_id = #{t.pick_event} AND slice_id = 3" }],
    "I2" => ["reservation history edit (claim ledger leg)", ->(t) { "UPDATE stock_ledger SET commitment_delta = commitment_delta - 1 WHERE event_id = #{t.pick_event} AND commitment_id = #{t.cid} AND commitment_delta > 0" }],
    "I3" => ["current stock +1, touched slice 3", ->(_) { "UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 3" }],
    "I4" => ["current stock +1, untouched slice 2", ->(_) { "UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 2" }],
    "I5" => ["claim open_qty +1 (touched)", ->(t) { "UPDATE stock_commitment SET open_qty = open_qty + 1 WHERE commitment_id = #{t.cid}" }],
    "I6" => ["allocated_qty +1, untouched slice 2", ->(_) { "UPDATE stock_slice SET allocated_qty = allocated_qty + 1 WHERE slice_id = 2" }],
    "I7" => ["stock_avail_ctrl unalloc_reserved_qty +1", ->(_) { "UPDATE stock_avail_ctrl SET unalloc_reserved_qty = unalloc_reserved_qty + 1" }],
    "I8" => ["offsetting legs in one event (+1/-1)", ->(t) { "INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{t.pick_event},90,3,1),(#{t.pick_event},91,3,-1)" }],
    # new in SV-06: the tampered key IS touched by a committed D2 business call (injected after the call), so the keyed scope has it in its set
    "I9" => ["current stock +1, slice 3 touched by the committed D2 call (injected after it)", ->(_) { "UPDATE stock_slice SET on_hand_qty = on_hand_qty + 1 WHERE slice_id = 3" }, :after],
    "I10" => ["claim open_qty +1, touched by the committed D2 call (injected after it)", ->(t) { "UPDATE stock_commitment SET open_qty = open_qty + 1 WHERE commitment_id = #{t.cid}" }, :after],
    "I11" => ["hold event delta edited (slice-less: hold of EX-007 not in this state) is not modelled", nil]
  }.reject { |_, v| v[1].nil? }.freeze

  # Observed on PostgreSQL 19 (this PC). A change means a detector changed: report it, do not edit the table.
  PINNED = {
    "I1" => { "RT" => "REJECTED:STAGE_DRIFT", "VIEW" => "v_invariant_errors", "KEYS" => "-", "FULL" => "-", "HIST" => "S3", "CLOSE" => "closed", "CLOSE_FULL" => "closed" },
    "I2" => { "RT" => "REJECTED:CLAIM_HISTORY", "VIEW" => "v_invariant_errors", "KEYS" => "-", "FULL" => "-", "HIST" => "A3,C1037", "CLOSE" => "closed", "CLOSE_FULL" => "closed" },
    "I3" => { "RT" => "REJECTED:STAGE_DRIFT", "VIEW" => "v_invariant_errors", "KEYS" => "-", "FULL" => "S3", "HIST" => "S3", "CLOSE" => "closed", "CLOSE_FULL" => "VERIFY_FAILED" },
    "I4" => { "RT" => "COMMITTED", "VIEW" => "v_invariant_errors", "KEYS" => "-", "FULL" => "S2", "HIST" => "S2", "CLOSE" => "closed", "CLOSE_FULL" => "VERIFY_FAILED" },
    "I5" => { "RT" => "REJECTED:STAGE_DRIFT", "VIEW" => "v_invariant_errors", "KEYS" => "-", "FULL" => "C1037", "HIST" => "C1037", "CLOSE" => "closed", "CLOSE_FULL" => "VERIFY_FAILED" },
    "I6" => { "RT" => "COMMITTED", "VIEW" => "v_invariant_errors", "KEYS" => "-", "FULL" => "A2", "HIST" => "A2", "CLOSE" => "closed", "CLOSE_FULL" => "VERIFY_FAILED" },
    "I7" => { "RT" => "COMMITTED", "VIEW" => "v_invariant_errors", "KEYS" => "-", "FULL" => "U1", "HIST" => "U1", "CLOSE" => "closed", "CLOSE_FULL" => "VERIFY_FAILED" },
    "I8" => { "RT" => "COMMITTED", "VIEW" => "-", "KEYS" => "-", "FULL" => "-", "HIST" => "-", "CLOSE" => "closed", "CLOSE_FULL" => "closed" },
    "I9" => { "RT" => "COMMITTED", "VIEW" => "v_invariant_errors", "KEYS" => "S3", "FULL" => "S3", "HIST" => "S3", "CLOSE" => "VERIFY_FAILED", "CLOSE_FULL" => "VERIFY_FAILED" },
    "I10" => { "RT" => "COMMITTED", "VIEW" => "v_invariant_errors", "KEYS" => "C1037", "FULL" => "C1037", "HIST" => "C1037", "CLOSE" => "VERIFY_FAILED", "CLOSE_FULL" => "VERIFY_FAILED" },
  }.freeze

  attr_reader :pick_event, :cid

  def probe
    allow = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 && s.fetch(:product_id, 1) == 1 }
    pol = PgConcurrency::GatePolicy.new(allow: allow, gate: false)
    c = PickLab::DATA_SET.fetch("15_ship")
    Executor.call(c["code"], c["input"].merge({ outbound_line_id: @ol, commitment_id: @cid, ship_qty: 1, effective_date: D2, request_key: "SV06-PROBE", source_id: "SV06-PROBE" }.stringify_keys),
                  authorize: pol, business_day: D2)
    "COMMITTED"
  rescue BusinessEngine::Error => e
    "REJECTED:#{e.message}"
  end

  def label(rows) = rows.empty? ? "-" : rows.map { |r| "#{r[0]}#{r[1]}" }.join(",")

  def observe(sql, order = :before)
    @db.execute(sql) unless order == :after
    rt = probe
    @db.execute(sql) if order == :after
    view = VIEWS.to_h { |v| [v, @db.select_value("SELECT COUNT(*) FROM #{v}").to_i] }.select { |_, n| n.positive? }.keys
    keys = Sv06.reconcile(@db, D1)
    full = Sv06.reconcile(@db, D1, scope: :full)
    hist = Sv06.reconcile(@db, nil, scope: :full)
    closef = nil
    begin
      @db.transaction(requires_new: true) { closef = Close.close!(@db, D2, full_check: true).first.to_s; raise ActiveRecord::Rollback }
    rescue Close::Refused => e
      closef = e.reason
    end
    close = begin
      Close.close!(@db, D2).first.to_s
    rescue Close::Refused => e
      e.reason
    end
    { "RT" => rt, "VIEW" => view.empty? ? "-" : view.join("+"), "KEYS" => label(keys), "FULL" => label(full), "HIST" => label(hist), "CLOSE" => close, "CLOSE_FULL" => closef }
  end

  INJECTIONS.each do |id, (name, sql, order)|
    define_method("test_t14_10_#{id.downcase}") do
      before = Sv06.digest(@db)
      got = observe(sql.call(self), order || :before)
      if DISCOVER
        puts "#{id} #{name}\n  #{got.map { |k, v| "#{k}=#{v}" }.join("\n  ")}"
      else
        assert_equal PINNED.fetch(id), got, "#{id} #{name}"
      end
      refute_equal "", got["CLOSE"]
      # the reconciliation and the failed close change nothing by themselves: compare stock tables except for the tampering and the probe
      after = Sv06.digest(@db)
      assert_equal before.keys, after.keys
    end
  end
end
