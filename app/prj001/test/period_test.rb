require "minitest/autorun"
require_relative "full_setup"

class PeriodTest < Minitest::Test
  include FullSetup
  include BusinessEngine
  TODAY="2026-12-15"
  TOMORROW="2026-12-16"
  ALLOW=->(*){true}

  def setup
    boot_lab
    @plan=YAML.safe_load_file(File.join(__dir__,"requests.yml")).fetch("plan")
  end

  def teardown
    refresh_models
  end

  def snapshot
    @db.tables.sort.to_h{|t| [t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")]}
  end

  def blocked(reason)
    before=snapshot
    assert_equal reason,assert_raises(Error){yield}.message
    assert_equal before,snapshot
  end

  def test_every_step_rejects_new_work_but_replays_success
    @lab.run(0)
    (1..20).each do |n|
      %w[CLOSING CLOSED].each do |status|
        BePeriod.update_all(status:status)
        blocked("CLOSED"){@lab.execute_step(n)}
      end
      BePeriod.update_all(status:"OPEN")
      @lab.run(n)
      BePeriod.update_all(status:"CLOSED")
      before=snapshot
      assert_equal @lab.results[n],@lab.execute_step(n)
      assert_equal before,snapshot
    end
  end

  def test_other_document_profiles
    @lab.run(1)
    BePeriod.update_all(status:"CLOSED")
    blocked("CLOSED"){Executor.call("TRANSFER_PLAN_REGISTER",@plan.merge("request_key"=>"T"),authorize:ALLOW)}
    revise={request_key:"U",warehouse_id:1,owner_id:1,lines:[{inbound_line_id:InboundLine.first.id,revision_no:1,plan_base_qty:110}]}
    blocked("CLOSED"){Executor.call("INBOUND_REVISE",revise,authorize:ALLOW)}
    assert_equal 100,InboundLine.first.plan_base_qty
    blocked("DENIED"){Executor.call("INBOUND_REGISTER",@plan,authorize: ->(*){false})}
    blocked("REQUEST_CONFLICT"){Executor.call("INBOUND_REGISTER",@plan.merge("doc_no"=>"B"),authorize:ALLOW)}
  end

  def test_future_orders_only
    @lab.run(3)
    BePeriod.update_all(status:"CLOSED")
    BePeriod.create!(business_day:TOMORROW,status:"OPEN")
    opts={authorize:ALLOW,business_day:TODAY}
    receipt=PickLab::DATA_SET[4]["input"].merge("arrival_line_id"=>ArrivalLine.first.id,"inspection_id"=>Inspection.first.id)
    blocked("PERIOD_AMBIGUOUS"){@lab.execute_step(4)}
    blocked("CLOSED"){Executor.call("RECEIPT_CONFIRM",receipt,**opts)}
    blocked("PERIOD_MISMATCH"){Executor.call("RECEIPT_CONFIRM",receipt.merge("effective_date"=>TOMORROW),**opts)}
    blocked("FIELDS"){Executor.call("CUSTODY_RETURN",{request_key:"R",warehouse_id:1,owner_id:1,
      effective_date:TOMORROW,lines:[{arrival_line_id:1,return_qty:10}]},**opts)}
    plan=@plan.merge("request_key"=>"F","doc_no"=>"F","effective_date"=>TOMORROW)
    blocked("PERIOD_AMBIGUOUS"){Executor.call("INBOUND_REGISTER",plan,authorize:ALLOW)}
    blocked("PERIOD_MISMATCH"){Executor.call("INBOUND_REGISTER",plan.merge("effective_date"=>"2026-12-14"),**opts)}
    result=Executor.batch("INBOUND_REGISTER",[plan],**opts).first
    assert_equal TOMORROW,result["business_day"]
    order={request_key:"SO",warehouse_id:1,owner_id:1,ship_to_party_id:2,ext_order_no:"SO",
      split_no:1,lines:[{product_id:1,request_qty:80}],effective_date:TOMORROW}
    assert_equal TOMORROW,Executor.call("OUTBOUND_REGISTER",order,**opts)["business_day"]
    BePeriod.update_all(status:"CLOSED")
    assert_equal result,Executor.call("INBOUND_REGISTER",plan,authorize:ALLOW)
    blocked("REQUEST_CONFLICT"){Executor.call("INBOUND_REGISTER",plan.merge("effective_date"=>TODAY),**opts)}
    blocked("CLOSED"){Executor.call("OUTBOUND_REGISTER",order.merge(request_key:"NEW"),**opts)}
  end

  def test_missing_unknown_and_invalid
    BePeriod.update_all(status:"UNKNOWN")
    blocked("CLOSED"){@lab.execute_step(1)}
    blocked("DATE"){Executor.call("INBOUND_REGISTER",@plan.merge("effective_date"=>"2026-02-30"),authorize:ALLOW)}
    blocked("PERIOD_MISSING"){Executor.call("INBOUND_REGISTER",@plan.merge("effective_date"=>TOMORROW),authorize:ALLOW)}
    BePeriod.delete_all
    blocked("PERIOD_MISSING"){@lab.execute_step(1)}
  end
end
