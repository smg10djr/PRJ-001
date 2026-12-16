# EX-007 only. Fail closed on duplicate keys, mismatched slices or changed quantities.
require "json"
base=File.expand_path("..",__dir__)
old=JSON.parse(File.read("#{base}/test/a8_sample.json"))
ledger=JSON.parse(File.read("#{base}/results/audit.json")).fetch("normalized").fetch("STOCK_LEDGER")
claims=old.fetch("STOCK_COMMITMENT").to_h{|r|r.values_at("COMMITMENT_ID","SLICE_ID")}
moves=old.fetch("STOCK_LEDGER")
txns=old.fetch("STOCK_COMMITMENT_TXN")
raise "duplicate txn" unless txns.map{|r|r.fetch("TXN_ID")}.uniq.size==txns.size
output=["TXN_ID,EVENT_ID,LEG_NO,COMMITMENT_ID,COMMITMENT_DELTA"]
keys=ledger.map do |r|
  e,l,s,c,h,d=r.values_at("EVENT_ID","LEG_NO","SLICE_ID","COMMITMENT_ID","ON_HAND_DELTA","COMMITMENT_DELTA")
  if h!="0"
    expected=[e,l,s,c,h]
    matches=moves.select{|m|m.values_at("EVENT_ID","LEG_NO","SLICE_ID","COMMITMENT_ID","QTY_DELTA")==expected}
    raise "movement #{expected}" unless matches.size==1
    moves.delete(matches.first)
  end
  if d!="0"
    raise "slice" unless claims.fetch(c)==s
    matches=txns.select{|t|t.values_at("EVENT_ID","COMMITMENT_ID","QTY_DELTA")==[e,c,d]}
    raise "ambiguous or missing claim" unless matches.size==1
    output << [txns.delete(matches.first).fetch("TXN_ID"),e,l,c,d].join(",")
  end
  [e,l]
end
raise "coverage" unless keys.uniq.size==14 && keys.size==14 && moves.empty? && txns.empty? && output.size==10
File.write("#{base}/results/txn_crosswalk.csv",output.join("\n")+"\n")
puts "PASS A8 EX-007: 11 movements + 9 claims -> 14 unified legs, 9 TXN_ID mappings"
