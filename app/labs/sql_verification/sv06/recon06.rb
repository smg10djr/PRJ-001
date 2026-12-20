# SV-06 lab: direct history reconciliation and common close (SQL-Verification-Plan SV-06, ADR-DEV-022 draft, SV-04 model).
# Isolated experiment. Everything created here is a lab_ object. No trigger, no change to db/*.sql, db_pg/*.sql or lib/.
# Nothing here updates stock_slice, stock_commitment, stock_ledger, work_event, stock_hold or stock_avail_ctrl,
# and nothing here corrects a quantity: a mismatch is only reported (lab_sv06_diff).
#
# Reconciliation (HIS-01..03, one statement = one snapshot):
#   expected(key) = verified opening at the last verified day D (lab_sv06_close, latest row <= D per key, sparse)
#                 + sum of events dated after D (ledger legs, commitment legs, hold deltas)
#   actual(key)   = the current table value
# Kinds:  S slice on_hand_qty   C commitment open_qty   A slice allocated_qty   U avail-ctrl unalloc_reserved_qty   H unreleased hold per slice
require "digest"
require "json"
require "set"
require "bigdecimal"
require "active_record"

module Sv06
  KINDS = %w[S C A U H].freeze
  STOCK_TABLES = %w[stock_slice stock_commitment stock_ledger work_event stock_hold stock_avail_ctrl].freeze
  NEVER = "0001-01-01"
  Result = Struct.new(:rows, :sql_count, keyword_init: true)

  module_function

  # Mutation switch used only to prove the tests can fail (result document section 10). Unset in every normal run.
  #   hold_inner     hold deltas come from an INNER JOIN of events to ledger legs (loses hold events: they have no ledger row)
  #   after_id       events are read only past the highest event id the previous run saw (the rejected watermark)
  def mutant = ENV["SV06_MUTANT"].to_s
  @seen_event_id = nil
  class << self; attr_accessor :seen_event_id; end

  def ddl(db)
    [
      # Verified end-of-day quantities, sparse: first close stores every known key, later closes store new or changed keys only (zero too).
      "CREATE TABLE IF NOT EXISTS lab_sv06_close (close_day date NOT NULL, kind text NOT NULL, k1 bigint NOT NULL, k2 bigint NOT NULL DEFAULT 0, " \
      "k3 bigint NOT NULL DEFAULT 0, qty numeric(18,3) NOT NULL, PRIMARY KEY (kind, k1, k2, k3, close_day))",
      # Header per closed day: written together with the rows (same transaction), so a day is verified or it is not.
      "CREATE TABLE IF NOT EXISTS lab_sv06_close_head (close_day date PRIMARY KEY, prev_day date, row_count integer NOT NULL, " \
      "fingerprint text NOT NULL, verified_at timestamptz NOT NULL DEFAULT clock_timestamp())",
      "CREATE TABLE IF NOT EXISTS lab_sv06_diff (discrepancy_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY, kind text NOT NULL, " \
      "k1 bigint NOT NULL, k2 bigint NOT NULL DEFAULT 0, k3 bigint NOT NULL DEFAULT 0, rule_code text NOT NULL, base_day date, " \
      "expected numeric, actual numeric, status text NOT NULL DEFAULT 'OPEN', found_at timestamptz NOT NULL DEFAULT now(), " \
      "last_seen_at timestamptz NOT NULL DEFAULT now(), seen_count integer NOT NULL DEFAULT 1, run_id text, correction_event_id bigint, resolved_at timestamptz)",
      "CREATE UNIQUE INDEX IF NOT EXISTS uk_lab_sv06_diff_open ON lab_sv06_diff (kind, k1, k2, k3, rule_code) WHERE status = 'OPEN'"
    ]
  end

  def install(db) = ddl(db).each { |s| db.execute(s) }

  def q(db, v) = db.quote(v.to_s)

  # Delta rows of one kind after `from_day` (exclusive) up to `to_day` (inclusive, nil = no upper bound).
  # The hold branch is driven by WORK_EVENT, not by joining events to ledger legs: a hold event has no ledger row.
  def delta_sql(from_day, to_day = nil)
    hi = to_day ? "AND e.effective_date <= #{to_day}" : ""
    <<~SQL
      SELECT 'S' AS kind, l.slice_id AS k1, 0::bigint AS k2, 0::bigint AS k3, l.on_hand_delta AS delta
        FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
       WHERE e.effective_date > #{from_day} #{hi} AND l.on_hand_delta <> 0
      UNION ALL
      SELECT 'C', l.commitment_id, 0, 0, l.commitment_delta
        FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
       WHERE e.effective_date > #{from_day} #{hi} AND l.commitment_delta <> 0
      UNION ALL
      SELECT 'A', l.slice_id, 0, 0, l.commitment_delta
        FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
       WHERE e.effective_date > #{from_day} #{hi} AND l.commitment_delta <> 0 AND l.slice_id IS NOT NULL
      UNION ALL
      SELECT 'U', c.warehouse_id, c.owner_id, c.product_id, l.commitment_delta
        FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id JOIN stock_commitment c ON c.commitment_id = l.commitment_id
       WHERE e.effective_date > #{from_day} #{hi} AND l.commitment_delta <> 0 AND l.slice_id IS NULL
      UNION ALL
      SELECT 'H', h.slice_id, 0, 0, e.hold_qty_delta
        FROM work_event e #{mutant == "hold_inner" ? "JOIN stock_ledger lx ON lx.event_id = e.event_id" : ""} JOIN stock_hold h ON h.hold_id = e.hold_id
       WHERE e.effective_date > #{from_day} #{hi} AND e.hold_qty_delta IS NOT NULL
    SQL
  end

  # Same rows as delta_sql, but the ledger is read ONCE (events driven by ix_event_date, ledger legs by primary key) and each leg is unpacked
  # into its S/C/A/U contributions; the unallocated-control key is looked up only for slice-less commitment legs. Holds stay event-driven.
  def delta_sql_onepass(from_day, to_day = nil)
    hi = to_day ? "AND e.effective_date <= #{to_day}" : ""
    <<~SQL
      SELECT x.kind, x.k1, x.k2, x.k3, x.delta
        FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
        CROSS JOIN LATERAL (VALUES
          ('S', l.slice_id, 0::bigint, 0::bigint, l.on_hand_delta),
          ('C', l.commitment_id, 0::bigint, 0::bigint, l.commitment_delta),
          ('A', l.slice_id, 0::bigint, 0::bigint, l.commitment_delta),
          ('U', CASE WHEN l.slice_id IS NULL THEN (SELECT warehouse_id FROM stock_commitment WHERE commitment_id = l.commitment_id) END,
                CASE WHEN l.slice_id IS NULL THEN (SELECT owner_id FROM stock_commitment WHERE commitment_id = l.commitment_id) END,
                CASE WHEN l.slice_id IS NULL THEN (SELECT product_id FROM stock_commitment WHERE commitment_id = l.commitment_id) END, l.commitment_delta)
        ) x(kind, k1, k2, k3, delta)
       WHERE e.effective_date > #{from_day} #{hi} AND x.delta <> 0 AND x.k1 IS NOT NULL
      UNION ALL
      SELECT 'H', h.slice_id, 0, 0, e.hold_qty_delta
        FROM work_event e JOIN stock_hold h ON h.hold_id = e.hold_id
       WHERE e.effective_date > #{from_day} #{hi} AND e.hold_qty_delta IS NOT NULL
    SQL
  end

  # Latest verified quantity per key at or before `day` (sparse close rows).
  def opening_sql(day)
    <<~SQL
      SELECT DISTINCT ON (kind, k1, k2, k3) kind, k1, k2, k3, qty AS delta
        FROM lab_sv06_close WHERE close_day <= #{day}
       ORDER BY kind, k1, k2, k3, close_day DESC
    SQL
  end

  ACTUAL_SQL = <<~SQL.freeze
    SELECT 'S' AS kind, slice_id AS k1, 0::bigint AS k2, 0::bigint AS k3, on_hand_qty AS qty FROM stock_slice
    UNION ALL SELECT 'C', commitment_id, 0, 0, open_qty FROM stock_commitment
    UNION ALL SELECT 'A', slice_id, 0, 0, allocated_qty FROM stock_slice
    UNION ALL SELECT 'U', warehouse_id, owner_id, product_id, unalloc_reserved_qty FROM stock_avail_ctrl
    UNION ALL SELECT 'H', slice_id, 0, 0, SUM(CASE WHEN released_at IS NULL THEN hold_qty ELSE 0 END) FROM stock_hold GROUP BY slice_id
  SQL

  # The one-statement reconciliation. Rows returned are mismatches only:
  #   ACTUAL_MISSING  history expects a key but the current row does not exist (kept apart from quantity 0)
  #   MISMATCH        expected and actual differ by more than 0.001
  #   NO_HISTORY      the current row holds a quantity no history explains (expected unknown)
  def recon_sql(base_day, scope: :keys, **opt) = scope == :full ? recon_sql_full(base_day, **opt) : recon_sql_keys(base_day, **opt)

  # Production-like scope: only keys that have an event after the verified day are compared. Opening is looked up per key (PK index),
  # the current value is looked up per key. Cost follows the unclosed span, not the number of keys. A direct change to a key with no
  # event after D is NOT seen here (it is the independent full verification's job: scope: :full).
  def recon_sql_keys(base_day, to_day: nil, kinds: KINDS, onepass: false)
    d = base_day ? "DATE '#{base_day}'" : "DATE '#{NEVER}'"
    ks = kinds.map { |k| "'#{k}'" }.join(",")
    <<~SQL
      WITH d AS MATERIALIZED (
        #{onepass ? delta_sql_onepass(d, to_day ? "DATE '#{to_day}'" : nil) : delta_sql(d, to_day ? "DATE '#{to_day}'" : nil)}
      ), g AS (
        SELECT kind, k1, k2, k3, SUM(delta) AS q FROM d WHERE kind IN (#{ks}) GROUP BY kind, k1, k2, k3
      ), e AS (
        SELECT g.kind, g.k1, g.k2, g.k3, g.q + COALESCE(o.qty, 0) AS qty
          FROM g LEFT JOIN LATERAL (SELECT c.qty FROM lab_sv06_close c
                WHERE c.kind = g.kind AND c.k1 = g.k1 AND c.k2 = g.k2 AND c.k3 = g.k3 AND c.close_day <= #{d}
                ORDER BY c.close_day DESC LIMIT 1) o ON true
      )
      SELECT e.kind, e.k1, e.k2, e.k3, e.qty AS expected, a.qty AS actual,
             CASE WHEN a.qty IS NULL THEN 'ACTUAL_MISSING' ELSE 'MISMATCH' END AS rule_code
        FROM e LEFT JOIN LATERAL (
              SELECT on_hand_qty AS qty FROM stock_slice WHERE e.kind = 'S' AND slice_id = e.k1
              UNION ALL SELECT allocated_qty FROM stock_slice WHERE e.kind = 'A' AND slice_id = e.k1
              UNION ALL SELECT open_qty FROM stock_commitment WHERE e.kind = 'C' AND commitment_id = e.k1
              UNION ALL SELECT unalloc_reserved_qty FROM stock_avail_ctrl WHERE e.kind = 'U' AND warehouse_id = e.k1 AND owner_id = e.k2 AND product_id = e.k3
              UNION ALL SELECT SUM(CASE WHEN released_at IS NULL THEN hold_qty ELSE 0 END) FROM stock_hold WHERE e.kind = 'H' AND slice_id = e.k1 HAVING COUNT(*) > 0
             ) a ON true
       WHERE a.qty IS NULL OR ROUND(e.qty - a.qty, 3) <> 0
       ORDER BY 1, 2, 3, 4
    SQL
  end

  # Independent full verification scope: every key of every kind (opening + events after D vs the current table), including keys with
  # no event after D and current values that no history explains.
  def recon_sql_full(base_day, to_day: nil, opening: true, kinds: KINDS)
    d = base_day ? "DATE '#{base_day}'" : "DATE '#{NEVER}'"
    ks = kinds.map { |k| "'#{k}'" }.join(",")
    open = opening ? "SELECT * FROM (#{opening_sql(d)}) o" : "SELECT NULL::text, NULL::bigint, NULL::bigint, NULL::bigint, NULL::numeric WHERE false"
    <<~SQL
      WITH exp AS (
        SELECT kind, k1, k2, k3, SUM(delta) AS qty FROM (
          #{open}
          UNION ALL
          #{delta_sql(d, to_day ? "DATE '#{to_day}'" : nil)}
        ) u WHERE kind IN (#{ks}) GROUP BY kind, k1, k2, k3
      ), act AS (
        SELECT * FROM (#{ACTUAL_SQL}) a0 WHERE kind IN (#{ks})
      )
      SELECT COALESCE(e.kind, a.kind) AS kind, COALESCE(e.k1, a.k1) AS k1, COALESCE(e.k2, a.k2) AS k2, COALESCE(e.k3, a.k3) AS k3,
             e.qty AS expected, a.qty AS actual,
             CASE WHEN a.kind IS NULL THEN 'ACTUAL_MISSING' WHEN e.kind IS NULL THEN 'NO_HISTORY' ELSE 'MISMATCH' END AS rule_code
        FROM exp e FULL JOIN act a ON a.kind = e.kind AND a.k1 = e.k1 AND a.k2 = e.k2 AND a.k3 = e.k3
       WHERE a.kind IS NULL OR ROUND(COALESCE(e.qty, 0) - a.qty, 3) <> 0
       ORDER BY 1, 2, 3, 4
    SQL
  end

  # base_day nil = from the first history (no verified day yet).
  def reconcile(db, base_day, **opt)
    if mutant == "after_id"
      floor = Sv06.seen_event_id
      Sv06.seen_event_id = db.select_value("SELECT MAX(event_id) FROM work_event").to_i
      sql = recon_sql(base_day, **opt)
      sql = sql.gsub("e.effective_date > ", "#{floor ? "e.event_id > #{floor} AND " : ""}e.effective_date > ")
      return db.select_rows(sql).map { |k, a, b, c, e, x, r| [k, a.to_i, b.to_i, c.to_i, e && BigDecimal(e.to_s), x && BigDecimal(x.to_s), r] }
    end
    db.select_rows(recon_sql(base_day, **opt)).map { |k, a, b, c, e, x, r| [k, a.to_i, b.to_i, c.to_i, e && BigDecimal(e.to_s), x && BigDecimal(x.to_s), r] }
  end

  # Same checks, REPEATABLE READ and one statement per kind: a candidate for "same read point" (compared with the single statement).
  def reconcile_rr(db, base_day)
    out = []
    db.transaction(isolation: :repeatable_read) do
      KINDS.each { |k| out.concat(reconcile(db, base_day, kinds: [k])) }
    end
    out.sort_by { |r| [KINDS.index(r[0]), r[1], r[2], r[3]] }
  end

  # The wrong way, kept for the tests that must catch it: events are read past the last seen event_id.
  def reconcile_after_id(db, after_event_id)
    db.select_rows(<<~SQL).map { |k, a| [k, a.to_i] }
      SELECT 'S', l.slice_id FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
       WHERE e.event_id > #{Integer(after_event_id)} AND l.on_hand_delta <> 0 GROUP BY l.slice_id
    SQL
  end

  # The wrong way #2: hold deltas obtained by INNER JOIN of events to ledger legs (a hold event has no ledger row).
  def hold_by_inner_join_sql(base_day)
    <<~SQL
      SELECT h.slice_id, SUM(e.hold_qty_delta) FROM work_event e JOIN stock_ledger l ON l.event_id = e.event_id
        JOIN stock_hold h ON h.hold_id = e.hold_id WHERE e.effective_date > DATE '#{base_day || NEVER}' GROUP BY h.slice_id
    SQL
  end

  # ---------- discrepancy register (one OPEN row per target and rule) ----------
  # Idempotent under overlap: ON CONFLICT on the partial unique index; a second run only refreshes last_seen_at.
  def record_diffs(db, rows, base_day, run_id)
    n = 0
    rows.each do |k, k1, k2, k3, e, a, r|
      db.execute(<<~SQL)
        INSERT INTO lab_sv06_diff(kind,k1,k2,k3,rule_code,base_day,expected,actual,run_id)
        VALUES (#{q(db, k)},#{k1},#{k2},#{k3},#{q(db, r)},#{base_day ? q(db, base_day) : 'NULL'},#{e ? e.to_s('F') : 'NULL'},#{a ? a.to_s('F') : 'NULL'},#{q(db, run_id)})
        ON CONFLICT (kind,k1,k2,k3,rule_code) WHERE status = 'OPEN'
        DO UPDATE SET last_seen_at = now(), seen_count = lab_sv06_diff.seen_count + 1, actual = EXCLUDED.actual
      SQL
      n += 1
    end
    n
  end

  # Resolution is allowed only with an approved correction event id AND a passing re-reconciliation of that very key.
  # The re-check uses the independent full scope: the :keys scope only visits keys that have an event, so it can never see a key
  # with no history (NO_HISTORY) or a direct change to a key without events and would call such a difference "fixed" (review R-01).
  # One full pass per kind, then each open difference is matched by key. Returns the number resolved. Nothing here changes a quantity.
  def resolve_diffs!(db, correction_event_id:)
    raise ArgumentError, "correction_event_id required" unless correction_event_id
    open = db.select_rows("SELECT discrepancy_id, kind, k1, k2, k3 FROM lab_sv06_diff WHERE status = 'OPEN'")
    bad = open.map { |_, kind, *_| kind }.uniq.to_h do |kind|
      [kind, reconcile(db, nil, kinds: [kind], scope: :full).map { |r| [r[1], r[2], r[3]] }.to_set]
    end
    n = 0
    open.each do |id, kind, k1, k2, k3|
      next if bad[kind].include?([k1.to_i, k2.to_i, k3.to_i])
      db.execute("UPDATE lab_sv06_diff SET status = 'RESOLVED', correction_event_id = #{Integer(correction_event_id)}, resolved_at = now() WHERE discrepancy_id = #{Integer(id)}")
      n += 1
    end
    n
  end

  def open_diffs(db) = db.select_value("SELECT COUNT(*) FROM lab_sv06_diff WHERE status = 'OPEN'").to_i

  # ---------- snapshot of the six stock tables (nothing may change them) ----------
  def digest(db)
    STOCK_TABLES.to_h do |t|
      rows = db.select_rows("SELECT row_to_json(x)::text FROM #{t} x ORDER BY 1")
      [t, Digest::SHA256.hexdigest(rows.flatten.join("\n"))]
    end
  end
end
