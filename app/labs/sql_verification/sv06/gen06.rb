# SV-06 A-3 lab: synthetic multi-day history for the unclosed-span cost measurement (PostgreSQL only, lab database, negative event ids).
# Shape (input assumptions of the result document):
#   * M stock slices (one product per 10 slices, one location per slice), each loaded once on the closing day D0 (+100 on hand)
#   * Cn = M/50 commitments (open_qty stays 0), each tied to one slice
#   * per business day: E events of 4 ledger legs = 4E legs; 90% of events are two on-hand pairs (+1/-1 on one slice each),
#     10% are one on-hand pair and one commitment pair (commitment_delta +1/-1 with the commitment's slice)
#   * per day 200 holds: HOLD event + RELEASE_HOLD event (zero ledger rows), stock_hold row released
#   * keys per event: up to 4 (2 slices + 1 commitment + its slice), spread (hash over all slices) or hot (80% of pairs on 1% of slices)
# Every pair is net-zero on its slice/commitment: current balances equal the day-0 loads, reconciliation must find nothing, and a single
# injected change must be found. No engine call is made here; no stock row is corrected.
require_relative "recon06"

module Sv06
  module Gen
    EVENT_STRIDE = 10_000_000
    FIRST = 1_000_000 # first synthetic slice / product / location id
    CFIRST = 2_000_000
    HFIRST = 3_000_000

    module_function

    def slice_expr(dist, m, k, pair_no, e = "e")
      spread = "(#{FIRST} + ((#{e}::bigint * 7919 + #{pair_no} * 104729 + #{k} * 31) % #{m}))"
      return spread if dist == :spread
      h = [m / 100, 1].max
      "(CASE WHEN (#{e} + #{pair_no}) % 10 < 8 THEN #{FIRST} + ((#{e}::bigint * 13 + #{pair_no}) % #{h}) ELSE #{spread} END)"
    end

    # Static rows: products, locations, avail ctrl, slices (+100), orders, lines, commitments. ids FIRST.. (EX-007 uses small ids).
    def static!(db, m)
      cn = m / 50
      p = [m / 10, 1].max
      db.execute("INSERT INTO product(product_id) SELECT #{FIRST} + g FROM generate_series(0, #{p - 1}) g")
      db.execute("INSERT INTO location(location_id,warehouse_id,location_type) SELECT #{FIRST} + g, 1, 'STORAGE' FROM generate_series(0, #{m - 1}) g")
      db.execute("INSERT INTO stock_avail_ctrl(warehouse_id,owner_id,product_id) SELECT 1,1,#{FIRST} + g FROM generate_series(0, #{p - 1}) g")
      db.execute("INSERT INTO stock_slice(slice_id,warehouse_id,owner_id,product_id,location_id,lot_id,stock_status,on_hand_qty) " \
                 "SELECT #{FIRST} + g, 1, 1, #{FIRST} + (g % #{p}), #{FIRST} + g, NULL, 'AVAILABLE', 100 FROM generate_series(0, #{m - 1}) g")
      db.execute("INSERT INTO outbound_order(outbound_id,warehouse_id,owner_id,ship_to_party_id,ext_order_no,source_system,split_no,status) " \
                 "SELECT #{CFIRST} + g, 1, 1, 2, 'SV06-' || g, 'LAB', 1, 'ISSUED' FROM generate_series(0, #{cn - 1}) g")
      db.execute("INSERT INTO outbound_line(outbound_id,line_no,outbound_line_id,warehouse_id,owner_id,product_id,request_qty) " \
                 "SELECT #{CFIRST} + g, 1, #{CFIRST} + g, 1, 1, #{FIRST} + ((g * 50) % #{p}), 10 FROM generate_series(0, #{cn - 1}) g")
      db.execute("INSERT INTO stock_commitment(commitment_id,outbound_line_id,warehouse_id,owner_id,product_id,slice_id,commitment_stage,open_qty) " \
                 "SELECT #{CFIRST} + g, #{CFIRST} + g, 1, 1, #{FIRST} + ((g * 50) % #{p}), #{FIRST} + g * 50, 'ALLOCATED', 0 FROM generate_series(0, #{cn - 1}) g")
    end

    # Hmm: slice product = FIRST + (g % p) while the commitment product is FIRST + ((g*50) % p): they must match for the slice FK
    # (slice_id,warehouse_id,owner_id,product_id). The slice g*50 has product FIRST + ((g*50) % p). Same expression, so they match.

    def command!(db)
      db.execute("INSERT INTO command_receipt(command_id,source_system,request_key,payload_hash) VALUES (-1,'LAB','sv06-lab','lab') ON CONFLICT DO NOTHING")
    end

    # Day 0: opening load, one +100 leg per slice in events of 1000 legs.
    def load_day0!(db, m, day)
      command!(db)
      nb = (m - 1) / 1000
      db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
                 "SELECT -1000 - b, -1, 'sv06-load-' || b, 'lab', 'LAB', DATE '#{day}', TIMESTAMP '#{day} 06:00:00' FROM generate_series(0, #{nb}) b")
      db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) " \
                 "SELECT -1000 - (g / 1000), g % 1000 + 1, #{FIRST} + g, 100 FROM generate_series(0, #{m - 1}) g")
    end

    # One business day k (>= 1): `events` events of 4 legs.
    def load_day!(db, m, k, day, events, dist)
      command!(db)
      cn = m / 50
      evid = "(-(#{k} * #{EVENT_STRIDE} + e))"
      db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
                 "SELECT #{evid}, -1, 'sv06-d#{k}-' || e, 'lab', 'LAB', DATE '#{day}', TIMESTAMP '#{day} 12:00:00' FROM generate_series(1, #{events}) e")
      s1 = slice_expr(dist, m, k, 1)
      s2 = slice_expr(dist, m, k, 2)
      c = "(#{CFIRST} + (e % #{cn}))"
      cs = "(#{FIRST} + (e % #{cn}) * 50)"
      db.execute(<<~SQL)
        INSERT INTO stock_ledger(event_id,leg_no,slice_id,commitment_id,on_hand_delta,commitment_delta,commitment_recorded_at)
        SELECT #{evid}, leg,
               CASE leg WHEN 1 THEN #{s1} WHEN 2 THEN #{s1} ELSE CASE WHEN e % 10 = 0 THEN #{cs} ELSE #{s2} END END,
               CASE WHEN leg > 2 AND e % 10 = 0 THEN #{c} END,
               CASE WHEN leg > 2 AND e % 10 = 0 THEN 0 WHEN leg % 2 = 1 THEN 1 ELSE -1 END,
               CASE WHEN leg > 2 AND e % 10 = 0 THEN (CASE WHEN leg % 2 = 1 THEN 1 ELSE -1 END) ELSE 0 END,
               CASE WHEN leg > 2 AND e % 10 = 0 THEN TIMESTAMP '#{day} 12:00:00' END
          FROM generate_series(1, #{events}) e, generate_series(1, 4) leg
      SQL
      # holds: 200 per day, HOLD then RELEASE_HOLD (no ledger rows), hold row already released
      db.execute("INSERT INTO stock_hold(hold_id,slice_id,hold_qty,hold_reason,released_at) " \
                 "SELECT #{HFIRST} + #{k} * 1000 + g, #{FIRST} + ((g * 977 + #{k}) % #{m}), 1, 'LAB', TIMESTAMP '#{day} 18:00:00' FROM generate_series(1, 200) g")
      db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at,hold_id,hold_qty_delta) " \
                 "SELECT -(#{k} * #{EVENT_STRIDE} + #{events} + 2 * g - 1), -1, 'sv06-h#{k}-' || g, 'lab', 'HOLD', DATE '#{day}', TIMESTAMP '#{day} 13:00:00', #{HFIRST} + #{k} * 1000 + g, 1 FROM generate_series(1, 200) g")
      db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at,hold_id,hold_qty_delta) " \
                 "SELECT -(#{k} * #{EVENT_STRIDE} + #{events} + 2 * g), -1, 'sv06-r#{k}-' || g, 'lab', 'RELEASE_HOLD', DATE '#{day}', TIMESTAMP '#{day} 18:00:00', #{HFIRST} + #{k} * 1000 + g, -1 FROM generate_series(1, 200) g")
    end

    # First close of `day` for every key with history (what Close.close! stores on its first run, set based).
    def close_bulk!(db, day)
      db.execute("INSERT INTO lab_sv06_close(close_day,kind,k1,k2,k3,qty) SELECT DATE '#{day}', kind, k1, k2, k3, SUM(delta) " \
                 "FROM (#{Sv06.delta_sql("DATE '#{Sv06::NEVER}'", "DATE '#{day}'")}) x GROUP BY kind, k1, k2, k3")
      n = db.select_value("SELECT COUNT(*) FROM lab_sv06_close WHERE close_day = DATE '#{day}'").to_i
      db.execute("INSERT INTO lab_sv06_close_head(close_day,prev_day,row_count,fingerprint) VALUES (DATE '#{day}', NULL, #{n}, 'bulk')")
      n
    end
  end
end
