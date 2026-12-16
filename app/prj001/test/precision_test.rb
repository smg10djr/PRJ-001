require "minitest/autorun"
require_relative "full_setup"

# ADR-DEV-005: 3-decimal quantities on SQLite REAL storage.
class PrecisionTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  VIEWS=%w[v_invariant_errors v_ship_errors v_inbound_errors v_restriction_errors].freeze

  # Replays EX-007 with every *_qty input transformed linearly.
  class ScaledLab < FullLab
    def initialize(transform)
      super()
      @transform=transform
    end

    def scale(v)
      case v
      when Hash then v.to_h{|k,x| [k,k.to_s.end_with?("_qty") ? @transform.call(BigDecimal(x.to_s)).to_s("F") : scale(x)]}
      when Array then v.map{|x| scale(x)}
      else v
      end
    end

    def issue(code,input) = super(code,scale(input))
  end

  def setup = boot_lab
  def teardown = refresh_models

  def errors
    db=ActiveRecord::Base.connection
    checks=File.read(File.join(__dir__,"../db/14_event_checks.sql")).gsub(/--.*$/,"").split(";").map(&:strip).reject(&:empty?)
    VIEWS.flat_map{|v| db.select_rows("SELECT rule_code,entity_id FROM #{v}")}+checks.flat_map{|q| db.select_rows(q)}
  end

  def replay(transform)
    lab=ScaledLab.new(transform)
    (1..20).each do |n|
      lab.results[n]=lab.execute_step(n)
      assert_empty errors,"STEP #{n}"
    end
    want=->(q){transform.call(BigDecimal(q))}
    assert_equal [0,10,0].map(&want),StockSlice.order(:slice_id).pluck(:on_hand_qty)
    assert_equal want.(80),OutboundLine.sum(:issued_qty)
    assert_equal want.(10),BigDecimal(VAvailability.first.raw_available.to_s)
    assert_equal [11,14],[WorkEvent.count,StockLedger.count]
  end

  def test_milli_quantities_complete_ex007
    replay(->(q){q/1000})
  end

  def test_three_decimal_factor_completes_ex007
    replay(->(q){q*BigDecimal("0.037")})
  end

  def test_twelve_integer_digits_complete_ex007
    replay(->(q){q*10**9+q/1000})
  end

  def test_rounding_still_detects_one_thousandth
    replay(->(q){q/1000})
    StockSlice.where(slice_id:2).update_all("on_hand_qty=on_hand_qty+0.001")
    assert_includes errors.map(&:first),"R1_LEDGER"
  end

  def test_thirteen_integer_digits_rejected_before_change
    lab=FullLab.new
    plan=YAML.safe_load_file(File.join(__dir__,"requests.yml")).fetch("plan")
    plan["lines"].first["plan_base_qty"]="1000000000000"
    e=assert_raises(Error){lab.issue("INBOUND_REGISTER",plan)}
    assert_equal "PRECISION",e.message
    assert_equal 0,InboundOrder.count
    3.times{|n| lab.results[n+1]=lab.execute_step(n+1)}
    e=assert_raises(Error){lab.issue("RECEIPT_CONFIRM",PickLab::DATA_SET.fetch(4)["input"].merge("confirmed_qty"=>"1000000000000.001"))}
    assert_equal "PRECISION",e.message
    assert_equal [0,0],[WorkEvent.count,StockLedger.count]
  end
end
