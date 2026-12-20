# SV-03 lab: changed-set reconciliation experiment (SQL-Verification-Plan SV-03).
# Isolated experiment. Everything created here is a lab_ object (no trigger, no change to db/*.sql, db_pg/*.sql or lib/).
# The engine is used as-is: the capture candidate (b) rides on the existing policy hook record_success!, which the engine
# calls inside its transaction right before COMMIT (business_engine.rb execute, lines 263-270).
# No code here updates stock_slice, stock_commitment, stock_ledger, work_event, stock_hold or stock_avail_ctrl.
require "digest"
require "json"
require "bigdecimal"
require "active_record"

module Sv03
  KINDS = %w[SLICE COMMIT HOLD].freeze
  STOCK_TABLES = %w[stock_slice stock_commitment stock_ledger work_event stock_hold stock_avail_ctrl].freeze
  class Conflict < StandardError; end

  module_function

  # ---------- lab objects ----------
  def ddl(db)
    pg = db.adapter_name =~ /postg/i
    pk = pg ? "bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY" : "integer PRIMARY KEY AUTOINCREMENT"
    [
      # (b) change register: one row per (command, key). done_at marks exactly the rows a worker saw (set based, no watermark).
      "CREATE TABLE IF NOT EXISTS lab_change (change_id #{pk}, key_type text NOT NULL, key_id bigint NOT NULL, " \
      "command_id bigint NOT NULL, captured_at text NOT NULL, done_at text, done_by text, " \
      "CONSTRAINT uk_lab_change UNIQUE (command_id, key_type, key_id))",
      "CREATE INDEX IF NOT EXISTS ix_lab_change_pending ON lab_change (key_type, key_id) WHERE done_at IS NULL",
      # claim with lease: one row per key being worked on; an expired lease can be taken over.
      "CREATE TABLE IF NOT EXISTS lab_claim (key_type text NOT NULL, key_id bigint NOT NULL, claimed_by text NOT NULL, " \
      "lease_until text NOT NULL, attempts integer NOT NULL, PRIMARY KEY (key_type, key_id))",
      # last verified balance per key (P03-04 closing baseline, here one generation).
      "CREATE TABLE IF NOT EXISTS lab_baseline (key_type text NOT NULL, key_id bigint NOT NULL, as_of_day text NOT NULL, " \
      "qty numeric NOT NULL, PRIMARY KEY (key_type, key_id))",
      "CREATE TABLE IF NOT EXISTS lab_sv_diff (discrepancy_id #{pk}, key_type text NOT NULL, key_id bigint NOT NULL, " \
      "base_day text NOT NULL, cause text NOT NULL, opening numeric, delta numeric NOT NULL, expected numeric, actual numeric, " \
      "fingerprint text NOT NULL, status text NOT NULL DEFAULT 'OPEN', found_at text NOT NULL, found_by text NOT NULL)",
      "CREATE UNIQUE INDEX IF NOT EXISTS uk_lab_disc_open ON lab_sv_diff (key_type, key_id) WHERE status = 'OPEN'",
      # display only: no engine rejection is wired to it (blocking policy is an SV-04 question).
      "CREATE TABLE IF NOT EXISTS lab_control (key_type text NOT NULL, key_id bigint NOT NULL, state text NOT NULL, " \
      "discrepancy_id bigint NOT NULL, since text NOT NULL, PRIMARY KEY (key_type, key_id))"
    ]
  end

  def install(db) = ddl(db).each { |s| db.execute(s) }

  def num(v) = v.is_a?(String) ? BigDecimal(v) : v
  def truthy?(v) = [true, 1, "t", "1"].include?(v)
  def ids(list) = list.map { |i| Integer(i) }.uniq.sort

  # ---------- capture (b): same transaction as the business command ----------
  def capture(db, command_id, now)
    c = Integer(command_id)
    db.execute(<<~SQL)
      INSERT INTO lab_change(key_type, key_id, command_id, captured_at)
      SELECT key_type, key_id, #{c}, #{db.quote(now)} FROM (
        SELECT 'SLICE' AS key_type, l.slice_id AS key_id FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
         WHERE e.command_id = #{c} AND l.on_hand_delta <> 0
        UNION SELECT 'COMMIT', l.commitment_id FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
         WHERE e.command_id = #{c} AND l.commitment_delta <> 0
        UNION SELECT 'HOLD', h.slice_id FROM work_event e JOIN stock_hold h ON h.hold_id = e.hold_id
         WHERE e.command_id = #{c}) k
      WHERE true
      ON CONFLICT (command_id, key_type, key_id) DO NOTHING
    SQL
  end

  # Policy handed to Executor.call as authorize:. Same five hooks as BusinessEngine::ExecutionPolicy::HOOKS.
  class CapturePolicy
    attr_reader :calls

    def initialize(db, allow, now: -> { "2026-12-18 00:00:00" }, capture: true, after: nil)
      @db = db
      @allow = allow
      @now = now
      @capture = capture
      @after = after
      @calls = Hash.new(0)
    end

    def call(code, scope) = @allow.call(code, scope)
    def begin_attempt!(*) = (@calls[:begin_attempt] += 1; nil)
    def authorize_replay!(*) = nil
    def record_replay!(*) = (@calls[:record_replay] += 1; nil)

    def record_success!(resource, row, _scopes)
      @calls[:record_success] += 1
      Sv03.capture(@db, row.command_id, @now.call) if @capture && resource == :command
      @after&.call(row)
      nil
    end
  end

  # ---------- candidates (a) and (c): derive keys from existing data without lab_change ----------
  # (a) keys of ledger/hold events with event_id above a watermark.
  def keys_after_event(db, watermark)
    w = Integer(watermark)
    rows = db.select_rows(<<~SQL)
      SELECT 'SLICE', l.slice_id FROM stock_ledger l WHERE l.event_id > #{w} AND l.on_hand_delta <> 0
      UNION SELECT 'COMMIT', l.commitment_id FROM stock_ledger l WHERE l.event_id > #{w} AND l.commitment_delta <> 0
      UNION SELECT 'HOLD', h.slice_id FROM work_event e JOIN stock_hold h ON h.hold_id = e.hold_id WHERE e.event_id > #{w}
    SQL
    rows.map { |k, i| [k, i.to_i] }.sort
  end

  def max_event(db) = db.select_value("SELECT COALESCE(MAX(event_id),0) FROM work_event").to_i

  # (c) PostgreSQL only: rows whose inserting xid lies in [from, to). `to` is the lowest xid still in progress, so every
  # row below it has either committed (visible) or aborted (gone). Rows above it wait for the next round.
  def pg_horizon(db) = db.select_value("SELECT pg_snapshot_xmin(pg_current_snapshot())::text::bigint").to_i

  # Pre-check for the tests that assert the cluster-wide xmin horizon (review SV-05-06 R-02). pg_snapshot_xmin is the lowest transaction id
  # still in progress ANYWHERE on the server, so a client session of any database that holds a transaction id or a snapshot (an IDE connection
  # left "idle in transaction", another lab running) pins the horizon below everything the test creates and the horizon assertions fail for
  # reasons that have nothing to do with the code under test. Returns one hash per holder; empty = the server is quiet. Needs a superuser
  # (backend_xid/backend_xmin are hidden from other roles). This only reports: the expectations of the tests are not relaxed.
  def horizon_holders(db)
    sessions = db.select_rows(<<~SQL).map { |pid, dat, usr, app, st, xid, xmin, age| { kind: "session", pid: pid, database: dat, user: usr, application: app, state: st, backend_xid: xid, backend_xmin: xmin, xact_age_s: age && age.to_f.round(1) } }
      SELECT pid, datname, usename, application_name, state, backend_xid::text, backend_xmin::text,
             EXTRACT(EPOCH FROM now() - xact_start)
        FROM pg_stat_activity
       WHERE pid <> pg_backend_pid() AND backend_type = 'client backend' AND (backend_xid IS NOT NULL OR backend_xmin IS NOT NULL)
       ORDER BY xact_start NULLS LAST
    SQL
    prepared = db.select_rows("SELECT gid, database, transaction::text FROM pg_prepared_xacts").map { |gid, dat, xid| { kind: "prepared transaction", gid: gid, database: dat, backend_xid: xid } }
    slots = db.select_rows("SELECT slot_name, xmin::text, catalog_xmin::text FROM pg_replication_slots WHERE xmin IS NOT NULL OR catalog_xmin IS NOT NULL")
              .map { |name, x, c| { kind: "replication slot", slot: name, backend_xmin: x, catalog_xmin: c } }
    sessions + prepared + slots
  end

  def horizon_message(holders)
    lines = holders.map { |h| "  - " + h.map { |k, v| "#{k}=#{v}" }.join(" ") }
    "The xmin horizon is cluster-wide and #{holders.size} other holder(s) pin it below this test's transactions, so the horizon assertions cannot hold. " \
    "End or wait for them (for example close the idle-in-transaction session) and run again; the test is NOT skipped or relaxed:\n#{lines.join("\n")}"
  end

  def keys_by_xmin(db, from, to)
    f = Integer(from) & 0xFFFFFFFF
    t = Integer(to) & 0xFFFFFFFF
    rows = db.select_rows(<<~SQL)
      SELECT 'SLICE', l.slice_id FROM stock_ledger l WHERE l.xmin::text::bigint >= #{f} AND l.xmin::text::bigint < #{t} AND l.on_hand_delta <> 0
      UNION SELECT 'COMMIT', l.commitment_id FROM stock_ledger l WHERE l.xmin::text::bigint >= #{f} AND l.xmin::text::bigint < #{t} AND l.commitment_delta <> 0
      UNION SELECT 'HOLD', h.slice_id FROM stock_hold h WHERE h.xmin::text::bigint >= #{f} AND h.xmin::text::bigint < #{t}
    SQL
    rows.map { |k, i| [k, i.to_i] }.sort
  end

  # ---------- baseline ----------
  # Full cumulative check once (ledger sum = current for every key, as P03-04 save_close), then copy the balances.
  def cumulative_errors(db)
    s = db.select_value(<<~SQL).to_i
      SELECT COUNT(*) FROM stock_slice s LEFT JOIN (SELECT slice_id, SUM(on_hand_delta) t FROM stock_ledger WHERE slice_id IS NOT NULL GROUP BY slice_id) h
        ON h.slice_id = s.slice_id WHERE ROUND(s.on_hand_qty - COALESCE(h.t,0), 3) <> 0
    SQL
    c = db.select_value(<<~SQL).to_i
      SELECT COUNT(*) FROM stock_commitment c LEFT JOIN (SELECT commitment_id, SUM(commitment_delta) t FROM stock_ledger WHERE commitment_id IS NOT NULL GROUP BY commitment_id) h
        ON h.commitment_id = c.commitment_id WHERE ROUND(c.open_qty - COALESCE(h.t,0), 3) <> 0
    SQL
    s + c
  end

  def build_baseline(db, day)
    raise "BASELINE_UNVERIFIED" unless cumulative_errors(db).zero?
    db.transaction do
      db.execute("DELETE FROM lab_baseline")
      db.execute("INSERT INTO lab_baseline SELECT 'SLICE', slice_id, #{db.quote(day)}, on_hand_qty FROM stock_slice")
      db.execute("INSERT INTO lab_baseline SELECT 'COMMIT', commitment_id, #{db.quote(day)}, open_qty FROM stock_commitment")
    end
  end

  def copy_baseline(db, day, slice_table, commit_table)
    db.execute("DELETE FROM lab_baseline")
    db.execute("INSERT INTO lab_baseline SELECT 'SLICE', slice_id, #{db.quote(day)}, on_hand_qty FROM #{slice_table} WHERE business_day = #{db.quote(day)}")
    db.execute("INSERT INTO lab_baseline SELECT 'COMMIT', commitment_id, #{db.quote(day)}, open_qty FROM #{commit_table} WHERE business_day = #{db.quote(day)}")
  end

  # ---------- changed-set check ----------
  # One statement per kind and batch. Findings: [kind, key, cause, opening, delta, expected, actual].
  def check_keys(db, base_day, keys)
    day = db.quote(base_day)
    out = []
    { "SLICE" => ["stock_slice", "slice_id", "on_hand_qty", "on_hand_delta"],
      "COMMIT" => ["stock_commitment", "commitment_id", "open_qty", "commitment_delta"] }.each do |kind, (cur, id, qty, delta)|
      list = ids(keys.fetch(kind, []))
      next if list.empty?
      rows = db.select_rows(<<~SQL)
        SELECT s.key_id, b.qty, COALESCE(d.delta, 0), c.#{qty},
          CASE WHEN b.key_id IS NULL THEN EXISTS(SELECT 1 FROM stock_ledger l JOIN work_event e ON e.event_id = l.event_id
            WHERE l.#{id} = s.key_id AND l.#{delta} <> 0 AND e.effective_date <= #{day}) END
        FROM (#{list.map { |i| "SELECT #{i} AS key_id" }.join(" UNION ALL ")}) s
        LEFT JOIN lab_baseline b ON b.key_type = '#{kind}' AND b.key_id = s.key_id
        LEFT JOIN (SELECT l.#{id} AS k, SUM(l.#{delta}) AS delta FROM stock_ledger l JOIN work_event e ON e.event_id = l.event_id
                   WHERE l.#{id} IN (#{list.join(",")}) AND l.#{delta} <> 0 AND e.effective_date > #{day} GROUP BY l.#{id}) d ON d.k = s.key_id
        LEFT JOIN #{cur} c ON c.#{id} = s.key_id
        WHERE b.key_id IS NULL OR c.#{id} IS NULL OR ROUND(b.qty + COALESCE(d.delta,0) - c.#{qty}, 3) <> 0
        ORDER BY s.key_id
      SQL
      rows.each do |key, opening, dlt, actual, prior|
        key = key.to_i
        cause = if actual.nil? then "CURRENT_MISSING"
                elsif opening.nil?
                  next if !truthy?(prior) && (num(dlt).to_r - num(actual).to_r).round(3).zero?
                  truthy?(prior) ? "BASELINE_MISSING" : "MISMATCH"
                else "MISMATCH"
                end
        expected = opening.nil? ? nil : (num(opening).to_r + num(dlt).to_r).round(3)
        out << [kind, key, cause, opening && num(opening), num(dlt), expected && expected.to_f, actual && num(actual)]
      end
    end
    hold = ids(keys.fetch("HOLD", []))
    unless hold.empty?
      rows = db.select_rows(<<~SQL)
        SELECT s.key_id, COALESCE(o.q, 0), COALESCE(h.q, 0)
        FROM (#{hold.map { |i| "SELECT #{i} AS key_id" }.join(" UNION ALL ")}) s
        LEFT JOIN (SELECT slice_id, SUM(hold_qty) q FROM stock_hold WHERE released_at IS NULL AND slice_id IN (#{hold.join(",")}) GROUP BY slice_id) o ON o.slice_id = s.key_id
        LEFT JOIN (SELECT sh.slice_id, SUM(e.hold_qty_delta) q FROM work_event e JOIN stock_hold sh ON sh.hold_id = e.hold_id
                   WHERE sh.slice_id IN (#{hold.join(",")}) GROUP BY sh.slice_id) h ON h.slice_id = s.key_id
        WHERE ROUND(COALESCE(o.q,0) - COALESCE(h.q,0), 3) <> 0 ORDER BY s.key_id
      SQL
      rows.each { |key, open_qty, ledger| out << ["HOLD", key.to_i, "MISMATCH", nil, num(ledger), num(ledger).to_f, num(open_qty)] }
    end
    out
  end

  # ---------- pending / claim / complete ----------
  def pending_keys(db, limit: nil)
    sql = "SELECT DISTINCT key_type, key_id FROM lab_change WHERE done_at IS NULL ORDER BY 1, 2"
    sql += " LIMIT #{Integer(limit)}" if limit
    db.select_rows(sql).map { |k, i| [k, i.to_i] }
  end

  def pending_count(db) = db.select_value("SELECT COUNT(*) FROM lab_change WHERE done_at IS NULL").to_i

  class Worker
    attr_reader :id

    def initialize(db, id, base_day, lease_secs: 60)
      @db = db
      @id = id
      @base_day = base_day
      @lease = lease_secs
    end

    def stamp(now, plus = 0) = (Time.utc(*now.scan(/\d+/).map(&:to_i)) + plus).strftime("%Y-%m-%d %H:%M:%S")

    # Atomic take-over: new keys are inserted, an existing claim is replaced only when its lease expired.
    def claim(now, limit: 100)
      n = @db.quote(now)
      rows = @db.select_rows(<<~SQL)
        INSERT INTO lab_claim(key_type, key_id, claimed_by, lease_until, attempts)
        SELECT p.key_type, p.key_id, #{@db.quote(@id)}, #{@db.quote(stamp(now, @lease))}, 1
        FROM (SELECT DISTINCT c.key_type, c.key_id FROM lab_change c
              WHERE c.done_at IS NULL
                AND NOT EXISTS (SELECT 1 FROM lab_claim k WHERE k.key_type = c.key_type AND k.key_id = c.key_id AND k.lease_until >= #{n})
              ORDER BY c.key_type, c.key_id LIMIT #{Integer(limit)}) p
        WHERE true
        ON CONFLICT (key_type, key_id) DO UPDATE SET claimed_by = excluded.claimed_by, lease_until = excluded.lease_until,
          attempts = lab_claim.attempts + 1 WHERE lab_claim.lease_until < #{n}
        RETURNING key_type, key_id, attempts
      SQL
      rows.map { |k, i, a| [k, i.to_i, a.to_i] }.sort
    end

    # Verify the claimed keys, then in ONE transaction: check the claim is still ours, register findings, mark the seen
    # change rows done. before_commit lets a test inject a failure while the result is being saved.
    def complete(claimed, now, before_commit: nil, after_check: nil)
      keys = claimed.map { |k, i, _| [k, i] }
      seen = {}
      keys.group_by(&:first).each do |kind, list|
        got = @db.select_rows("SELECT change_id, key_type, key_id FROM lab_change WHERE done_at IS NULL AND key_type = #{@db.quote(kind)} AND key_id IN (#{Sv03.ids(list.map(&:last)).join(",")}) ORDER BY change_id")
        got.each { |cid, k, i| (seen[[k, i.to_i]] ||= []) << cid.to_i }
      end
      findings = Sv03.check_keys(@db, @base_day, keys.group_by(&:first).transform_values { |l| l.map(&:last) })
      after_check&.call
      lost = []
      @db.transaction do
        # one statement for the whole batch: the claim must still be ours and alive (fence)
        rows = @db.select_rows(<<~SQL)
          DELETE FROM lab_claim WHERE claimed_by = #{@db.quote(@id)} AND lease_until >= #{@db.quote(now)}
            AND (key_type, key_id) IN (#{keys.map { |k, i| "(#{@db.quote(k)}, #{Integer(i)})" }.join(", ")})
          RETURNING key_type, key_id
        SQL
        got = rows.map { |k, i| [k, i.to_i] }
        lost = keys - got
        raise ActiveRecord::Rollback unless lost.empty?
        findings.each { |f| Sv03.register(@db, @base_day, f, now, @id) }
        all = seen.values.flatten
        @db.execute("UPDATE lab_change SET done_at = #{@db.quote(now)}, done_by = #{@db.quote(@id)} WHERE done_at IS NULL AND change_id IN (#{all.join(",")})") unless all.empty?
        before_commit&.call
      end
      lost.empty? ? { status: :done, findings: findings, changes: seen.values.flatten.size } : { status: :lost, lost: lost, findings: [] }
    end
  end

  # Same result again -> :replayed (1 row). Different result for a key that already has an OPEN discrepancy -> Conflict.
  def register(db, base_day, finding, now, who)
    kind, key, cause, opening, delta, expected, actual = finding
    fp = Digest::SHA256.hexdigest(JSON.generate([base_day, kind, key, cause, opening&.to_s, delta.to_s, expected, actual&.to_s]))
    prior = db.select_value("SELECT fingerprint FROM lab_sv_diff WHERE key_type = #{db.quote(kind)} AND key_id = #{Integer(key)} AND status = 'OPEN'")
    if prior
      raise Conflict, "DISCREPANCY_CONFLICT #{kind}:#{key}" unless prior == fp
      return :replayed
    end
    db.execute(<<~SQL)
      INSERT INTO lab_sv_diff(key_type, key_id, base_day, cause, opening, delta, expected, actual, fingerprint, found_at, found_by)
      VALUES (#{db.quote(kind)}, #{Integer(key)}, #{db.quote(base_day)}, #{db.quote(cause)}, #{db.quote(opening)}, #{db.quote(delta)},
              #{db.quote(expected)}, #{db.quote(actual)}, #{db.quote(fp)}, #{db.quote(now)}, #{db.quote(who)})
    SQL
    id = db.select_value("SELECT discrepancy_id FROM lab_sv_diff WHERE fingerprint = #{db.quote(fp)} AND status = 'OPEN' AND key_type = #{db.quote(kind)} AND key_id = #{Integer(key)}")
    db.execute("INSERT INTO lab_control(key_type, key_id, state, discrepancy_id, since) VALUES (#{db.quote(kind)}, #{Integer(key)}, 'UNDER_REVIEW', #{id.to_i}, #{db.quote(now)}) ON CONFLICT (key_type, key_id) DO NOTHING")
    :registered
  end

  def controlled?(db, kind, key) = db.select_value("SELECT 1 FROM lab_control WHERE key_type = #{db.quote(kind)} AND key_id = #{Integer(key)} AND state = 'UNDER_REVIEW'") ? true : false

  # ---------- proof that nothing above touched the stock tables ----------
  def stock_digest(db)
    STOCK_TABLES.to_h { |t| [t, Digest::SHA256.hexdigest(db.select_rows("SELECT * FROM #{t} ORDER BY 1,2").to_s)] }
  end

  # Independent expectation for SV-T04: keys that a command changed, derived from the ledger/hold rows themselves.
  def ledger_snapshot(db) = db.select_rows("SELECT event_id, leg_no FROM stock_ledger").map { |e, l| [e.to_i, l.to_i] }.to_set

  def keys_of_new_rows(db, before_legs, before_events)
    keys = Set.new
    db.select_rows("SELECT event_id, leg_no, slice_id, commitment_id, on_hand_delta, commitment_delta FROM stock_ledger").each do |e, l, s, c, oh, cd|
      next if before_legs.include?([e.to_i, l.to_i])
      keys << ["SLICE", s.to_i] if num(oh) != 0
      keys << ["COMMIT", c.to_i] if num(cd) != 0
    end
    db.select_rows("SELECT e.event_id, h.slice_id FROM work_event e JOIN stock_hold h ON h.hold_id = e.hold_id").each do |e, s|
      keys << ["HOLD", s.to_i] unless before_events.include?(e.to_i)
    end
    keys
  end

  def event_ids(db) = db.select_values("SELECT event_id FROM work_event").map(&:to_i).to_set
end

module Sv03
  module_function

  # (c, variant) PostgreSQL only: current stock rows whose last writer xid lies in [from, to). Sees every change to the
  # row, including direct SQL outside the engine, but needs a scan of the whole table (no index on xmin).
  def slice_keys_by_xmin(db, from, to)
    f = Integer(from) & 0xFFFFFFFF
    t = Integer(to) & 0xFFFFFFFF
    db.select_values("SELECT slice_id FROM stock_slice WHERE xmin::text::bigint >= #{f} AND xmin::text::bigint < #{t} ORDER BY 1").map(&:to_i)
  end
end
