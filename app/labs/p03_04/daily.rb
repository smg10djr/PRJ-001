# SQLite experiment only. Lab tables live in the in-memory lab DB, not in db/*.sql.
# Daily set reconciliation: verified closing balance + business-day deltas = current.
# It registers discrepancies (POL-09 step 1) and never updates stock tables.
# Review-001 (R1~R6) changes: row-level day digest, baseline digest and counts,
# close guards in one transaction, idempotent run registration, closed-day re-verification.
require "digest"

module DailyReconcile
  class CloseRejected < StandardError; end
  class RunConflict < StandardError; end

  LAB_DDL=<<~SQL
    CREATE TABLE IF NOT EXISTS lab_close (
      business_day date PRIMARY KEY, taken_at datetime NOT NULL,
      slice_keys integer NOT NULL, commit_keys integer NOT NULL,
      day_digest text NOT NULL, base_digest text NOT NULL);
    CREATE TABLE IF NOT EXISTS lab_close_slice (
      business_day date NOT NULL, slice_id integer NOT NULL, on_hand_qty numeric NOT NULL,
      PRIMARY KEY (business_day,slice_id));
    CREATE TABLE IF NOT EXISTS lab_close_commit (
      business_day date NOT NULL, commitment_id integer NOT NULL, open_qty numeric NOT NULL,
      PRIMARY KEY (business_day,commitment_id));
    CREATE TABLE IF NOT EXISTS lab_recon_run (
      run_id integer PRIMARY KEY, run_key text NOT NULL UNIQUE, business_day date NOT NULL,
      prev_day date NOT NULL, scope text NOT NULL, status text NOT NULL,
      finding_count integer NOT NULL, result_digest text NOT NULL, found_at datetime NOT NULL);
    CREATE TABLE IF NOT EXISTS lab_discrepancy (
      discrepancy_id integer PRIMARY KEY, run_id integer NOT NULL REFERENCES lab_recon_run(run_id),
      found_at datetime NOT NULL, business_day date NOT NULL,
      key_type text NOT NULL, key_id integer NOT NULL, opening numeric, day_delta numeric NOT NULL,
      expected numeric, actual numeric, cause text NOT NULL,
      status text NOT NULL DEFAULT 'OPEN', approved_by text, corrected_event_id integer,
      UNIQUE (run_id,key_type,key_id));
  SQL

  KINDS={
    "SLICE"=>{base:"lab_close_slice",id:"slice_id",qty:"on_hand_qty",cur:"stock_slice",delta:"on_hand_delta"},
    "COMMIT"=>{base:"lab_close_commit",id:"commitment_id",qty:"open_qty",cur:"stock_commitment",delta:"commitment_delta"}
  }.freeze

  def q(v) = @db.quote(v)

  def install_lab_tables
    @db.raw_connection.execute_batch(LAB_DDL)
  end

  def sha(rows)
    d=Digest::SHA256.new
    rows.each{|r| d << r.join("|") << "\n"}
    d.hexdigest
  end

  # R1: every row of the day, not only totals. Moving a leg between keys changes it.
  # Events without legs (HOLD) count too, and so does moving an event into or out of the day.
  def day_digest(day)
    sha(@db.select_rows(<<~SQL))
      SELECT e.event_id,e.event_type,COALESCE(printf('%.3f',e.hold_qty_delta),''),
             COALESCE(l.leg_no,''),COALESCE(l.slice_id,''),COALESCE(l.commitment_id,''),
             COALESCE(printf('%.3f',l.on_hand_delta),''),COALESCE(printf('%.3f',l.commitment_delta),'')
      FROM work_event e LEFT JOIN stock_ledger l ON l.event_id=e.event_id
      WHERE e.effective_date=#{q(day)} ORDER BY e.event_id,l.leg_no
    SQL
  end
  alias day_fingerprint day_digest

  # R6: the stored opening set itself, so a deleted, added or replaced key is visible.
  def base_digest(day)
    sha(KINDS.flat_map do |kind,k|
      @db.select_rows("SELECT '#{kind}',#{k[:id]},printf('%.3f',#{k[:qty]}) FROM #{k[:base]} WHERE business_day=#{q(day)} ORDER BY #{k[:id]}")
    end)
  end

  def cumulative_errors
    KINDS.values.sum do |k|
      @db.select_value(<<~SQL).to_i
        SELECT COUNT(*) FROM #{k[:cur]} c
        LEFT JOIN (SELECT #{k[:id]} id,SUM(#{k[:delta]}) t FROM stock_ledger WHERE #{k[:id]} IS NOT NULL GROUP BY #{k[:id]}) h
          ON h.id=c.#{k[:id]}
        WHERE ROUND(c.#{k[:qty]}-COALESCE(h.t,0),3)<>0
      SQL
    end
  end

  # R2: one transaction. Refuses a second close, and any close once a later day has activity,
  # because current balances would then include the next day's postings.
  def close_day(day,taken_at)
    @db.transaction(requires_new:true) do
      raise CloseRejected,"CLOSE_EXISTS" if @db.select_value("SELECT COUNT(*) FROM lab_close WHERE business_day=#{q(day)}").to_i>0
      raise CloseRejected,"LATER_ACTIVITY" if @db.select_value("SELECT COUNT(*) FROM work_event WHERE effective_date>#{q(day)}").to_i>0
      bad=cumulative_errors
      raise CloseRejected,"CUMULATIVE #{bad}" unless bad.zero?
      @db.execute("INSERT INTO lab_close_slice SELECT #{q(day)},slice_id,on_hand_qty FROM stock_slice")
      @db.execute("INSERT INTO lab_close_commit SELECT #{q(day)},commitment_id,open_qty FROM stock_commitment")
      @db.execute(<<~SQL)
        INSERT INTO lab_close VALUES (#{q(day)},#{q(taken_at)},
          (SELECT COUNT(*) FROM stock_slice),(SELECT COUNT(*) FROM stock_commitment),
          #{q(day_digest(day))},#{q(base_digest(day))})
      SQL
    end
  end

  # One pass over the day's ledger, grouped per key. Returns suspicious rows only.
  # scope: :full checks every current/baseline key, :changed only keys with day legs.
  def candidates(kind,day,prev,scope: :full,round: true)
    k=KINDS.fetch(kind)
    keys=if scope==:full
      "SELECT #{k[:id]} AS key FROM #{k[:cur]} UNION SELECT #{k[:id]} FROM #{k[:base]} WHERE business_day=#{q(prev)} UNION SELECT key FROM day"
    else
      "SELECT key FROM day"
    end
    diff=round ? "ROUND(b.#{k[:qty]}+COALESCE(day.d,0)-c.#{k[:qty]},3)<>0" : "b.#{k[:qty]}+COALESCE(day.d,0)<>c.#{k[:qty]}"
    @db.select_rows(<<~SQL)
      WITH day AS (
        SELECT l.#{k[:id]} AS key,SUM(l.#{k[:delta]}) AS d
        FROM work_event e JOIN stock_ledger l ON l.event_id=e.event_id
        WHERE e.effective_date=#{q(day)} AND l.#{k[:id]} IS NOT NULL AND l.#{k[:delta]}<>0
        GROUP BY l.#{k[:id]}),
      keys AS (#{keys})
      SELECT keys.key,b.#{k[:qty]},COALESCE(day.d,0),c.#{k[:qty]}
      FROM keys
      LEFT JOIN #{k[:base]} b ON b.business_day=#{q(prev)} AND b.#{k[:id]}=keys.key
      LEFT JOIN day ON day.key=keys.key
      LEFT JOIN #{k[:cur]} c ON c.#{k[:id]}=keys.key
      WHERE b.#{k[:id]} IS NULL OR c.#{k[:id]} IS NULL OR #{diff}
      ORDER BY keys.key
    SQL
  end

  # Keys absent from the stored baseline that have ledger rows on or before the closed day.
  # One set query, run only when the baseline is incomplete.
  def history_keys(kind,prev)
    k=KINDS.fetch(kind)
    @db.select_values(<<~SQL).map(&:to_i)
      SELECT DISTINCT l.#{k[:id]} FROM stock_ledger l JOIN work_event e ON e.event_id=l.event_id
      WHERE e.effective_date<=#{q(prev)} AND l.#{k[:id]} IS NOT NULL AND l.#{k[:delta]}<>0
        AND NOT EXISTS (SELECT 1 FROM #{k[:base]} b WHERE b.business_day=#{q(prev)} AND b.#{k[:id]}=l.#{k[:id]})
    SQL
  end

  def late_keys(kind,prev,taken_at)
    k=KINDS.fetch(kind)
    @db.select_values(<<~SQL).map(&:to_i)
      SELECT DISTINCT l.#{k[:id]} FROM work_event e JOIN stock_ledger l ON l.event_id=e.event_id
      WHERE e.effective_date<=#{q(prev)} AND e.posted_at>#{q(taken_at)} AND l.#{k[:id]} IS NOT NULL
    SQL
  end

  # Returns {status:, findings:[[kind,key,cause,opening,delta,expected,actual]]}.
  # status, most severe first: CLOSE_MISSING, BASELINE_INCOMPLETE (stored opening set changed),
  # BASELINE_STALE (closed day ledger changed), MISMATCH, OK.
  # Covers only the previous closed day; older closed days need stale_days.
  def reconcile(day,prev,scope: :full,round: true)
    @db.transaction(requires_new:true) do # one read point for header, baseline and ledger
      close=@db.select_rows("SELECT taken_at,slice_keys,commit_keys,day_digest,base_digest FROM lab_close WHERE business_day=#{q(prev)}").first
      next {status:"CLOSE_MISSING",findings:[]} unless close
      taken_at,slice_keys,commit_keys,dd,bd=close
      counts=KINDS.values.map{|k| @db.select_value("SELECT COUNT(*) FROM #{k[:base]} WHERE business_day=#{q(prev)}").to_i}
      complete=counts==[slice_keys.to_i,commit_keys.to_i] && base_digest(prev)==bd
      stale=day_digest(prev)!=dd
      findings=[]
      KINDS.each_key do |kind|
        hist=nil
        late=nil # diagnosis only; scanned lazily because it reads every closed day
        candidates(kind,day,prev,scope:scope,round:round).each do |key,opening,delta,actual|
          key=key.to_i
          cause=if actual.nil? then "CURRENT_MISSING"
          elsif opening.nil?
            # With a verified complete baseline, a key without an opening row was created after close.
            new_ok=(delta.to_r-actual.to_r).round(3).zero?
            next if complete && new_ok
            if complete then "MISMATCH"
            # Incomplete baseline: earlier history proves a lost row; without history the key
            # cannot be told apart from a new one (R6), so it stays unverified, never OK.
            elsif (hist||=history_keys(kind,prev)).include?(key) || !new_ok then "BASELINE_MISSING"
            else "UNVERIFIED"
            end
          elsif (late||=late_keys(kind,prev,taken_at)).include?(key) then "LATE_POSTING"
          else "MISMATCH"
          end
          expected=opening.nil? ? nil : (opening.to_r+delta.to_r).round(3)
          findings << [kind,key,cause,opening,delta,expected,actual]
        end
      end
      status=if !complete then "BASELINE_INCOMPLETE" elsif stale then "BASELINE_STALE"
        elsif findings.empty? then "OK" else "MISMATCH" end
      {status:status,findings:findings}
    end
  end

  # R5: re-verify every closed day up to `upto` and return the days whose ledger changed.
  # It reads the whole closed history, so it is a periodic audit, not part of the daily run.
  def stale_days(upto)
    @db.select_rows("SELECT business_day,day_digest FROM lab_close WHERE business_day<=#{q(upto)} ORDER BY business_day")
      .reject{|day,dd| day_digest(day)==dd}.map(&:first)
  end

  def result_digest(day,prev,scope,result)
    sha([[day,prev,scope,result[:status]]]+result[:findings].map{|f| f.map{|v| v.is_a?(Numeric) ? "%.3f" % v : v.to_s}})
  end

  # POL-09 step 1, register only. R3: the same run_key with the same result returns the first run,
  # a different result under the same key is a conflict. R4: every status is recorded,
  # runs without findings included. The run and its findings commit together.
  def register(day,prev,result,found_at,run_key:,scope: :full)
    rd=result_digest(day,prev,scope.to_s,result)
    @db.transaction(requires_new:true) do
      old=@db.select_rows("SELECT run_id,result_digest FROM lab_recon_run WHERE run_key=#{q(run_key)}").first
      if old
        raise RunConflict,run_key unless old[1]==rd
        next old[0].to_i
      end
      @db.execute(<<~SQL)
        INSERT INTO lab_recon_run(run_key,business_day,prev_day,scope,status,finding_count,result_digest,found_at)
        VALUES (#{q(run_key)},#{q(day)},#{q(prev)},#{q(scope.to_s)},#{q(result[:status])},#{result[:findings].size},#{q(rd)},#{q(found_at)})
      SQL
      run=@db.select_value("SELECT last_insert_rowid()").to_i
      result[:findings].each do |kind,key,cause,opening,delta,expected,actual|
        @db.execute(<<~SQL)
          INSERT INTO lab_discrepancy(run_id,found_at,business_day,key_type,key_id,opening,day_delta,expected,actual,cause)
          VALUES (#{run},#{q(found_at)},#{q(day)},#{q(kind)},#{key},#{q(opening)},#{q(delta)},#{q(expected&.to_f)},#{q(actual)},#{q(cause)})
        SQL
      end
      run
    end
  end

  # Content hash of the stock tables, to prove reconciliation leaves them unchanged.
  def stock_digest
    %w[stock_slice stock_commitment stock_ledger work_event stock_hold stock_avail_ctrl].map do |t|
      @db.select_rows("SELECT * FROM #{t} ORDER BY 1,2").hash
    end
  end
end
