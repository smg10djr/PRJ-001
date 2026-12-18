module Reconcile
  include BusinessEngine
  def cells(l) = l.strip.split("|")[1..].map(&:strip)
  def compare_step(n)
    balances=StockSlice.order(:slice_id).pluck(:on_hand_qty,:allocated_qty)
    hand=balances.map(&:first)
    custody=CustodyMovement.where(to_location_id:1).sum(:qty)-CustodyMovement.where(from_location_id:1).sum(:qty)
    claims=%w[UNALLOCATED ALLOCATED PICKED].map{|stage|StockCommitment.where(commitment_stage:stage).sum(:open_qty)}
    holds=StockHold.where(released_at:nil).sum(:hold_qty)
    remain=VCheckRemaining.order(:check_id).pluck(:remaining_qty)
    tasks=%w[PUTAWAY PICK].map{|kind|WarehouseTaskLine.where(task_id:WarehouseTask.where(task_type:kind).select(:task_id)).sum(:completed_qty)}
    values=[custody,*hand,hand.sum,*claims,holds,VAvailability.first.raw_available,*balances.map(&:last),
      StockAvailCtrl.first.unalloc_reserved_qty,remain[0]||0,remain[1]||0,OutboundLine.sum(:issued_qty),*tasks]
    want=(@summary[n].drop(2)+@summary[21+n].drop(1)).map{|v|Integer(v)}
    raise "STEP #{n}: #{values.inspect} != #{want.inspect}" unless values==want && values.size==19
    @checks ||= File.read(File.join(__dir__,"../db/14_event_checks.sql")).gsub(/--.*$/,"").split(";").map(&:strip).reject(&:empty?)
    # SV-02: 오류 뷰 v_invariant_errors는 같은 시점(사이에 쓰기 없음)에 COUNT와 진단 SQL(select *)로 두 번 읽혔다.
    # 진단 SQL이 14_event_checks.sql에 있으면 그 결과 한 번으로 판정하고 행을 오류 메시지에 싣는다. 없으면 COUNT로 읽는다.
    shared=@checks.index{|sql| sql.gsub(/\s+/," ").casecmp?("select * from v_invariant_errors")}
    %w[v_invariant_errors v_ship_errors v_restriction_errors v_inbound_errors].each do |view|
      if view=="v_invariant_errors" && shared
        rows=ActiveRecord::Base.connection.select_rows(@checks[shared])
        raise "STEP #{n} #{view}: #{rows.first(5).inspect}" unless rows.empty?
      else
        raise "STEP #{n} #{view}" unless ActiveRecord::Base.connection.select_value("SELECT COUNT(*) FROM #{view}").to_i.zero?
      end
    end
    @checks.each_with_index do |sql,i|
      next if i==shared # 위에서 같은 SQL을 이미 평가했다. 번호(A7 check N)는 파일 순서를 유지한다.
      raise "STEP #{n} A7 check #{i+1}" unless ActiveRecord::Base.connection.select_rows(sql).empty?
    end
    @trace << [n,@summary[n][1],*values.map(&:to_i)]
  end
end

module Reconcile
  TABLES=%w[party product warehouse location lot stock_avail_ctrl stock_slice stock_commitment
    stock_hold shipment_line receipt_line custody_movement arrival_line stock_ledger
    outbound_line outbound_check ship_check_use work_event warehouse_task_line inbound_order
    inbound_line arrival inspection command_receipt receipt warehouse_task outbound_order shipment].freeze
  attr_reader :normalized,:ids

  def build_keys
    @ids={}
    {party_id:%w[O1 B1 V1],warehouse_id:%w[W1],product_id:%w[P1],location_id:%w[RCV A01 STG],
     lot_id:%w[L1],slice_id:%w[S1 S2 S3],assigned_user_id:%w[U1]}.each do |k,names|
      @ids[k.to_s]=names.each_with_index.to_h{|s,i|[i+1,s]}
    end
    {"inbound_id"=>{1=>"IB1"},"arrival_id"=>{2=>"AR1"},"receipt_id"=>{4=>"RC1"},
     "receipt_line_id"=>{4=>"RL1"},"task_id"=>{6=>"TP1",12=>"TK1"},"outbound_id"=>{9=>"OB1"},
     "hold_id"=>{16=>"H1"},"commitment_id"=>{10=>"C0",11=>"C1",13=>"C2"},
     "shipment_id"=>{15=>"SH1",19=>"SH2"}}.each do |field,steps|
      @ids[field]=steps.to_h{|n,s|[@results[n].fetch(field).to_i,s]}
    end
    {"inbound_line_id"=>{1=>"IL1"},"arrival_line_id"=>{2=>"AL1"},"inspection_id"=>{3=>"I1"},
     "task_line_id"=>{6=>"TL1",12=>"TL2"},"outbound_line_id"=>{9=>"OL1"},
     "check_id"=>{14=>"Q1",18=>"Q2"}}.each do |field,steps|
      @ids[field]=steps.to_h{|n,s|[@results[n].fetch("line_ids").first.to_i,s]}
    end
    @ids["event_id"]={4=>1,7=>2,8=>3,10=>8,11=>9,13=>4,15=>5,16=>10,17=>6,19=>7,20=>11}
      .to_h{|n,s|[@results[n].fetch("event_id").to_i,"E%02d"%s]}
    @ids["command_id"]=CommandReceipt.all.to_h{|c|[c.id.to_i,c.request_key.sub("EX007-","CMD")]}
    @ids["custody_move_id"]=CustodyMovement.order(:custody_move_id).pluck(:custody_move_id).each_with_index.to_h{|id,i|[id.to_i,"M#{i+1}"]}
    %w[owner_id source_party_id ship_to_party_id].each{|k|@ids[k]=@ids["party_id"]}
    %w[from_location_id to_location_id dock_location_id].each{|k|@ids[k]=@ids["location_id"]}
    @ids["actual_product_id"]=@ids["product_id"]
    @ids["from_slice_id"]=@ids["slice_id"]
    @ids["original_event_id"]=@ids["event_id"]
  end

  def convert(field,v,row)
    return "NULL" if v.nil?
    return @ids[field].fetch(Integer(v)) if @ids.key?(field)
    case field
    when "effective_date" then v.to_s[0,10]
    when "released_at" then "RELEASED"
    when "shipment_no"
      raise "shipment number" unless v=="SH-#{row.fetch('shipment_id').to_i}"
      @ids["shipment_id"].fetch(row.fetch("shipment_id").to_i)
    when "result_data"
      data=JSON.parse(v)
      n=row.fetch("request_key").split("-").last.to_i
      raise "result mismatch" unless data==@results[n]
      label=%w[receipt_id shipment_id hold_id commitment_id].filter_map{|k|@ids[k].fetch(data[k]) if data.key?(k) && (k!="commitment_id" || n==10 || n==11)}.first
      label="#{label} RELEASED" if n==20
      [label,@ids["event_id"].fetch(data.fetch("event_id"))].compact.join("/")
    else
      return v.to_i.to_s if v.is_a?(Numeric) && v==v.to_i
      v.to_s
    end
  end

  def compare_tables
    build_keys
    @normalized={}
    entries=@source.split(/^## 3\. /).last.scan(/^### \d+\. (\w+) \((\d+)행\)\s*((?:^\|.*\n)+)/)
    raise "table list" unless entries.map{|t,_,_|t.downcase}==TABLES
    db=ActiveRecord::Base.connection
    entries.to_h do |name,count,block|
      columns,_,*expected=block.lines.map{|l|cells(l)}
      expected.each{|row|row[columns.index("RELEASED_AT")]="RELEASED"} if name=="STOCK_HOLD"
      rows=db.select_all("SELECT * FROM #{name.downcase}").to_a.map do |raw|
        row=raw.transform_keys(&:downcase)
        columns.map{|col|convert(col.downcase,row.fetch(col.downcase),row)}
      end
      raise "#{name}: actual #{rows-expected}, missing #{expected-rows}" unless rows.size==count.to_i && rows.tally==expected.tally
      @normalized[name]=rows.map{|r|columns.zip(r).to_h}
      [name,rows.size]
    end
  end
end
