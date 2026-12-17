# SQLite experiment only. Run from app/prj001: LANG=C.UTF-8 ruby ../labs/p03_04/review.rb
# Independent replay of Review-001 counterexamples R1~R6 (docs/70-review/chatgpt/PRJ-001-P03-04-Review-001.md).
# The same file also runs against the reviewed version 2ed16ca (old API) and then asserts
# the reviewer's observations; on the current version it asserts the corrected behaviour.
require_relative "verify"

class ReviewAudit < DailyAudit
  D3="2026-12-16"
  NEW=DailyReconcile.method_defined?(:stale_days)

  def check(id,got,want)
    raise "#{id}: #{got.inspect} != #{want.inspect}" unless got==want
    puts "%-3s %s" % [id,got.inspect]
  end

  def rolled_back
    @db.transaction do
      yield
      raise ActiveRecord::Rollback
    end
  end

  def run_status(day,prev) = label(reconcile(day,prev))

  def save(day,prev,res,key)
    NEW ? register(day,prev,res,"2026-12-17 09:00:00",run_key:key) : register(day,res,"2026-12-17 09:00:00")
  end

  def counts = [@db.select_value("SELECT COUNT(*) FROM lab_discrepancy").to_i,
                (NEW ? @db.select_value("SELECT COUNT(*) FROM lab_recon_run").to_i : nil)]

  def step07(delta_s1,delta_s2)
    @db.execute("UPDATE stock_ledger SET on_hand_delta=#{delta_s1} WHERE event_id=#{@ev[7]} AND slice_id=1")
    @db.execute("UPDATE stock_ledger SET on_hand_delta=#{delta_s2} WHERE event_id=#{@ev[7]} AND slice_id=2")
  end

  def r1
    rolled_back do
      step07(-61,61)
      exact=@db.select_rows("SELECT rule_code,entity_id FROM v_invariant_errors").map{|r,i| "#{r}:#{i.to_i}"}
      check("R1",[run_status(D2,D1),exact],[NEW ? ["BASELINE_STALE",[]] : ["OK",[]],["R1_LEDGER:1","R1_LEDGER:2"]])
    end
  end

  def r2
    rolled_back do
      @db.execute("DELETE FROM lab_close_slice"); @db.execute("DELETE FROM lab_close_commit"); @db.execute("DELETE FROM lab_close")
      if NEW
        e=(close_day(D1,"2026-12-16 08:00:00"); nil) rescue $!.message
        check("R2",[e,@db.select_value("SELECT COUNT(*) FROM lab_close_slice").to_i],["LATER_ACTIVITY",0])
      else
        close_day(D1,"2026-12-16 08:00:00")
        base=@db.select_values("SELECT on_hand_qty FROM lab_close_slice ORDER BY slice_id").map(&:to_i)
        check("R2",[base,run_status(D2,D1)],[[0,10,0],["MISMATCH",%w[S2:MISMATCH S3:MISMATCH C1:MISMATCH C2:MISMATCH]]])
      end
    end
    return unless NEW
    rolled_back do
      e=(close_day(D1,"2026-12-16 08:00:00"); nil) rescue $!.message
      check("R2b",e,"CLOSE_EXISTS")
    end
  end

  def r3
    rolled_back do
      @db.execute("UPDATE stock_slice SET on_hand_qty=on_hand_qty+1 WHERE slice_id=2")
      res=reconcile(D2,D1)
      2.times{save(D2,D1,res,"D2-full-1")}
      if NEW
        conflict=begin
          save(D2,D1,{status:"OK",findings:[]},"D2-full-1"); nil
        rescue DailyReconcile::RunConflict then "RUN_CONFLICT"
        end
        check("R3",[counts,conflict],[[1,1],"RUN_CONFLICT"])
      else
        check("R3",counts,[2,nil])
      end
    end
  end

  def r4
    rolled_back do
      @db.execute("UPDATE stock_ledger SET on_hand_delta=on_hand_delta+1 WHERE event_id=#{@ev[7]} AND slice_id=2")
      res=reconcile(D2,D1)
      save(D2,D1,res,"D2-full-2")
      runs=NEW ? @db.select_rows("SELECT status,finding_count FROM lab_recon_run") : nil
      check("R4",[res[:status],res[:findings].size,counts,runs],
        [ "BASELINE_STALE",0,NEW ? [0,1] : [0,nil],NEW ? [["BASELINE_STALE",0]] : nil])
    end
  end

  def r5
    rolled_back do
      close_day(D2,"2026-12-15 23:59:59")
      @db.execute("UPDATE stock_ledger SET on_hand_delta=on_hand_delta+1 WHERE event_id=#{@ev[7]} AND slice_id=2")
      daily=run_status(D3,D2)
      check("R5",[daily,NEW ? stale_days(D2) : nil],[["OK",[]],NEW ? [D1] : nil])
    end
  end

  def r6
    boot_lab
    install_lab_tables
    close_day(D1,CLOSED_AT)
    rolled_back do
      @db.execute("DELETE FROM lab_close_slice WHERE slice_id=1")
      header=@db.select_value("SELECT slice_keys FROM lab_close").to_i
      details=@db.select_value("SELECT COUNT(*) FROM lab_close_slice").to_i
      check("R6",[header,details,run_status(D2,D1)],[3,2,NEW ? ["BASELINE_INCOMPLETE",["S1:UNVERIFIED"]] : ["OK",[]]])
    end
    return unless NEW
    rolled_back do # same count, key replaced
      @db.execute("UPDATE lab_close_slice SET slice_id=4 WHERE slice_id=1")
      check("R6b",run_status(D2,D1),["BASELINE_INCOMPLETE",["S1:UNVERIFIED","4:CURRENT_MISSING"]])
    end
  end

  def run
    ActiveRecord::Base.uncached do
      setup_ex007
      puts "#{NEW ? 'current' : 'reviewed 2ed16ca'} daily.rb, EX-007 D1=STEP 01~14, D2=STEP 15~20"
      base=stock_digest
      r1; r2; r3; r4; r5
      raise "stock tables changed" unless stock_digest==base
      r6
      puts "PASS R1~R6"
    end
  end
end

ReviewAudit.new.run
