# SV-05 B2 (ADR-DEV-022 D6-1 premise): can the changed-set check also cover slice.allocated_qty (error view R2), the hold limit (R6) and
# the control row stock_avail_ctrl (R4)? Lab prototype, SQLite, no permanent object: plain SELECTs over the keys of lab_change.
# The control key is (warehouse, owner, product) and does not fit the single key_id column of lab_change; the prototype DERIVES it
# from the changed SLICE and COMMIT keys by join (candidate C-derive). Candidates are compared in the result document.
#   cd app/prj001; ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/ctrl_key_test.rb --seed 1234
require "minitest/autorun"
require_relative "../../../prj001/test/full_setup"
require_relative "../sv03_lab"

module CtrlKeyCheck
  module_function

  # keys: { "SLICE" => [ids], "COMMIT" => [ids] } as registered in lab_change. Returns [[rule, entity]] comparable with v_invariant_errors.
  def findings(db, keys)
    s = Sv03.ids(keys.fetch("SLICE", []))
    c = Sv03.ids(keys.fetch("COMMIT", []))
    out = []
    # slices touched directly, or through a changed commitment that sits on a slice
    slice_set = "SELECT #{s.empty? ? 'NULL' : s.join(' AS slice_id UNION SELECT ') + ' AS slice_id'}"
    comm_slices = c.empty? ? "SELECT NULL AS slice_id WHERE 0" : "SELECT slice_id FROM stock_commitment WHERE commitment_id IN (#{c.join(',')}) AND slice_id IS NOT NULL"
    sl = "SELECT slice_id FROM (#{slice_set} UNION #{comm_slices}) WHERE slice_id IS NOT NULL"
    db.select_rows(<<~SQL).each { |r| out << ["R2_ALLOCATION", r[0].to_i] }
      SELECT s.slice_id FROM stock_slice s
      LEFT JOIN (SELECT slice_id, SUM(open_qty) q FROM stock_commitment WHERE slice_id IN (#{sl}) GROUP BY slice_id) x ON x.slice_id = s.slice_id
      WHERE s.slice_id IN (#{sl}) AND ROUND(s.allocated_qty - COALESCE(x.q, 0), 3) <> 0
    SQL
    db.select_rows(<<~SQL).each { |r| out << ["R6_HOLD", r[0].to_i] }
      SELECT s.slice_id FROM stock_slice s JOIN v_hold_sum h ON h.slice_id = s.slice_id
      WHERE s.slice_id IN (#{sl}) AND ROUND(s.allocated_qty + h.hold_qty - s.on_hand_qty, 3) > 0
    SQL
    # control rows derived from the same keys: (warehouse, owner, product) of each changed slice and each changed commitment
    ctrl = <<~SQL
      SELECT warehouse_id, owner_id, product_id FROM stock_slice WHERE slice_id IN (#{sl})
      #{c.empty? ? '' : "UNION SELECT warehouse_id, owner_id, product_id FROM stock_commitment WHERE commitment_id IN (#{c.join(',')})"}
    SQL
    db.select_rows(<<~SQL).each { |r| out << ["R4_UNALLOC", r[0].to_i] }
      SELECT k.product_id FROM stock_avail_ctrl k
      JOIN (#{ctrl}) d ON d.warehouse_id = k.warehouse_id AND d.owner_id = k.owner_id AND d.product_id = k.product_id
      LEFT JOIN (SELECT warehouse_id, owner_id, product_id, SUM(open_qty) q FROM stock_commitment WHERE commitment_stage = 'UNALLOCATED'
                 GROUP BY warehouse_id, owner_id, product_id) x
        ON x.warehouse_id = k.warehouse_id AND x.owner_id = k.owner_id AND x.product_id = k.product_id
      WHERE ROUND(k.unalloc_reserved_qty - COALESCE(x.q, 0), 3) <> 0
    SQL
    out.sort
  end
end

class Sv05CtrlKeyTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  D1 = "2026-12-14"
  D2 = "2026-12-15"
  NOW = "2026-12-18 09:00:00"
  RULES = %w[R2_ALLOCATION R4_UNALLOC R6_HOLD].freeze

  def setup
    boot_lab
    Sv03.install(@db)
    (1..14).each { |i| @lab.results[i] = @lab.execute_step(i) }
    WorkEvent.update_all(effective_date: D1, posted_at: "2026-12-14 18:00:00")
    BePeriod.create!(business_day: D1, status: "CLOSED")
    Sv03.build_baseline(@db, D1)
    @ol = @lab.results[9]["line_ids"].first
    @cid = @lab.results[13]["commitment_id"]
    # a committed shipment of 1 unit: its slice (3) and claim become the pending changed keys
    allow = ->(_, s) { s[:warehouse_id] == 1 && s[:owner_id] == 1 && s.fetch(:product_id, 1) == 1 }
    c = PickLab::DATA_SET.fetch("15_ship")
    Executor.call(c["code"], c["input"].merge({ outbound_line_id: @ol, commitment_id: @cid, ship_qty: 1, request_key: "K1", source_id: "K1" }.stringify_keys),
                  authorize: Sv03::CapturePolicy.new(@db, allow, now: -> { NOW }), business_day: D2)
    @keys = Sv03.pending_keys(@db).group_by(&:first).transform_values { |l| l.map(&:last) }
  end

  def teardown = refresh_models

  def view_findings(keys)
    s = Sv03.ids(keys.fetch("SLICE", []))
    c = Sv03.ids(keys.fetch("COMMIT", []))
    all = @db.select_rows("SELECT rule_code, entity_id FROM v_invariant_errors WHERE rule_code IN ('R2_ALLOCATION','R4_UNALLOC','R6_HOLD')").map { |r, e| [r, e.to_i] }
    slices = (s + @db.select_values("SELECT slice_id FROM stock_commitment WHERE commitment_id IN (#{c.join(',')}) AND slice_id IS NOT NULL").map(&:to_i)).uniq
    prods = @db.select_values("SELECT product_id FROM stock_slice WHERE slice_id IN (#{slices.join(',')})").map(&:to_i) +
            @db.select_values("SELECT product_id FROM stock_commitment WHERE commitment_id IN (#{c.join(',')})").map(&:to_i)
    all.select { |r, e| (r == "R4_UNALLOC" ? prods.include?(e) : slices.include?(e)) }.sort
  end

  def test_keys_registered_by_the_probe
    assert_equal [@cid.to_i], @keys["COMMIT"]
    assert_equal [3], @keys["SLICE"]
  end

  def test_clean_state_has_no_findings
    assert_empty CtrlKeyCheck.findings(@db, @keys)
    assert_empty view_findings(@keys)
  end

  # The SV-03 on-hand check never looks at allocated_qty or the control row: it passes, the error view and the prototype fail.
  def test_allocated_and_control_tamper_on_listed_keys
    { "allocated -1 on the listed slice (the CHECK allocated<=on_hand blocks +1 here)" => ["UPDATE stock_slice SET allocated_qty = allocated_qty - 1 WHERE slice_id = 3", [["R2_ALLOCATION", 3]]],
      "control unalloc_reserved +1 of the listed product" => ["UPDATE stock_avail_ctrl SET unalloc_reserved_qty = unalloc_reserved_qty + 1", [["R4_UNALLOC", 1]]] }.each do |name, (sql, want)|
      @db.transaction do
        @db.execute(sql)
        assert_empty Sv03.check_keys(@db, D1, @keys), "#{name}: the SV-03 on-hand/open_qty check does not see it"
        assert_equal want, view_findings(@keys), "#{name}: error view restricted to the keys"
        assert_equal want, CtrlKeyCheck.findings(@db, @keys), "#{name}: prototype finds the same rows"
        raise ActiveRecord::Rollback
      end
    end
  end

  # Same result as the error views for the listed keys over every single-column tamper of the three covered rules.
  def test_prototype_equals_error_view_on_listed_keys
    sqls = ["UPDATE stock_slice SET allocated_qty = allocated_qty + 1 WHERE slice_id = 3",
            "UPDATE stock_slice SET allocated_qty = allocated_qty - 1 WHERE slice_id = 3",
            "UPDATE stock_commitment SET open_qty = open_qty + 1 WHERE commitment_id = #{@cid}",
            "UPDATE stock_avail_ctrl SET unalloc_reserved_qty = unalloc_reserved_qty + 2",
            "INSERT INTO stock_hold(hold_id,slice_id,hold_qty,hold_reason) VALUES (9001,3,500,'LAB')"]
    sqls.each do |sql|
      @db.transaction do
        begin
          @db.execute(sql)
        rescue ActiveRecord::StatementInvalid
          raise ActiveRecord::Rollback # a constraint already blocks this tamper; nothing to compare
        end
        assert_equal view_findings(@keys), CtrlKeyCheck.findings(@db, @keys), sql
        raise ActiveRecord::Rollback
      end
    end
  end

  # Not covered by design: an untouched key. Same limit as the on-hand check; only the independent full scan finds it.
  def test_untouched_key_is_not_seen
    @db.transaction do
      @db.execute("UPDATE stock_slice SET allocated_qty = allocated_qty + 1 WHERE slice_id = 2")
      assert_empty CtrlKeyCheck.findings(@db, @keys)
      assert_includes @db.select_rows("SELECT rule_code, entity_id FROM v_invariant_errors").map { |r, e| [r, e.to_i] }, ["R2_ALLOCATION", 2]
      raise ActiveRecord::Rollback
    end
  end
end
