require_relative "../../prj001/test/full_setup"
require_relative "install"
require "csv"
require "tmpdir"

class Checks
  include FullSetup
  include BusinessEngine
  class RollbackProbe < StandardError; end
  def snapshot
    @db.tables.sort.to_h { |t| [t,@db.select_rows("select * from #{@db.quote_table_name(t)} order by rowid")] }
  end
  def cases
    pool=@db.select_value("select commitment_id from stock_commitment where slice_id is null")
    e=@db.select_value("select event_id from work_event where event_type='RECEIPT'")
    id=@db.select_value("select command_id from work_event where event_id=#{e}")
    line=@db.select_value("select outbound_line_id from outbound_line limit 1")
    assigned=@db.select_value("select commitment_id from stock_commitment where slice_id=2")
    draft="insert into command_receipt(command_id,source_system,request_key,payload_hash) values(90001,'WMS','TEST','HASH')"
    event="insert into work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date) values(90002,90001,'S','HASH',"
    ledger="insert into stock_ledger(event_id,leg_no,slice_id,commitment_id,on_hand_delta,commitment_delta,commitment_recorded_at) values(90002,1,"
    slice="insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status) values"
    nullslice="(91000,1,1,1,2,NULL,'AVAILABLE')"
    [
      ['COMMAND_RECEIPT','duplicate key','UNIQUE',draft,"insert into command_receipt values(90009,'WMS','TEST','other',NULL,current_timestamp)"],
      ['COMMAND_RECEIPT','empty key','P03_COMMAND',"insert into command_receipt values(90001,'WMS',' ','hash',null,current_timestamp)"],
      ['COMMAND_RECEIPT','edit result','P03_COMMAND_IMMUTABLE',"update command_receipt set result_data='{}' where command_id=#{id}"],
      ['COMMAND_RECEIPT','request replay via replace','P03_COMMAND_IMMUTABLE',"insert or replace into command_receipt select command_id,source_system,request_key,'new',null,created_at from command_receipt where command_id=#{id}"],
      ['STOCK_AVAIL_CTRL','duplicate K','UNIQUE',"insert into stock_avail_ctrl values(1,1,1,0)"],
      ['STOCK_AVAIL_CTRL','unknown product','FOREIGN KEY',"insert into stock_avail_ctrl values(1,1,99999,0)"],
      ['STOCK_AVAIL_CTRL','negative pool','CHECK',"update stock_avail_ctrl set unalloc_reserved_qty=-1"],
      ['STOCK_AVAIL_CTRL','text pool','P03_NUMBER',"update stock_avail_ctrl set unalloc_reserved_qty='abc'"],
      ['STOCK_SLICE','duplicate NULL lot','UNIQUE',slice+nullslice,slice+nullslice.sub('91000','91001')],
      ['STOCK_SLICE','duplicate lot','UNIQUE',slice+nullslice.sub('NULL','1')],
      ['STOCK_SLICE','NULL lot changed','P03_SLICE_KEY',"update stock_slice set lot_id=null where slice_id=2"],
      ['STOCK_SLICE','status changed','P03_SLICE_KEY',"update stock_slice set stock_status='DAMAGED' where slice_id=2"],
      ['STOCK_SLICE','allocation exceeds stock','SLICE_FREE|CHECK',"update stock_slice set allocated_qty=11 where slice_id=2"],
      ['STOCK_SLICE','non numeric','P03_NUMBER',"update stock_slice set on_hand_qty='bad' where slice_id=2"],
      ['STOCK_SLICE','missing K','FOREIGN KEY',slice+nullslice.sub('91000,1,1,1','91000,1,1,777')],
      ['STOCK_COMMITMENT','duplicate NULL slice','UNIQUE',"insert into stock_commitment values(90009,#{line},1,1,1,null,'UNALLOCATED',0)"],
      ['STOCK_COMMITMENT','negative open','CHECK',"update stock_commitment set open_qty=-1 where commitment_id=#{pool}"],
      ['STOCK_COMMITMENT','pool assigned without slice','CHECK',"insert into stock_commitment values(90009,#{line},1,1,1,null,'ALLOCATED',1)"],
      ['STOCK_COMMITMENT','relabel allocation','P03_CLAIM_KEY',"update stock_commitment set commitment_stage='PICKED' where commitment_id=#{assigned}"],
      ['STOCK_HOLD','hold exceeds stock','P03_HOLD_LIMIT',"insert into stock_hold values(90100,2,11,'QA',null)"],
      ['STOCK_HOLD','release twice','P03_HOLD_RELEASE',"update stock_hold set released_at=NULL"],
      ['STOCK_HOLD','hold plus allocation','P03_SLICE_FREE',"insert into stock_hold values(90100,2,5,'QA',null)","update stock_slice set allocated_qty=6 where slice_id=2"],
      ['STOCK_HOLD','non-storage','P03_HOLD_LIMIT',"insert into stock_hold values(90100,1,1,'QA',null)"],
      ['WORK_EVENT','unknown type','P03_EVENT_TYPE',draft,event+"'FOO','2026-12-15')"],
      ['WORK_EVENT','invalid calendar date','P03_EVENT_DATE',draft,event+"'RECEIPT','2026-02-30')"],
      ['WORK_EVENT','edit event','P03_EVENT_IMMUTABLE',"update work_event set payload_hash='new' where event_id=#{e}"],
      ['WORK_EVENT','delete event','P03_EVENT_IMMUTABLE',"delete from work_event where event_id=#{e}"],
      ['WORK_EVENT','event after result','P03_EVENT_CLOSED',event.sub('90001',id.to_s)+"'RECEIPT','2026-12-15')"],
      ['STOCK_LEDGER','update','P03_LEDGER_IMMUTABLE',"update stock_ledger set on_hand_delta=999 where event_id=#{e}"],
      ['STOCK_LEDGER','delete','P03_LEDGER_IMMUTABLE',"delete from stock_ledger where event_id=#{e}"],
      ['STOCK_LEDGER','append after result','P03_LEDGER_CLOSED',"insert into stock_ledger(event_id,leg_no,slice_id,on_hand_delta) values(#{e},99,2,1)"],
      ['STOCK_LEDGER','replace before result','P03_LEDGER_IMMUTABLE',draft,event+"'RECEIPT','2026-12-15')",ledger+"2,null,1,0,null)",ledger.sub("insert","insert or replace")+"2,null,5,0,null)"],
      ['STOCK_LEDGER','allocated claim NULL slice','P03_CLAIM_SLICE',draft,event+"'ALLOCATE','2026-12-15')",ledger+"null,#{assigned},0,-1,current_timestamp)"],
      ['STOCK_LEDGER','wrong receipt leg','P03_LEG_TYPE',draft,event+"'RECEIPT','2026-12-15')",ledger+"2,#{assigned},0,7,current_timestamp)"],
      ['STOCK_LEDGER','mismatched ship','P03_LEG_TYPE',draft,event+"'SHIP','2026-12-15')",ledger+"2,#{assigned},-3,-2,current_timestamp)"],
      ['STOCK_LEDGER','zero delta','P03_LEG_TYPE',draft,event+"'RECEIPT','2026-12-15')",ledger+"2,null,0,0,null)"],
      ['INSPECTION','unsupported status','P03_INSPECTION',"update inspection set status='OTHER'"],
      ['CUSTODY_MOVEMENT','unsupported movement','P03_MOVE_TYPE',"update custody_movement set move_type='OTHER' where move_type='RETURN'"]
    ]
  end
  def probe(steps)
    prior=snapshot
    result=nil
    begin
      @db.transaction(requires_new:true) do
        steps[0...-1].each{|s|@db.execute(s)}
        begin
          @db.execute(steps.last)
          raise "no target" unless @db.select_value("select changes()").to_i>0
          result="ACCEPT"
        rescue ActiveRecord::StatementInvalid => error
          raise unless error.cause.is_a?(SQLite3::ConstraintException)
          result=error.cause.message
        end
        raise RollbackProbe
      end
    rescue RollbackProbe
      raise "rollback drift" unless snapshot==prior
    end
    result
  end
  def run
    boot_lab
    @lab.run
    Integrity.baseline!(@db)
    rows=cases
    before=rows.map{|t,name,pattern,*steps|probe(steps)}
    Integrity.install(@db)
    puts "PASS clean existing data preflight"
    attempts=rows.each_with_index.map do |(table,name,pattern,*steps),i|
      result=probe(steps)
      if ["duplicate NULL lot","duplicate NULL slice"].include?(name)
        raise "#{name}: #{result}" unless before[i]=="ACCEPT" && result.include?("UNIQUE")
      else
        raise "unexpected change: #{name}" unless result==before[i]
      end
      [i+1,table,name,before[i],result]
    end
    output=Dir.mktmpdir("prj001-p03-")
    report=File.join(output,'checks.csv')
    puts "CSV #{report}"
    CSV.open(report,'w') do |csv|
      csv<<%w[id table test baseline indexes_only]
      attempts.each{|a|csv<<a}
    end
    accepted=attempts.count{|a|a.last=="ACCEPT"}
    raise "comparison mismatch" unless rows.size==38 && before.count("ACCEPT")==27 && accepted==25
    puts "PASS #{rows.size} probes: baseline allowed 27, indexed allowed #{accepted}. All snapshots restored."
    boot_lab
    Integrity.check!(@db)
    @lab.run
    raise "integrity" unless @db.select_rows("pragma foreign_key_check").empty? && @db.select_value("pragma integrity_check")=="ok"
    raise "results" unless [@lab.tables.size,@lab.tables.values.sum,StockLedger.count,WorkEvent.count,VAvailability.first.raw_available]==[28,78,14,11,10]
    [4,10,11,13,15,16,19,20].each do |n|
      snapshot_before=snapshot
      raise "replay #{n}" unless @lab.results[n]==@lab.execute_step(n) && snapshot==snapshot_before
    end
    puts "PASS indexed EX-007 20 steps / 28 tables / 78 rows / 14 legs / 11 events / available 10. Replayed 8 commands."
    boot_lab
    Integrity.baseline!(@db)
    2.times{|i|@db.execute("insert into stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status) values(#{500+i},1,1,1,2,null,'AVAILABLE')")}
    begin
      Integrity.install(@db)
      raise 'unexpected acceptance'
    rescue RuntimeError => error
      raise unless error.message.include?('DUP_SLICE')
    end
    raise "partial install" unless @db.select_value("select count(*) from sqlite_master where name like 'p03_%'")==0
    puts 'PASS dirty data rejected without partial DDL'
  end
end
Checks.new.run
