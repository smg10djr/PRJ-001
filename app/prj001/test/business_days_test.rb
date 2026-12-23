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

  def close(day,key: "C-#{day}",confirm: 0,authorize: ALLOW)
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
    assert_equal({"closed_day"=>"2026-12-15","current_day"=>"2026-12-16","open_work"=>{"inbound"=>0,"dock"=>0,"outbound"=>0},"scenario"=>"DAY_CLOSE","version"=>1,"audit_scope"=>{"warehouse_id"=>1,"owner_id"=>1}},first)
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

  def test_at_most_62_days_at_once
    Date.stub(:current,Date.new(2026,12,15)) do
      BePeriod.update_all(business_day:"2026-11-10") # 11-11 부터 01-11 까지 62일
      refused("DAY_RANGE"){open_until("2027-01-12")}
      assert_equal "2027-01-11",open_until("2027-01-11")["opened_until"]
      assert_equal 63,days.size
    end
  end

  def test_the_day_can_be_closed_from_midnight_in_the_server_zone
    BePeriod.update_all(business_day:"2026-12-16")
    Time.use_zone("Asia/Seoul") do
      Time.stub(:now,Time.utc(2026,12,15,14,59)){refused("DAY_FUTURE"){close("2026-12-16")}}
      Time.stub(:now,Time.utc(2026,12,15,15,0)){assert close("2026-12-16")}
    end
  end

  def test_closing_never_leaves_no_open_day
    BePeriod.create!(business_day:"2026-12-16",status:"CLOSED")
    assert_equal "2026-12-17",close("2026-12-15")["current_day"]
    assert_equal [%w[2026-12-15 CLOSED],%w[2026-12-16 CLOSED],%w[2026-12-17 OPEN]],days
  end

  def test_opening_recovers_when_no_day_is_open
    Date.stub(:current,Date.new(2026,12,15)) do
      BePeriod.update_all(status:"CLOSED")
      refused("PERIOD_MISSING"){close("2026-12-15")}
      refused("DAY_ORDER"){open_until("2026-12-15")}
      assert_equal "2026-12-16",open_until("2026-12-17")["current_day"]
      assert_equal [%w[2026-12-15 CLOSED],%w[2026-12-16 OPEN],%w[2026-12-17 OPEN]],days
    end
  end

  def test_the_first_day_of_an_empty_table
    Date.stub(:current,Date.new(2026,12,15)) do
      BePeriod.delete_all
      refused("DAY_RANGE"){open_until("2026-11-13")}
      assert_equal({"opened_from"=>"2026-12-15","opened_until"=>"2026-12-15","current_day"=>"2026-12-15"},
                   open_until("2026-12-15").slice("opened_from","opened_until","current_day"))
      assert_equal [%w[2026-12-15 OPEN]],days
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
        refused("OPEN_WORK"){close(day.iso8601,confirm:work.sum-1)} if work.sum.positive? # 확인한 뒤 늘어난 경우
        assert_equal work,close(day.iso8601,confirm:work.sum)["open_work"].values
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
    refused("STOCK_MISMATCH"){close("2026-12-15",confirm:99)}
  end

  def test_permission_is_needed_on_every_pair
    @db.execute("INSERT INTO stock_avail_ctrl VALUES(1,2,1,0)")
    only_first=->(_code,scope){scope[:owner_id]==1}
    refused("DENIED"){close("2026-12-15",authorize:only_first)}
    refused("DENIED"){open_until("2026-12-16",authorize:only_first)}
    assert close("2026-12-15")
  end

  def test_an_owner_with_only_an_inbound_plan_counts_and_no_pair_at_all_is_denied
    @db.execute("INSERT INTO inbound_order(inbound_id,warehouse_id,owner_id,doc_no,inbound_type) VALUES(901,1,2,'P-901','NORMAL')")
    assert_includes BusinessDays.scopes,{warehouse_id:1,owner_id:2}
    refused("DENIED"){close("2026-12-15",authorize:->(_code,scope){scope[:owner_id]==1})}
    BusinessDays.stub(:scopes,[]){refused("DENIED"){close("2026-12-15")}}
  end

  def test_input_and_outer_transaction
    refused("FIELDS"){Executor.call("DAY_CLOSE",{request_key:"K",expected_day:"2026-12-15"},authorize:ALLOW)}
    ["1",true,-1].each{|v| refused("FIELDS"){close("2026-12-15",confirm:v)}}
    refused("KEY"){close("2026-12-15",key:"")}
    ActiveRecord::Base.transaction{refused("OUTER_TRANSACTION"){close("2026-12-15")}}
  end

  def test_failure_after_the_change_rolls_everything_back
    policy=ExecutionPolicy::Legacy.new(ALLOW)
    policy.define_singleton_method(:record_success!){|*| raise Error,"INJECTED"}
    refused("INJECTED"){close("2026-12-15",authorize:policy)}
  end
end
