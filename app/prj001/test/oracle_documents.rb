# Rails test runner, dedicated empty lab, after scripts 01,02,03_masters,07.
require_relative "../lib/business_engine"
module DocumentLab
  include BusinessEngine
  extend self
  def run
    db=ActiveRecord::Base.connection
    abort "Oracle lab only" unless Rails.env.test? && db.adapter_name.downcase.include?("oracle") &&
      db.select_value("SELECT USER FROM dual").to_s.upcase=="PRJ001_BE_LAB"
    policy=->(_,scope){scope[:warehouse_id]==1 && scope[:owner_id]==1 && scope.fetch(:product_id,1)==1}
    input=YAML.safe_load_file(File.join(__dir__,"requests.yml"))
    plan=Executor.call("INBOUND_REGISTER",input["plan"],authorize:policy)
    input["arrival"]["lines"].first["inbound_line_id"]=plan["line_ids"].first
    arrival=Executor.call("ARRIVAL_REGISTER",input["arrival"],authorize:policy)
    aid=arrival["line_ids"].first
    input["inspection"]["lines"].first["arrival_line_id"]=aid
    inspection=Executor.call("INSPECTION_REGISTER",input["inspection"],authorize:policy)
    c=YAML.safe_load_file(File.join(__dir__,"ex007.yml")).fetch(4)
    confirmation=Executor.call(c["code"],c["input"].merge("arrival_line_id"=>aid,
      "inspection_id"=>inspection["line_ids"].first),authorize:policy)
    puts JSON.pretty_generate([plan,arrival,inspection,confirmation])
    moves=CustodyMovement.where(arrival_line_id:aid)
    actual=[moves.where(to_location_id:1).sum(:qty)-moves.where(from_location_id:1).sum(:qty),
      StockSlice.find(1).on_hand_qty,VAvailability.first.raw_available,BeDocRequest.count,
      CommandReceipt.count,WorkEvent.count,VStockLedger.count]
    raise actual.inspect unless actual==[10,90,0,3,1,1,1]
    puts "STEP 01-04 PASS"
  end
end
DocumentLab.run
