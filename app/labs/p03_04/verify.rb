# SQLite experiment only. Run from app/prj001: ruby ../labs/p03_04/verify.rb
# Faults are injected with direct SQL inside a rolled-back transaction; they model defects,
# not business actions. LAB events are synthetic and isolated by negative IDs.
require_relative "../../prj001/test/full_setup"
require_relative "daily"

class DailyAudit
  include FullSetup
  include BusinessEngine
  include DailyReconcile
  D1="2026-12-14"
  D2="2026-12-15"
  CLOSED_AT="2026-12-14 23:59:59"

  def lab_event(id,day,posted,legs)
    cmd=@db.select_value("SELECT MIN(command_id) FROM command_receipt")
    @db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) VALUES (#{id},#{cmd},'lab#{id}','lab','LAB',#{q(day)},#{q(posted)})")
    legs.each_with_index do |(slice,delta),i|
      @db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{id},#{i+1},#{slice},#{delta})")
      @db.execute("UPDATE stock_slice SET on_hand_qty=on_hand_qty+(#{delta}) WHERE slice_id=#{slice}")
    end
  end

  # ---------- EX-007 over two business days ----------
  def setup_ex007
    boot_lab
    install_lab_tables
    @lab.run(14)
    WorkEvent.update_all(effective_date:D1,posted_at:"2026-12-14 18:00:00")
    BePeriod.create!(business_day:D1,status:"CLOSED")
    close_day(D1,CLOSED_AT,initial:true)
    @lab.define_singleton_method(:issue) do |code,input|
      BusinessEngine::Executor.call(code,input,business_day:DailyAudit::D2,
        authorize: ->(_,s){s[:warehouse_id]==1 && s[:owner_id]==1 && s.fetch(:product_id,1)==1})
    end
    @lab.run(19)
    @lab.results[20]=@lab.execute_step(20)
    @lab.compare_step(20)
    r=@lab.results
    @ev=r.select{|_,v| v.is_a?(Hash) && v["event_id"]}.transform_values{|v| v["event_id"].to_i}
    @names={"SLICE"=>{1=>"S1",2=>"S2",3=>"S3"},
      "COMMIT"=>{r[10]["commitment_id"].to_i=>"C0",r[11]["commitment_id"].to_i=>"C1",r[13]["commitment_id"].to_i=>"C2"}}
    @c2=r[13]["commitment_id"].to_i
    raise "D2 events" unless WorkEvent.where(effective_date:D2).count==5
  end

  def label(result)
    [result[:status],result[:findings].map{|k,key,cause| "#{@names.dig(k,key)||key}:#{cause}"}]
  end

  def probe(name,want,sql=nil,scope: :full,&block)
    @db.transaction do
      @db.raw_connection.execute_batch(sql) if sql
      instance_eval(&block) if block
      got=label(reconcile(D2,D1,scope:scope))
      raise "#{name}: #{got.inspect} != #{want.inspect}" unless got==want
      puts "%-22s %-15s %s" % [name,got[0],got[1].join(" ")]
      raise ActiveRecord::Rollback
    end
  end

  def ex007_cases
    base=stock_digest
    probe("normal",["OK",[]])
    probe("baseline_missing",["BASELINE_STALE",["S2:BASELINE_MISSING"]],"DELETE FROM lab_close_slice WHERE slice_id=2")
    probe("baseline_missing_zero",["BASELINE_STALE",["S1:BASELINE_MISSING"]],"DELETE FROM lab_close_slice WHERE slice_id=1")
    probe("commit_baseline_missing",["BASELINE_STALE",["C2:BASELINE_MISSING"]],"DELETE FROM lab_close_commit WHERE commitment_id=#{@c2}")
    probe("close_missing",["CLOSE_MISSING",[]],"DELETE FROM lab_close")
    probe("late_posting",["BASELINE_STALE",["S2:LATE_POSTING"]]){ lab_event(-1,D1,"2026-12-15 10:00:00",[[2,1]]) }
    probe("wrong_day",["BASELINE_STALE",["S3:LATE_POSTING","C2:LATE_POSTING"]],
      "UPDATE work_event SET effective_date='#{D1}' WHERE event_id=#{@ev[15]}")
    probe("past_edit",["BASELINE_STALE",[]],
      "UPDATE stock_ledger SET on_hand_delta=on_hand_delta+1 WHERE event_id=#{@ev[7]} AND slice_id=2")
    probe("correction_in_open_day",["OK",[]]){ lab_event(-2,D2,"2026-12-15 11:00:00",[[2,-1]]) }
    probe("current_tamper",["MISMATCH",["S2:MISMATCH"]],"UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=2")
    probe("commit_tamper",["MISMATCH",["C2:MISMATCH"]],"UPDATE stock_commitment SET open_qty=open_qty+1 WHERE commitment_id=#{@c2}")
    probe("ledger_missing",["MISMATCH",["S3:MISMATCH","C2:MISMATCH"]],"DELETE FROM stock_ledger WHERE event_id=#{@ev[19]}")
    probe("untouched_tamper_full",["MISMATCH",["S1:MISMATCH"]],"UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=1")
    probe("untouched_tamper_chg",["OK",[]],"UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=1",scope: :changed)
    probe("offset_legs",["OK",[]],
      "INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (#{@ev[15]},2,3,1),(#{@ev[15]},3,3,-1)")
    raise "probes changed stock tables" unless stock_digest==base
  end

  # ---------- Many slices in one pass ----------
  def setup_scale(n,hist)
    raise "hist must be odd: opening leg plus +1/-1 pairs" unless hist.odd?
    boot_lab
    install_lab_tables
    @db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES (1,'LAB','lab','lab')")
    zero=n/10
    @db.raw_connection.execute_batch(<<~SQL)
      WITH RECURSIVE s(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM s WHERE i<#{n})
      INSERT INTO location(location_id,warehouse_id,location_type) SELECT 100+i,1,'STORAGE' FROM s;
      INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty)
        SELECT 1000+location_id-100,1,1,1,location_id,1,'AVAILABLE',CASE WHEN location_id-100<=#{zero} THEN 0 ELSE 100+(location_id-100)%50 END
        FROM location WHERE location_id>100;
      -- History over D1-9..D1: opening leg then net-zero +1/-1 pairs. Zero keys have no history.
      INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at)
        SELECT -slice_id,1,'h'||slice_id,'lab','LAB',date('#{D1}','-'||(slice_id%10)||' day'),'2026-12-14 12:00:00' FROM stock_slice WHERE on_hand_qty>0;
      WITH RECURSIVE g(j) AS (SELECT 1 UNION ALL SELECT j+1 FROM g WHERE j<#{hist})
      INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta)
        SELECT -s.slice_id,g.j,s.slice_id,CASE WHEN g.j=1 THEN s.on_hand_qty WHEN g.j%2=0 THEN 1 ELSE -1 END
        FROM stock_slice s CROSS JOIN g WHERE s.on_hand_qty>0;
    SQL
    BePeriod.create!(business_day:D1,status:"CLOSED")
    close_day(D1,CLOSED_AT,initial:true)
    newk=n/20
    @db.raw_connection.execute_batch(<<~SQL)
      -- D2: receipt and issue on every non-zero key.
      INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at)
        SELECT -10000000-slice_id,1,'d'||slice_id,'lab','LAB','#{D2}','2026-12-15 12:00:00' FROM stock_slice WHERE on_hand_qty>0;
      INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta)
        SELECT -10000000-slice_id,1,slice_id,1+slice_id%7 FROM stock_slice WHERE on_hand_qty>0
        UNION ALL SELECT -10000000-slice_id,2,slice_id,-(1+slice_id%5) FROM stock_slice WHERE on_hand_qty>0;
      UPDATE stock_slice SET on_hand_qty=on_hand_qty+(1+slice_id%7)-(1+slice_id%5) WHERE on_hand_qty>0;
      -- D2 new keys: no baseline and no earlier history.
      WITH RECURSIVE s(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM s WHERE i<#{newk})
      INSERT INTO location(location_id,warehouse_id,location_type) SELECT 100+#{n}+i,1,'STORAGE' FROM s;
      INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty)
        SELECT 1000+location_id-100,1,1,1,location_id,1,'AVAILABLE',5 FROM location WHERE location_id>100+#{n};
      INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at)
        SELECT -20000000-slice_id,1,'n'||slice_id,'lab','LAB','#{D2}','2026-12-15 13:00:00' FROM stock_slice WHERE slice_id>1000+#{n};
      INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta)
        SELECT -20000000-slice_id,1,slice_id,5 FROM stock_slice WHERE slice_id>1000+#{n};
    SQL
    @n=n
    @newk=newk
  end

  def per_key_loop
    stmt=@db.raw_connection.prepare(<<~SQL)
      SELECT ROUND(COALESCE(b.on_hand_qty,0)+COALESCE((SELECT SUM(l.on_hand_delta) FROM stock_ledger l
          JOIN work_event e ON e.event_id=l.event_id WHERE l.slice_id=s.slice_id AND e.effective_date=?),0)-s.on_hand_qty,3)
      FROM stock_slice s LEFT JOIN lab_close_slice b ON b.business_day=? AND b.slice_id=s.slice_id WHERE s.slice_id=?
    SQL
    bad=0
    @db.select_values("SELECT slice_id FROM stock_slice").each do |id|
      v=stmt.execute(D2,D1,id).to_a.first.values.first # AR uses hash rows
      bad+=1 unless v.zero?
    end
    stmt.close
    bad
  end

  def cumulative_set
    @db.select_value(<<~SQL).to_i
      SELECT COUNT(*) FROM stock_slice s
      LEFT JOIN (SELECT slice_id,SUM(on_hand_delta) t FROM stock_ledger WHERE slice_id IS NOT NULL GROUP BY slice_id) h ON h.slice_id=s.slice_id
      WHERE ROUND(s.on_hand_qty-COALESCE(h.t,0),3)<>0
    SQL
  end

  def median_ms(reps)
    t=reps.times.map do
      a=Process.clock_gettime(Process::CLOCK_MONOTONIC)
      yield
      (Process.clock_gettime(Process::CLOCK_MONOTONIC)-a)*1000
    end
    t.sort[reps/2]
  end

  def scale_isolation
    @db.transaction do
      k=->(i){1000+i}
      a,b,c,ex=k[@n],k[@n-1],k[@n-2],k[@n-3]
      fr=k[@n-4]
      @db.raw_connection.execute_batch(<<~SQL)
        UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=#{a};
        DELETE FROM lab_close_slice WHERE slice_id=#{b};
        -- EX8-09: opening 100, receipt 50, issue 30, current 115.
        UPDATE lab_close_slice SET on_hand_qty=100 WHERE slice_id=#{ex};
        DELETE FROM stock_ledger WHERE slice_id=#{ex} AND event_id<-10000000;
        INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (-10000000-#{ex},1,#{ex},50),(-10000000-#{ex},2,#{ex},-30);
        UPDATE stock_slice SET on_hand_qty=115 WHERE slice_id=#{ex};
        -- Fraction: opening 0.1, receipt 0.2, current 0.3.
        UPDATE lab_close_slice SET on_hand_qty=0.1 WHERE slice_id=#{fr};
        DELETE FROM stock_ledger WHERE slice_id=#{fr} AND event_id<-10000000;
        INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) VALUES (-10000000-#{fr},1,#{fr},0.2);
        UPDATE stock_slice SET on_hand_qty=0.3 WHERE slice_id=#{fr};
      SQL
      lab_event(-30000000,D1,"2026-12-15 09:00:00",[[c,2]])
      before=stock_digest
      res=reconcile(D2,D1)
      got=res[:findings].map{|_,key,cause| [key,cause]}
      want=[[ex,"MISMATCH"],[c,"LATE_POSTING"],[b,"BASELINE_MISSING"],[a,"MISMATCH"]]
      raise "isolation #{got.inspect}" unless res[:status]=="BASELINE_STALE" && got==want
      raw=candidates("SLICE",D2,D1,round:false).map(&:first).map(&:to_i)
      raise "fraction without rounding #{raw.inspect}" unless raw.include?(fr)
      register(D2,res,"2026-12-16 09:00:00",request_key:"EX8-09")
      row=@db.select_rows("SELECT opening,day_delta,expected,actual,cause,status,approved_by FROM lab_discrepancy WHERE key_id=#{ex}").first
      raise "EX8-09 #{row.inspect}" unless row.map{|v| v.is_a?(Float) ? v.round(3) : v}==[100,20,120.0,115,"MISMATCH","OPEN",nil]
      raise "register changed stock" unless stock_digest==before
      keys=@db.select_value("SELECT COUNT(*) FROM stock_slice")
      puts "isolation keys=#{keys} findings=#{got.size} registered=#{@db.select_value('SELECT COUNT(*) FROM lab_discrepancy')} EX8-09 expected=120 actual=115 diff=+5 fraction(raw compare)=false alarm"
      raise ActiveRecord::Rollback
    end
  end

  def scale(n,hist,reps)
    setup_scale(n,hist)
    legs=@db.select_value("SELECT COUNT(*) FROM stock_ledger")
    day=@db.select_value("SELECT COUNT(*) FROM stock_ledger l JOIN work_event e ON e.event_id=l.event_id WHERE e.effective_date='#{D2}'")
    raise "clean scale" unless reconcile(D2,D1)[:status]=="OK" && per_key_loop.zero? && cumulative_set.zero?
    scale_isolation if n==10_000 && hist==11
    t=[median_ms(reps){candidates("SLICE",D2,D1)},median_ms(reps){candidates("SLICE",D2,D1,scope: :changed)},
       median_ms(reps){signatures(D1,only_day:true)},median_ms(reps){reconcile(D2,D1)},
       median_ms(reps){per_key_loop},median_ms(reps){cumulative_set}]
    puts "| %s | %s | %s | %s | %.1f | %.1f | %.1f | %.1f | %.1f | %.1f |" % [n+@newk,hist,legs,day,*t]
  end

  def run
    ActiveRecord::Base.uncached do
      setup_ex007
      puts "Ruby #{RUBY_VERSION}, AR #{ActiveRecord::VERSION::STRING}, SQLite #{@db.select_value('select sqlite_version()')}"
      puts "EX-007 D1=STEP 01~14, D2=STEP 15~20"
      ex007_cases
      puts @db.select_rows("EXPLAIN QUERY PLAN "+<<~SQL).map(&:last)
        SELECT l.slice_id,SUM(l.on_hand_delta) FROM work_event e JOIN stock_ledger l ON l.event_id=e.event_id
        WHERE e.effective_date='#{D2}' AND l.slice_id IS NOT NULL GROUP BY l.slice_id
      SQL
      puts "| keys | legs/key | ledger rows | D2 rows | set full | set changed | D1 fingerprint | reconcile total | per-key loop | cumulative |"
      [[1_000,11,5],[10_000,11,5],[100_000,11,3],[10_000,101,5]].each{|n,h,r| scale(n,h,r)}
    end
  end
end

DailyAudit.new.run if $PROGRAM_NAME==__FILE__
