# SQLite experiment only. No runtime switch to skip cumulative checks.
require_relative "../../prj001/test/full_setup"

class ShipmentAudit
  include FullSetup
  include BusinessEngine

  def setup
    boot_lab
    @lab.run(14)
    @c=StockCommitment.find_by!(commitment_stage:"PICKED").id
    @s=StockCommitment.find(@c).slice_id
    @opening=balances
    raise unless @opening==[50,50] && totals==@opening
    WorkEvent.update_all(effective_date:"2026-12-14")
    @lab.execute_step(15)
    @e=WorkEvent.find_by!(event_type:"SHIP").id
    @prior=WorkEvent.find_by!(event_type:"PICK").id
    @day_sql=<<~SQL
      SELECT COALESCE(SUM(CASE WHEN l.slice_id=#{@s} THEN l.on_hand_delta ELSE 0 END),0),
             COALESCE(SUM(CASE WHEN l.commitment_id=#{@c} THEN l.commitment_delta ELSE 0 END),0)
      FROM work_event e CROSS JOIN stock_ledger l ON l.event_id=e.event_id
      WHERE e.effective_date='2026-12-15'
    SQL
  end

  def balances
    [StockSlice.find(@s).on_hand_qty,StockCommitment.find(@c).open_qty]
  end

  def totals
    [StockLedger.where(slice_id:@s).sum(:on_hand_delta),
     VStockCommitmentTxn.where(commitment_id:@c).sum(:qty_delta)]
  end

  def old_leg
    StockLedger.where(event_id:@e).pluck(:slice_id,:commitment_id,:on_hand_delta)==[[@s,@c,-30]] &&
      VStockCommitmentTxn.where(event_id:@e).pluck(:commitment_id,:qty_delta)==[[@c,-30]]
  end

  def new_leg
    StockLedger.where(event_id:@e).pluck(:leg_no,:slice_id,:commitment_id,:on_hand_delta,:commitment_delta)==[[1,@s,@c,-30,-30]]
  end

  def matches_delta?(before,after)
    after==before.map{|n| n-30}
  end

  def original
    after=balances
    old_leg && matches_delta?(@opening,after) && totals==after
  end

  def retained
    after=balances
    new_leg && matches_delta?(@opening,after) && totals==after
  end

  def delta
    new_leg && matches_delta?(@opening,balances)
  end

  def daily
    changes=@db.select_rows(@day_sql).first
    @opening.zip(changes).map{|a,b| a+b}==balances
  end

  def full
    totals==balances
  end

  def probe(label,expected,sql)
    @db.transaction do
      sql.split(";").each{|statement| @db.execute(statement) unless statement.strip.empty?}
      actual=%i[original retained delta daily full].map{|m| send(m) ? "O" : "X"}.join
      raise "#{label} #{actual}" unless actual==expected
      puts "#{label} #{actual}"
      raise ActiveRecord::Rollback
    end
    raise unless retained && daily
  end

  def faults
    probe("wrong_hand","XXXXX","UPDATE stock_ledger SET on_hand_delta=-29 WHERE event_id=#{@e}")
    probe("wrong_claim","XXXXX","UPDATE stock_ledger SET commitment_delta=-29 WHERE event_id=#{@e}")
    probe("missing","XXXXX","DELETE FROM stock_ledger WHERE event_id=#{@e}")
    probe("bad_balance","XXXXX","UPDATE stock_slice SET on_hand_qty=21 WHERE slice_id=#{@s}")
    probe("old_hand","XXOOX","UPDATE stock_ledger SET on_hand_delta=49 WHERE event_id=#{@prior} AND slice_id=#{@s}")
    probe("old_claim","XXOOX","UPDATE stock_ledger SET commitment_delta=49 WHERE event_id=#{@prior} AND commitment_id=#{@c}")
    probe("wrong_leg","OXXOO","UPDATE stock_ledger SET leg_no=2 WHERE event_id=#{@e}")
    probe("offset","XXXOO",<<~SQL)
      INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta)
      VALUES (#{@e},2,#{@s},1),(#{@e},3,#{@s},-1);
    SQL
    probe("wrong_day","OOOXO","UPDATE work_event SET effective_date='2026-12-14' WHERE event_id=#{@e}")
  end

  # Synthetic paired history, not business transactions. Negative IDs isolate it.
  def grow(start,n)
    @db.raw_connection.execute_batch(<<~SQL)
      WITH RECURSIVE seq(i) AS (SELECT #{start} UNION ALL SELECT i+1 FROM seq WHERE i<#{n})
      INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date)
      SELECT -i,(SELECT MIN(command_id) FROM command_receipt),'bench'||i,'lab','LAB','2026-12-14' FROM seq;
      INSERT INTO stock_ledger(event_id,leg_no,slice_id,commitment_id,on_hand_delta,commitment_delta,commitment_recorded_at)
      SELECT event_id,1,#{@s},#{@c},1+2*(event_id%2),1+2*(event_id%2),CURRENT_TIMESTAMP
      FROM work_event WHERE event_id BETWEEN -#{n} AND -#{start};
    SQL
    raise unless StockLedger.where("event_id<0").count==n && @db.select_rows("PRAGMA foreign_key_check").empty?
  end

  def time_group(methods,reps)
    samples=methods.to_h{|m| [m,[]]}
    methods.each{|m| raise unless send(m)}
    reps.times do |i|
      methods.rotate(i).each do |m|
        t=Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise m.to_s unless send(m)
        samples[m] << (Process.clock_gettime(Process::CLOCK_MONOTONIC)-t)*1000
      end
    end
    puts samples.map{|m,a| "%s=%.4f" % [m,a.sort[reps/2]]}.join(" ")
  end

  def run
    setup
    puts "Ruby #{RUBY_VERSION}, AR #{ActiveRecord::VERSION::STRING}, SQLite #{@db.select_value('select sqlite_version()')}"
    ActiveRecord::Base.uncached do
      faults
      [@day_sql,"SELECT SUM(on_hand_delta) FROM stock_ledger WHERE slice_id=#{@s}",
        "SELECT SUM(qty_delta) FROM v_stock_commitment_txn WHERE commitment_id=#{@c}",
        "SELECT * FROM stock_ledger WHERE event_id=#{@e}"].each do |q|
        puts @db.select_rows("EXPLAIN QUERY PLAN "+q).map(&:last)
      end
      start=1
      [1000,100_000,1_000_000].each do |n|
        grow(start,n)
        start=n+1
        puts "history=#{n} median ms"
        time_group(%i[old_leg new_leg],101)
        time_group(%i[original retained delta daily full],11)
      end
    end
  end
end

audit=ShipmentAudit.new
audit.run
# Move the same net-zero history into the audited day, keeping opening balances.
ActiveRecord::Base.uncached do
  BusinessEngine::WorkEvent.where("event_id<0").update_all(effective_date:"2026-12-15")
  puts "same day: 1,000,001 legs"
  audit.time_group(%i[daily],11)
end
