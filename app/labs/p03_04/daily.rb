require "digest"
require "json"
require "date"

# SQLite experiment only. Lab tables live in the in-memory lab DB, not in db/*.sql.
# Daily set reconciliation: verified closing balance + business-day deltas = current.
# It registers discrepancies (POL-09 step 1) and never updates stock tables.
module DailyReconcile
  LAB_DDL=<<~SQL
    CREATE TABLE IF NOT EXISTS lab_close (
      business_day date PRIMARY KEY, taken_at datetime NOT NULL,
      slice_keys integer NOT NULL, commit_keys integer NOT NULL,
      history text NOT NULL, details text NOT NULL);
    CREATE TABLE IF NOT EXISTS lab_close_slice (
      business_day date NOT NULL, slice_id integer NOT NULL, on_hand_qty numeric NOT NULL,
      PRIMARY KEY (business_day,slice_id));
    CREATE TABLE IF NOT EXISTS lab_close_commit (
      business_day date NOT NULL, commitment_id integer NOT NULL, open_qty numeric NOT NULL,
      PRIMARY KEY (business_day,commitment_id));
    CREATE TABLE IF NOT EXISTS lab_audit_run (
      request_key text PRIMARY KEY NOT NULL, business_day date NOT NULL, found_at datetime NOT NULL,
      scope text NOT NULL, status text NOT NULL, invalid_from date, reason text NOT NULL,
      finding_count integer NOT NULL, payload_hash text NOT NULL);
    CREATE TABLE IF NOT EXISTS lab_discrepancy (
      request_key text NOT NULL REFERENCES lab_audit_run(request_key),
      discrepancy_id integer PRIMARY KEY, found_at datetime NOT NULL, business_day date NOT NULL,
      key_type text NOT NULL, key_id integer NOT NULL, opening numeric, day_delta numeric NOT NULL,
      expected numeric, actual numeric, cause text NOT NULL,
      status text NOT NULL DEFAULT 'OPEN', approved_by text, corrected_event_id integer);
  SQL

  # Stream canonical rows. Recompute each day's signature, including earlier
  # dates, so a balanced edit or removal of a whole date cannot hide in a SUM.
  def signatures(day,only_day:false)
    hashes={}
    query=<<~SQL
      SELECT e.effective_date,e.event_id,e.event_type,e.command_id,e.posted_at,
             e.original_event_id,e.hold_id,e.hold_qty_delta,l.leg_no,l.slice_id,
             l.commitment_id,l.on_hand_delta,l.commitment_delta,l.reason_code
      FROM work_event e LEFT JOIN stock_ledger l ON l.event_id=e.event_id
      WHERE e.effective_date #{only_day ? "=" : "<="} #{q(day)}
      ORDER BY e.effective_date,e.event_id,l.leg_no
    SQL
    @db.raw_connection.prepare(query) do |stmt|
      stmt.execute! do |row|
        (hashes[row.first] ||= Digest::SHA256.new).update(JSON.generate(row)).update("\n")
      end
    end
    hashes.transform_values(&:hexdigest)
  end

  def detail_signature(day)
    digest=Digest::SHA256.new
    counts=KINDS.map do |name,k|
      digest.update(name)
      n=0
      sql="SELECT #{k[:id]},#{k[:qty]} FROM #{k[:base]} WHERE business_day=#{q(day)} ORDER BY #{k[:id]}"
      @db.raw_connection.prepare(sql) do |stmt|
        stmt.execute!{|row| digest.update(JSON.generate(row)).update("\n"); n+=1}
      end
      n
    end
    [*counts,digest.hexdigest]
  end

  def audit_transaction(&block)
    ActiveRecord::Base.uncached { @db.transaction(requires_new:true,&block) }
  end

  def validate_day(day)
    raise ArgumentError,"DAY" unless day.is_a?(String) && Date.iso8601(day).iso8601==day
  end

  def closed?(day)
    @db.select_value("SELECT status FROM be_period WHERE business_day=#{q(day)}")=="CLOSED"
  end

  def future?(day)
    @db.select_value("SELECT 1 FROM work_event WHERE effective_date>#{q(day)} LIMIT 1")
  end

  def q(v) = @db.quote(v)

  def install_lab_tables
    @db.raw_connection.execute_batch(LAB_DDL)
  end

  # Close a day only after the full cumulative check passes once. All keys, zero balances included.
  def close_day(day,taken_at,initial:false)
    validate_day(day)
    audit_transaction do
      raise "PERIOD_NOT_CLOSED" unless closed?(day)
      raise "LATER_EVENTS" if future?(day)
      raise "BROKEN_FK" if @db.select_value("PRAGMA foreign_key_check")
      prev=@db.select_value("SELECT MAX(business_day) FROM lab_close")
      if initial
        raise "ALREADY_INITIALIZED" if prev || @db.select_value("SELECT 1 FROM lab_close_slice UNION ALL SELECT 1 FROM lab_close_commit LIMIT 1")
      else
        raise "CLOSE_MISSING" unless prev
        raise "NON_SEQUENTIAL_CLOSE" unless (Date.iso8601(prev)+1).iso8601==day
        result=reconcile(day,prev)
        raise "UNVERIFIED: #{result[:status]}" unless result[:status]=="OK"
      end
      save_close(day,taken_at)
    end
  end

  def save_close(day,taken_at)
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
    slices,claims,details=detail_signature(day)
    history=JSON.generate(signatures(day))
    @db.execute(<<~SQL)
      INSERT INTO lab_close VALUES (#{q(day)},#{q(taken_at)},#{slices},#{claims},#{q(history)},#{q(details)})
    SQL
  end
  private :save_close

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
      SELECT keys.key,b.#{k[:qty]},COALESCE(day.d,0),c.#{k[:qty]},
        CASE WHEN b.#{k[:id]} IS NULL THEN EXISTS(
          SELECT 1 FROM stock_ledger l JOIN work_event e ON e.event_id=l.event_id
          WHERE l.#{k[:id]}=keys.key AND l.#{k[:delta]}<>0 AND e.effective_date<=#{q(prev)}) END
      FROM keys
      LEFT JOIN #{k[:base]} b ON b.business_day=#{q(prev)} AND b.#{k[:id]}=keys.key
      LEFT JOIN day ON day.key=keys.key
      LEFT JOIN #{k[:cur]} c ON c.#{k[:id]}=keys.key
      WHERE b.#{k[:id]} IS NULL OR c.#{k[:id]} IS NULL OR #{diff}
      ORDER BY keys.key
    SQL
  end

  def late_keys(kind,prev,taken_at)
    k=KINDS.fetch(kind)
    @db.select_values(<<~SQL).map(&:to_i)
      SELECT DISTINCT l.#{k[:id]} FROM work_event e JOIN stock_ledger l ON l.event_id=e.event_id
      WHERE e.effective_date<=#{q(prev)} AND e.posted_at>#{q(taken_at)} AND l.#{k[:id]} IS NOT NULL
    SQL
  end

  def reconcile(day,prev,scope: :full,round: true)
    validate_day(day)
    validate_day(prev)
    raise ArgumentError,"PREVIOUS_DAY" unless (Date.iso8601(prev)+1).iso8601==day
    raise ArgumentError,"SCOPE" unless [:changed,:full].include?(scope)
    audit_transaction do
      meta={day:day,scope:scope.to_s,findings:[],reasons:[]}
      close=@db.select_one("SELECT * FROM lab_close WHERE business_day=#{q(prev)}")
      next meta.merge(status:"CLOSE_MISSING") unless close
      next meta.merge(status:"PERIOD_NOT_CLOSED") unless closed?(prev)
      next meta.merge(status:"LATER_EVENTS") if future?(day)
      next meta.merge(status:"BROKEN_FK") if @db.select_value("PRAGMA foreign_key_check")
      saved=JSON.parse(close.fetch("history"))
      now=signatures(prev)
      changed=(saved.keys | now.keys).select{|d| saved[d]!=now[d]}.min
      meta[:reasons] << "LEDGER_CHANGED" if changed
      unless detail_signature(prev)==close.values_at("slice_keys","commit_keys","details")
        meta[:reasons] << "DETAIL_CHANGED"
        changed ||= prev
      end
      findings=compare_keys(day,prev,scope,round,close.fetch("taken_at"))
      status=changed ? "BASELINE_STALE" : (findings.empty? ? "OK" : "MISMATCH")
      meta.merge(status:status,findings:findings,invalid_from:changed)
    end
  end

  def compare_keys(day,prev,scope,round,taken_at)
    findings=[]
    KINDS.each_key do |kind|
      late=nil # diagnosis only; scanned lazily because it reads every closed day
      candidates(kind,day,prev,scope:scope,round:round).each do |key,opening,delta,actual,prior|
        key=key.to_i
        cause=if actual.nil? then "CURRENT_MISSING"
        elsif opening.nil?
          next if prior==0 && (delta.to_r-actual.to_r).round(3).zero?
          prior==1 ? "BASELINE_MISSING" : "MISMATCH"
        elsif (late||=late_keys(kind,prev,taken_at)).include?(key) then "LATE_POSTING"
        else "MISMATCH"
        end
        expected=opening.nil? ? nil : (opening.to_r+delta.to_r).round(3)
        findings << [kind,key,cause,opening,delta,expected,actual]
      end
    end
    findings
  end
  private :compare_keys

  # Retry the same run with the same key. A separate observation needs a new key.
  def register(day,result,found_at,request_key:)
    raise ArgumentError,"REQUEST" unless request_key.is_a?(String) && !request_key.strip.empty? && day==result[:day]
    payload=Digest::SHA256.hexdigest(JSON.generate(result))
    audit_transaction do
      prior=@db.select_value("SELECT payload_hash FROM lab_audit_run WHERE request_key=#{q(request_key)}")
      if prior
        raise "REQUEST_CONFLICT" unless prior==payload
        next :replayed
      end
      @db.execute(<<~SQL)
        INSERT INTO lab_audit_run VALUES(#{q(request_key)},#{q(day)},#{q(found_at)},#{q(result[:scope])},
          #{q(result[:status])},#{q(result[:invalid_from])},#{q(result[:reasons].join(","))},
          #{result[:findings].length},#{q(payload)})
      SQL
      result[:findings].each do |kind,key,cause,opening,delta,expected,actual|
        @db.execute(<<~SQL)
          INSERT INTO lab_discrepancy(request_key,found_at,business_day,key_type,key_id,opening,day_delta,expected,actual,cause)
          VALUES (#{q(request_key)},#{q(found_at)},#{q(day)},#{q(kind)},#{q(key)},#{q(opening)},#{q(delta)},#{q(expected&.to_f)},#{q(actual)},#{q(cause)})
        SQL
      end
      :registered
    end
  end

  def audit_and_register(day,prev,found_at,request_key:)
    audit_transaction do
      result=reconcile(day,prev)
      register(day,result,found_at,request_key:request_key)
      result
    end
  end

  # Content hash of the stock tables, to prove reconciliation leaves them unchanged.
  def stock_digest
    %w[stock_slice stock_commitment stock_ledger work_event stock_hold stock_avail_ctrl].map do |t|
      @db.select_rows("SELECT * FROM #{t} ORDER BY 1,2").hash
    end
  end
end
