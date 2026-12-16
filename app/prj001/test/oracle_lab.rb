# Run only in an isolated schema after scripts 01..03, then 04_bridge between runs.
require_relative "../lib/business_engine"
include BusinessEngine
db = ActiveRecord::Base.connection
abort "Oracle lab only" unless Rails.env.test? && db.adapter_name.downcase.include?("oracle") &&
  db.select_value("SELECT USER FROM dual").to_s.upcase == "PRJ001_BE_LAB"
n = Integer(ENV.fetch("STEP"))
c = YAML.safe_load_file(File.join(__dir__,"ex007.yml")).fetch(n)
input = c.fetch("input")
if ENV["RACE"] == "B"
  input = input.merge("source_id"=>"RACE_B", "request_key"=>"RACE_B")
end
result = Executor.call(c["code"], input, authorize: ->(_,k){k.values == [1,1,1]})
puts JSON.generate(result)
actual = [CustodyMovement.where(to_location_id:1).sum(:qty)-CustodyMovement.where(from_location_id:1).sum(:qty),
  StockSlice.find(1).on_hand_qty, StockSlice.find(2).on_hand_qty,
  db.select_value("SELECT RAW_AVAILABLE FROM V_AVAILABILITY"),WorkEvent.count,VStockLedger.count,
  WarehouseTaskLine.sum(:completed_qty)]
if n >= 10
  actual = [StockSlice.find(2).on_hand_qty, StockCommitment.where(slice_id:nil).sum(:open_qty),
    StockSlice.find(2).allocated_qty,StockAvailCtrl.first.unalloc_reserved_qty,
    VAvailability.first.raw_available,WorkEvent.count,VStockLedger.count,VStockCommitmentTxn.count]
end
raise actual.inspect unless actual == c.fetch(n >= 10 ? "expected_rights" : "expected") && db.select_value("SELECT COUNT(*) FROM V_INVARIANT_ERRORS").to_i.zero?
puts "PASS #{n}"
