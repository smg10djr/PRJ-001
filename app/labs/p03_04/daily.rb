# SQLite experiment only. Lab tables live in the in-memory lab DB, not in db/*.sql.
# Daily set reconciliation: verified closing balance + business-day deltas = current.
# It registers discrepancies (POL-09 step 1) and never updates stock tables.
module DailyReconcile
  LAB_DDL=<<~SQL
    CREATE TABLE IF NOT EXISTS lab_close (
      business_day date PRIMARY KEY, taken_at datetime NOT NULL,
      slice_keys integer NOT NULL, commit_keys integer NOT NULL,
      event_count integer NOT NULL, leg_count integer NOT NULL,
      hand_sum numeric NOT NULL, commit_sum numeric NOT NULL);
    CREATE TABLE IF NOT EXISTS lab_close_slice (
      business_day date NOT NULL, slice_id integer NOT NULL, on_hand_qty numeric NOT NULL,
      PRIMARY KEY (business_day,slice_id));
    CREATE TABLE IF NOT EXISTS lab_close_commit (
      business_day date NOT NULL, commitment_id integer NOT NULL, open_qty numeric NOT NULL,
      PRIMARY KEY (business_day,commitment_id));
    CREATE TABLE IF NOT EXISTS lab_discrepancy (
      discrepancy_id integer PRIMARY KEY, found_at datetime NOT NULL, business_day date NOT NULL,
      key_type text NOT NULL, key_id integer NOT NULL, opening numeric, day_delta numeric NOT NULL,
      expected numeric, actual numeric, cause text NOT NULL,
      status text NOT NULL DEFAULT 'OPEN', approved_by text, corrected_event_id integer);
  SQL

  # Fingerprint of one business day's ledger. A later change to a closed day alters it.
  def day_fingerprint(day)
    @db.select_rows(<<~SQL).first.map{|v| v.is_a?(Numeric) ? v.round(3) : v}
      SELECT COUNT(DISTINCT e.event_id),COUNT(l.event_id),
             COALESCE(ROUND(SUM(l.on_hand_delta),3),0),COALESCE(ROUND(SUM(l.commitment_delta),3),0)
      FROM work_event e LEFT JOIN stock_ledger l ON l.event_id=e.event_id
      WHERE e.effective_date=#{q(day)}
    SQL
  end

  def q(v) = @db.quote(v)

  def install_lab_tables
    @db.raw_connection.execute_batch(LAB_DDL)
  end

  # Close a day only after the full cumulative check passes once. All keys, zero balances included.
  def close_day(day,taken_at)
    bad=@db.select_value(<<~SQL).to_i
      SELECT COUNT(*) FROM stock_slice s
      LEFT JOIN (SELECT slice_id,SUM(on_hand_delta) t FROM stock_ledger WHERE slice_id IS NOT NULL GROUP BY slice_id) h
        ON h.slice_id=s.slice_id
      WHERE ROUND(s.on_hand_qty-COALESCE(h.t,0),3)<>0
    SQL
    bad+=@db.select_value(<<~SQL).to_i
      SELECT COUNT(*) FROM stock_commitment c
      LEFT JOIN (SELECT commitment_id,SUM(commitment_delta) t FROM stock_ledger WHERE commitment_id IS NOT NULL GROUP BY commitment_id) h
        ON h.commitment_id=c.commitment_id
      WHERE ROUND(c.open_qty-COALESCE(h.t,0),3)<>0
    SQL
    raise "close #{day}: cumulative check failed for #{bad} keys" unless bad.zero?
    @db.execute("INSERT INTO lab_close_slice SELECT #{q(day)},slice_id,on_hand_qty FROM stock_slice")
    @db.execute("INSERT INTO lab_close_commit SELECT #{q(day)},commitment_id,open_qty FROM stock_commitment")
    fp=day_fingerprint(day)
    @db.execute(<<~SQL)
      INSERT INTO lab_close VALUES (#{q(day)},#{q(taken_at)},
        (SELECT COUNT(*) FROM stock_slice),(SELECT COUNT(*) FROM stock_commitment),#{fp.map{|v| q(v)}.join(",")})
    SQL
  end

  KINDS={
    "SLICE"=>{base:"lab_close_slice",id:"slice_id",qty:"on_hand_qty",cur:"stock_slice",delta:"on_hand_delta"},
    "COMMIT"=>{base:"lab_close_commit",id:"commitment_id",qty:"open_qty",cur:"stock_commitment",delta:"commitment_delta"}
  }.freeze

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

  def history_before?(kind,key,prev)
    k=KINDS.fetch(kind)
    @db.select_value(<<~SQL).to_i==1
      SELECT EXISTS(SELECT 1 FROM stock_ledger l JOIN work_event e ON e.event_id=l.event_id
        WHERE l.#{k[:id]}=#{key.to_i} AND l.#{k[:delta]}<>0 AND e.effective_date<=#{q(prev)})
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
  # status: OK, CLOSE_MISSING (no reconciliation possible), BASELINE_STALE (closed day changed), MISMATCH.
  def reconcile(day,prev,scope: :full,round: true)
    close=@db.select_rows("SELECT taken_at,event_count,leg_count,hand_sum,commit_sum FROM lab_close WHERE business_day=#{q(prev)}").first
    return {status:"CLOSE_MISSING",findings:[]} unless close
    taken_at=close.first
    stale=day_fingerprint(prev)!=close.drop(1).map{|v| v.is_a?(Numeric) ? v.round(3) : v}
    findings=[]
    KINDS.each_key do |kind|
      late=nil # diagnosis only; scanned lazily because it reads every closed day
      candidates(kind,day,prev,scope:scope,round:round).each do |key,opening,delta,actual|
        key=key.to_i
        cause=if actual.nil? then "CURRENT_MISSING"
        elsif opening.nil?
          next if !history_before?(kind,key,prev) && (delta.to_r-actual.to_r).round(3).zero?
          history_before?(kind,key,prev) ? "BASELINE_MISSING" : "MISMATCH"
        elsif (late||=late_keys(kind,prev,taken_at)).include?(key) then "LATE_POSTING"
        else "MISMATCH"
        end
        expected=opening.nil? ? nil : (opening.to_r+delta.to_r).round(3)
        findings << [kind,key,cause,opening,delta,expected,actual]
      end
    end
    status=if stale then "BASELINE_STALE" elsif findings.empty? then "OK" else "MISMATCH" end
    {status:status,findings:findings}
  end

  # POL-09 step 1: register only. Analysis, approval and correction stay separate.
  def register(day,result,found_at)
    result[:findings].each do |kind,key,cause,opening,delta,expected,actual|
      @db.execute(<<~SQL)
        INSERT INTO lab_discrepancy(found_at,business_day,key_type,key_id,opening,day_delta,expected,actual,cause)
        VALUES (#{q(found_at)},#{q(day)},#{q(kind)},#{key},#{q(opening)},#{q(delta)},#{q(expected&.to_f)},#{q(actual)},#{q(cause)})
      SQL
    end
  end

  # Content hash of the stock tables, to prove reconciliation leaves them unchanged.
  def stock_digest
    %w[stock_slice stock_commitment stock_ledger work_event stock_hold stock_avail_ctrl].map do |t|
      @db.select_rows("SELECT * FROM #{t} ORDER BY 1,2").hash
    end
  end
end
