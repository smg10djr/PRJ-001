# PG-02 (P07-B): NUMERIC(18,3) precision on PostgreSQL. Inputs as in test/precision_test.rb (ADR-DEV-005, Q10 A).
require "minitest"
require_relative "pg_support"
require_relative "../test/full_lab"

class Pg02PrecisionTest < Minitest::Test
  include PgTestDatabase
  include BusinessEngine
  VIEWS = %w[v_invariant_errors v_ship_errors v_inbound_errors v_restriction_errors].freeze

  class ScaledLab < FullLab
    def initialize(transform)
      super()
      @transform = transform
    end

    def scale(v)
      case v
      when Hash then v.to_h { |k, x| [k, k.to_s.end_with?("_qty") ? @transform.call(BigDecimal(x.to_s)).to_s("F") : scale(x)] }
      when Array then v.map { |x| scale(x) }
      else v
      end
    end

    def issue(code, input) = super(code, scale(input))
  end

  def errors
    checks = File.read(File.join(PgBundle::ROOT, "db", "14_event_checks.sql")).gsub(/--.*$/, "").split(";").map(&:strip).reject(&:empty?)
    VIEWS.flat_map { |v| @db.select_rows("SELECT rule_code,entity_id FROM #{v}") } + checks.flat_map { |q| @db.select_rows(q) }
  end

  def replay(transform)
    lab = ScaledLab.new(transform)
    (1..20).each do |n|
      lab.results[n] = lab.execute_step(n)
      assert_empty errors, "STEP #{n}"
    end
    want = ->(q) { transform.call(BigDecimal(q)) }
    assert_equal [0, 10, 0].map(&want), StockSlice.order(:slice_id).pluck(:on_hand_qty)
    assert_equal want.(80), OutboundLine.sum(:issued_qty)
    assert_equal want.(10), BigDecimal(VAvailability.first.raw_available.to_s)
    assert_equal [11, 14], [WorkEvent.count, StockLedger.count]
  end

  def test_milli_quantities = replay(->(q) { q / 1000 })
  def test_three_decimal_factor = replay(->(q) { q * BigDecimal("0.037") })
  def test_twelve_integer_digits = replay(->(q) { q * 10**9 + q / 1000 })

  def test_round_still_detects_one_thousandth
    replay(->(q) { q / 1000 })
    StockSlice.where(slice_id: 2).update_all("on_hand_qty=on_hand_qty+0.001")
    assert_includes errors.map(&:first), "R1_LEDGER"
  end

  def snapshot = @db.tables.sort.to_h { |t| [t, @db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY 1")] }

  def test_engine_rejects_13_digits_and_4_decimals_before_any_change
    lab = FullLab.new
    plan = YAML.safe_load_file(File.join(PgBundle::ROOT, "test", "requests.yml")).fetch("plan")
    ["1000000000000", "0.0005", "0.0004", "-1"].each do |bad|
      before = snapshot
      plan["lines"].first["plan_base_qty"] = bad
      e = assert_raises(Error) { lab.issue("INBOUND_REGISTER", plan) }
      assert_includes %w[PRECISION QTY LINE_FIELDS], e.message, bad
      assert_equal before, snapshot, "rejected #{bad} changed rows"
    end
    3.times { |n| lab.results[n + 1] = lab.execute_step(n + 1) }
    before = snapshot
    e = assert_raises(Error) { lab.issue("RECEIPT_CONFIRM", PickLab::DATA_SET.fetch(4)["input"].merge("confirmed_qty" => "1000000000000.001")) }
    assert_equal "PRECISION", e.message
    assert_equal before, snapshot
  end

  # Outside the engine (test SQL only): what numeric(18,3) itself does. Recorded as observed.
  def test_direct_numeric_storage_observed
    @db.execute("UPDATE stock_avail_ctrl SET unalloc_reserved_qty=0.0005")
    assert_equal BigDecimal("0.001"), StockAvailCtrl.first.unalloc_reserved_qty # rounds half away from zero
    @db.execute("UPDATE stock_avail_ctrl SET unalloc_reserved_qty=0.0004")
    assert_equal BigDecimal("0"), StockAvailCtrl.first.unalloc_reserved_qty
    @db.execute("UPDATE stock_avail_ctrl SET unalloc_reserved_qty=999999999999999.999")
    assert_equal BigDecimal("999999999999999.999"), StockAvailCtrl.first.unalloc_reserved_qty
    err = assert_raises(ActiveRecord::RangeError) { @db.execute("UPDATE stock_avail_ctrl SET unalloc_reserved_qty=1000000000000000") }
    assert_equal "22003", err.cause.result.error_field(PG::PG_DIAG_SQLSTATE)
  end

  # P07-A review L3: a PostgreSQL date column silently drops a time part, where SQLite's trunc() CHECK refused it
  # (Q16 replaced that CHECK by the date type). The engine accepts only YYYY-MM-DD (parse_day -> DATE), so a time can
  # reach the column only through SQL outside the engine. Both facts are pinned here.
  def test_effective_date_time_part
    lab = FullLab.new
    3.times { |n| lab.results[n + 1] = lab.execute_step(n + 1) }
    before = snapshot
    input = PickLab::DATA_SET.fetch(4)["input"].merge("arrival_line_id" => lab.results[2]["line_ids"].first,
                                                        "inspection_id" => lab.results[3]["line_ids"].first)
    ["2026-12-15 10:00:00", "2026-12-15T10:00:00Z", "2026-12-15 "].each do |bad|
      e = assert_raises(Error) { lab.issue("RECEIPT_CONFIRM", input.merge("effective_date" => bad)) }
      assert_equal "DATE", e.message, bad
    end
    assert_equal before, snapshot
    @db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES (9001,'WMS','t','h')")
    @db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) VALUES (9001,9001,'t','h','RECEIPT','2026-12-15 10:00:00')")
    assert_equal Date.new(2026, 12, 15), WorkEvent.find(9001).effective_date # observed: time part dropped, no error
  end
end
