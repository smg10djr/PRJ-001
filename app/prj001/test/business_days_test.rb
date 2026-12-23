require "minitest/autorun"
require "minitest/mock"
require_relative "full_setup"

# DAY-01 (ADR-DEV-026): 업무일 열기·마감. 기대값은 손으로 적었다.
class BusinessDaysTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  ALLOW=->(*){true}

  def setup = boot_lab
  def teardown = refresh_models

  def close(day,key: "C-#{day}",confirm: false,authorize: ALLOW)
    Executor.call("DAY_CLOSE",{request_key:key,expected_day:day,confirm_open_work:confirm},authorize:authorize)
  end

  def open_until(day,key: "O-#{day}",authorize: ALLOW)
    Executor.call("DAY_OPEN",{request_key:key,open_until:day},authorize:authorize)
  end

  def days = BePeriod.order(:business_day).pluck(:business_day,:status).map{|d,s| [d.to_s,s]}
  def snapshot = @db.tables.sort.to_h{|t| [t,@db.select_rows("SELECT * FROM #{t} ORDER BY rowid")]}

  def refused(reason)
    before=snapshot
    assert_equal reason,assert_raises(Error){yield}.message
    assert_equal before,snapshot
  end

  def test_close_moves_to_the_next_day_and_replays
    first=close("2026-12-15")
    assert_equal({"closed_day"=>"2026-12-15","current_day"=>"2026-12-16","open_work"=>{"inbound"=>0,"dock"=>0,"outbound"=>0},"scenario"=>"DAY_CLOSE","version"=>1},first)
    assert_equal [%w[2026-12-15 CLOSED],%w[2026-12-16 OPEN]],days
    before=snapshot
    assert_equal first,close("2026-12-15")
    assert_equal before,snapshot
    refused("REQUEST_CONFLICT"){close("2026-12-16",key:"C-2026-12-15")}
    refused("DAY_CHANGED"){close("2026-12-15",key:"again")}
  end

  def test_open_ahead_keeps_the_current_day
    assert_equal "2026-12-15",open_until("2026-12-18")["current_day"]
    assert_equal %w[2026-12-15 2026-12-16 2026-12-17 2026-12-18],days.map(&:first)
    refused("DAY_ORDER"){open_until("2026-12-18",key:"x")}
    refused("DAY_ORDER"){open_until("2026-12-14")}
    refused("DATE"){open_until("2026-02-30")}
    assert_equal "2026-12-16",close("2026-12-15")["current_day"]
    assert_equal 4,days.size
  end

  def test_open_range_and_future_close
    Date.stub(:current,Date.new(2026,12,15)) do
      refused("DAY_RANGE"){open_until("2027-01-16")}
      assert_equal "2027-01-15",open_until("2027-01-15")["opened_until"]
      close("2026-12-15")
      refused("DAY_FUTURE"){close("2026-12-16")}
    end
  end

  # 매 단계 뒤 마감해도 EX-007 이 이어진다. 남은 작업은 [도착, 입고장, 출고].
  def test_every_step_carries_over
    day=Date.new(2026,12,15)
    original=Executor.method(:call)
    moved=lambda do |code,input,**options|
      input=input.stringify_keys
      input["effective_date"]=day.iso8601 if input.key?("effective_date")
      original.call(code,input,**options,business_day:day.iso8601)
    end
    seen=[]
    Date.stub(:current,Date.new(2027,1,31)) do
      (1..20).each do |n|
        Executor.stub(:call,moved){@lab.results[n]=@lab.execute_step(n)}
        work=BusinessDays.open_work.values
        seen << work
        refused("OPEN_WORK"){close(day.iso8601)} if work.sum.positive?
        assert_equal work,close(day.iso8601,confirm:true)["open_work"].values
        day+=1
        assert_equal day.iso8601,BusinessDays.current_day
      end
    end
    assert_equal [[0,0,0],[1,0,0],[1,0,0],[1,1,0],[0,1,0],[0,1,0],[0,1,0],[0,0,0],[0,0,0]]+[[0,0,1]]*9+[[0,0,0]]*2,seen
    assert_empty @db.select_rows("SELECT * FROM v_invariant_errors")
  end

  def test_stock_mismatch_blocks_the_close_even_when_confirmed
    @lab.run(8)
    StockSlice.where(slice_id:2).update_all("on_hand_qty=on_hand_qty+1")
    refused("STOCK_MISMATCH"){close("2026-12-15",confirm:true)}
  end

  def test_permission_is_needed_on_every_pair
    @db.execute("INSERT INTO stock_avail_ctrl VALUES(1,2,1,0)")
    only_first=->(_code,scope){scope[:owner_id]==1}
    refused("DENIED"){close("2026-12-15",authorize:only_first)}
    refused("DENIED"){open_until("2026-12-16",authorize:only_first)}
    assert close("2026-12-15")
  end

  def test_input_and_outer_transaction
    refused("FIELDS"){Executor.call("DAY_CLOSE",{request_key:"K",expected_day:"2026-12-15"},authorize:ALLOW)}
    refused("FIELDS"){close("2026-12-15",confirm:"1")}
    refused("KEY"){close("2026-12-15",key:"")}
    ActiveRecord::Base.transaction{refused("OUTER_TRANSACTION"){close("2026-12-15")}}
  end

  def test_failure_after_the_change_rolls_everything_back
    policy=ExecutionPolicy::Legacy.new(ALLOW)
    policy.define_singleton_method(:record_success!){|*| raise Error,"INJECTED"}
    refused("INJECTED"){close("2026-12-15",authorize:policy)}
  end
end
