# SV-06 B lab: common close model on lab_sv06_close / lab_sv06_close_head / lab_sv06_diff (stand-ins for STOCK_CLOSE, the BE_PERIOD verification
# mark and STOCK_DISCREPANCY of the SV-04 model; none of them exists in the schema). The existing be_period row lock protocol (P07) is used as is:
# FOR UPDATE on the business day row, status OPEN -> CLOSED. No stock table is changed, no quantity is ever corrected.
require_relative "recon06"

module Sv06
  module Close
    class Refused < StandardError
      attr_reader :reason
      def initialize(reason) = (@reason = reason; super(reason))
    end

    module_function

    def head(db, day) = db.select_one("SELECT close_day, prev_day, row_count, fingerprint, verified_at FROM lab_sv06_close_head WHERE close_day = DATE #{db.quote(day.to_s)}")

    def fingerprint(db, day)
      db.select_value(<<~SQL).to_s
        SELECT COALESCE(md5(string_agg(kind || ':' || k1 || ':' || k2 || ':' || k3 || ':' || qty::text, ',' ORDER BY kind, k1, k2, k3)), 'EMPTY')
          FROM lab_sv06_close WHERE close_day = DATE #{db.quote(day.to_s)}
      SQL
    end

    # A head is trusted only if its stored rows still hash to the stored fingerprint and the count matches (lost or rewritten rows are caught).
    def head_ok?(db, day)
      h = head(db, day)
      return false unless h
      n = db.select_value("SELECT COUNT(*) FROM lab_sv06_close WHERE close_day = DATE #{db.quote(day.to_s)}").to_i
      n == h["row_count"].to_i && fingerprint(db, day) == h["fingerprint"]
    end

    def last_head_day(db, before: nil)
      cond = before ? "WHERE close_day < DATE #{db.quote(before.to_s)}" : ""
      db.select_value("SELECT MAX(close_day) FROM lab_sv06_close_head #{cond}")&.to_s
    end

    # One statement = one snapshot: newer activity flag, expected (opening + events in (prev, day]) and current value per key with events.
    def verify_sql(prev, day)
      d0 = prev ? "DATE '#{prev}'" : "DATE '#{Sv06::NEVER}'"
      <<~SQL
        WITH newer AS (SELECT EXISTS (SELECT 1 FROM work_event WHERE effective_date > DATE '#{day}') AS n),
        d AS MATERIALIZED (#{Sv06.delta_sql(d0, "DATE '#{day}'")}),
        g AS (SELECT kind, k1, k2, k3, SUM(delta) AS q FROM d GROUP BY kind, k1, k2, k3),
        e AS (
          SELECT g.kind, g.k1, g.k2, g.k3, g.q + COALESCE(o.qty, 0) AS qty, o.qty AS open_qty
            FROM g LEFT JOIN LATERAL (SELECT c.qty FROM lab_sv06_close c
                  WHERE c.kind = g.kind AND c.k1 = g.k1 AND c.k2 = g.k2 AND c.k3 = g.k3 AND c.close_day <= #{d0}
                  ORDER BY c.close_day DESC LIMIT 1) o ON true
        )
        SELECT (SELECT n FROM newer) AS newer, x.kind, x.k1, x.k2, x.k3, x.qty, x.actual,
               (x.open_qty IS NULL OR x.open_qty <> x.qty) AS store
          FROM (SELECT 1) one LEFT JOIN (
            SELECT e.kind, e.k1, e.k2, e.k3, e.qty, e.open_qty, a.qty AS actual
              FROM e LEFT JOIN LATERAL (
                SELECT on_hand_qty AS qty FROM stock_slice WHERE e.kind = 'S' AND slice_id = e.k1
                UNION ALL SELECT allocated_qty FROM stock_slice WHERE e.kind = 'A' AND slice_id = e.k1
                UNION ALL SELECT open_qty FROM stock_commitment WHERE e.kind = 'C' AND commitment_id = e.k1
                UNION ALL SELECT unalloc_reserved_qty FROM stock_avail_ctrl WHERE e.kind = 'U' AND warehouse_id = e.k1 AND owner_id = e.k2 AND product_id = e.k3
                UNION ALL SELECT SUM(CASE WHEN released_at IS NULL THEN hold_qty ELSE 0 END) FROM stock_hold WHERE e.kind = 'H' AND slice_id = e.k1 HAVING COUNT(*) > 0
              ) a ON true
          ) x ON true
      SQL
    end

    # Close business day `day`. Returns [:closed, stored_rows] or [:already, 0]; raises Refused(reason) with nothing changed
    # (the discrepancy evidence of VERIFY_FAILED is committed in its own transaction after the close transaction rolled back).
    # hooks: after_lock / after_verify (called inside the transaction), crash_after_rows (raise after n detail rows to prove atomicity).
    def close!(db, day, run_id: "close", hooks: {}, crash_after_rows: nil, full_check: false)
      day = day.to_s
      evidence = nil
      result = nil
      begin
        db.transaction do
          status = db.select_value("SELECT status FROM be_period WHERE business_day = DATE #{db.quote(day)} FOR UPDATE")
          hooks[:after_lock]&.call
          raise Refused, "PERIOD_MISSING" unless status
          if status == "CLOSED"
            raise Refused, "CLOSED_WITHOUT_VERIFIED_HEAD" unless head_ok?(db, day)
            result = [:already, 0]
            next
          end
          raise Refused, "NOT_OPEN" unless status == "OPEN"
          raise Refused, "EARLIER_DAY_OPEN" if db.select_value("SELECT 1 FROM be_period WHERE business_day < DATE #{db.quote(day)} AND status = 'OPEN' LIMIT 1")
          raise Refused, "RETROACTIVE_PENDING" if retroactive_from(db)
          prev = last_head_day(db, before: day)
          raise Refused, "PREV_UNVERIFIED" if prev && !head_ok?(db, prev)
          raise Refused, "OPEN_DISCREPANCY" if Sv06.open_diffs(db) > 0
          rows = db.select_rows(verify_sql(prev, day))
          hooks[:after_verify]&.call
          raise Refused, "NEWER_ACTIVITY" if Sv03Bool.t?(rows.first&.first) && Sv06.mutant != "close_ignores_newer"
          keyed = rows.reject { |r| r[1].nil? }
          bad = keyed.select { |r| r[6].nil? || (BigDecimal(r[5].to_s) - BigDecimal(r[6].to_s)).abs.round(3) != 0 }
          unless bad.empty?
            evidence = bad.map { |r| [r[1], r[2].to_i, r[3].to_i, r[4].to_i, BigDecimal(r[5].to_s), r[6] && BigDecimal(r[6].to_s), r[6].nil? ? "ACTUAL_MISSING" : "MISMATCH"] }
            raise Refused, "VERIFY_FAILED"
          end
          if full_check # independent full scope inside the close: every key, not only the keys with events (cost grows with the key count)
            full = Sv06.reconcile(db, prev, scope: :full)
            unless full.empty?
              evidence = full
              raise Refused, "VERIFY_FAILED"
            end
          end
          store = keyed.select { |r| Sv03Bool.t?(r[7]) }
          inserted = 0
          store.each_slice(500) do |slice|
            values = slice.map { |r| "(DATE '#{day}',#{db.quote(r[1])},#{r[2].to_i},#{r[3].to_i},#{r[4].to_i},#{BigDecimal(r[5].to_s).to_s('F')})" }.join(",")
            db.execute("INSERT INTO lab_sv06_close(close_day,kind,k1,k2,k3,qty) VALUES #{values}")
            inserted += slice.size
            raise "CRASH_AFTER_ROWS" if crash_after_rows && inserted >= crash_after_rows
          end
          fp = fingerprint(db, day)
          db.execute("INSERT INTO lab_sv06_close_head(close_day,prev_day,row_count,fingerprint) VALUES (DATE '#{day}',#{prev ? "DATE '#{prev}'" : 'NULL'},#{store.size},#{db.quote(fp)})")
          db.execute("UPDATE be_period SET status = 'CLOSED' WHERE business_day = DATE #{db.quote(day)}")
          result = [:closed, store.size]
        end
      rescue Refused => e
        Sv06.record_diffs(db, evidence, nil, run_id) if evidence
        raise e
      end
      result
    end

    # POL-09 style correction: an event dated on or before a verified day, posted after that day was verified. Returns the earliest affected day.
    def retroactive_from(db)
      db.select_value(<<~SQL)&.to_s
        SELECT MIN(e.effective_date) FROM work_event e
          JOIN lab_sv06_close_head h ON e.effective_date <= h.close_day AND e.posted_at > h.verified_at
      SQL
    end

    # Drops every verification mark at or after `day` (header and detail together) so the next close recomputes from the earlier safe boundary.
    def invalidate_from!(db, day)
      db.transaction do
        db.execute("DELETE FROM lab_sv06_close WHERE close_day >= DATE #{db.quote(day.to_s)}")
        db.execute("DELETE FROM lab_sv06_close_head WHERE close_day >= DATE #{db.quote(day.to_s)}")
        db.execute("UPDATE be_period SET status = 'OPEN' WHERE business_day >= DATE #{db.quote(day.to_s)} AND status = 'CLOSED'")
      end
    end

    # The base day a reconciliation may start from: the latest verified day whose rows are intact and that no later-posted earlier-dated event touches.
    def safe_base(db)
      days = db.select_values("SELECT close_day FROM lab_sv06_close_head ORDER BY close_day DESC").map(&:to_s)
      bad_from = retroactive_from(db)
      days.find { |d| head_ok?(db, d) && (bad_from.nil? || d < bad_from) }
    end
  end

  module Sv03Bool
    def self.t?(v) = [true, 1, "t", "1", "true"].include?(v)
  end
end
