# Document replay only. Table names and cells are data, never executable SQL.
src = File.read(ARGV.first || File.join(__dir__,"../docs/50-results/PRJ-001-EX-007-Full-Data-Simulation-v2.3.md"))
summary, changes, final = src.split(/^## [23]\. /)
def cells(line) = line.strip.split("|")[1..].map(&:strip)
def records(block)
  names, _, *data = block.lines.map { |line| cells(line) }
  data.map { |r| raise "shape" unless r.length==names.length; names.zip(r).to_h }
end
expected = summary.lines.grep(/^\| \d+ \|/).first(21).map { |l| cells(l).drop(2).map { |v| Integer(v) } }
db = Hash.new { |h,k| h[k]=[] }
steps = changes.split(/^### STEP /).drop(1)
raise "steps" unless steps.size == 21
steps.each_with_index do |part,n|
  raise "order" unless part.start_with?("%02d." % n)
  part.scan(/^\*\*(\w+) — (INSERT|UPDATE) \([^\n]+\*\*\s*((?:^\|.*\n)+)/) do |t,op,block|
    records(block).each do |r|
      if op=="INSERT"
        db[t] << r
      else
        id,col,old,value=r.values
        hits=db[t].select { |row| row.values.first(id.split("/").length).join("/")==id }
        raise "#{n} #{t} #{r}" unless hits.size==1 && hits.first.fetch(col)==old
        hits.first[col]=value
      end
    end
  end
  hand = %w[S1 S2 S3].map do |id|
    total=db["STOCK_LEDGER"].select{|l|l["SLICE_ID"]==id}.sum{|l|Integer(l["ON_HAND_DELTA"])}
    raise "ledger" unless db["STOCK_SLICE"].find{|s|s["SLICE_ID"]==id}["ON_HAND_QTY"]==total.to_s
    total
  end
  open_qty = %w[C0 C1 C2].map do |id|
    total=db["STOCK_LEDGER"].select{|r|r["COMMITMENT_ID"]==id}.sum{|r|Integer(r["COMMITMENT_DELTA"])}
    raise "commitment" unless total==(db["STOCK_COMMITMENT"].find{|r|r["COMMITMENT_ID"]==id} || {})["OPEN_QTY"].to_i
    total
  end
  custody=db["CUSTODY_MOVEMENT"].sum{|r| (r["MOVE_TYPE"]=="ARRIVAL" ? 1 : -1)*Integer(r["QTY"])}
  held=db["STOCK_HOLD"].select{|r|r["RELEASED_AT"]=="NULL"}.sum{|r|Integer(r["HOLD_QTY"])}
  available=hand[1]-open_qty[0]-open_qty[1]-held
  actual=[custody,*hand,hand.sum,*open_qty,held,available]
  raise "#{n} #{actual} != #{expected[n]}" unless actual==expected[n]
  puts "%02d PASS %s" % [n, actual.inspect]
end
tables=final.scan(/^### \d+\. (\w+) \((\d+)행\)\s*((?:^\|.*\n)+)/)
raise "table list" unless tables.size==28 && db.keys.sort==tables.map(&:first).sort
tables.each do |t,count,block|
  raise "final #{t}" unless count.to_i==db[t].size && db[t].tally==records(block).tally
end
puts "PASS #{tables.size} tables / #{db.values.sum(&:size)} rows"
