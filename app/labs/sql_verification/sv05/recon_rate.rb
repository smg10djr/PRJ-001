# SV-05 SV-T08 (reconcile time, backlog): how fast can the SV-03 changed-set worker drain a backlog of registered keys on PostgreSQL,
# and how long does the independent full check take on the same data? Lab_* objects only (Sv03.install), the stock tables only get
# consistent synthetic rows. Backlog sizes follow ADR-DEV-022 D5: 1 million commands a day is about 700 a minute, 15 minutes = about 10,000.
#   cd app/prj001; DATABASE_URL=... BUNDLE_GEMFILE=../wms/Gemfile BUNDLE_WITH=postgresql ruby -Eutf-8:utf-8 -rbundler/setup ../labs/sql_verification/sv05/recon_rate.rb [--slices 90909] [--backlog 10000,30000]
require_relative "pg_support05"
require_relative "../sv03_lab"

SLICES = (i = ARGV.index("--slices")) ? ARGV[i + 1].to_i : 90_909
BACKLOGS = ((i = ARGV.index("--backlog")) ? ARGV[i + 1] : "1000,10000,30000").split(",").map(&:to_i)
D1 = "2026-12-14"
D2 = "2026-12-15"
NOW = "2026-12-18 09:00:00"
FIRST = 1_000_000

def ms(&b) = (t = Process.clock_gettime(Process::CLOCK_MONOTONIC); b.call; ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1000).round(1))

out = []
Sv05.with_fresh_db do |db, _|
  Sv05.spread_history(db, SLICES, 11, products: :own, first_id: FIRST)
  Sv03.install(db)
  db.execute("ANALYZE")
  base_ms = ms { Sv03.build_baseline(db, D1) }
  legs = db.select_value("SELECT COUNT(*) FROM stock_ledger").to_i
  full_ms = ms { raise "full found errors" unless Sv03.cumulative_errors(db).zero? }
  done_keys = 0
  BACKLOGS.each do |n|
    n = [n, SLICES - done_keys].min
    ids = (FIRST + done_keys)...(FIRST + done_keys + n)
    ev = -60_000_000 - done_keys
    # D2 change on every key of the backlog (+7), registered like the capture hook would (one command per key)
    db.execute("INSERT INTO work_event(event_id,command_id,source_key,payload_hash,event_type,effective_date,posted_at) " \
               "SELECT #{ev} - g, -1, 'rr' || (#{done_keys} + g), 'lab', 'LAB', '#{D2}', '2026-12-15 12:00:00' FROM generate_series(1, #{n}) g")
    db.execute("INSERT INTO stock_ledger(event_id,leg_no,slice_id,on_hand_delta) SELECT #{ev} - g, 1, #{ids.first - 1} + g, 7 FROM generate_series(1, #{n}) g")
    db.execute("UPDATE stock_slice SET on_hand_qty = on_hand_qty + 7 WHERE slice_id >= #{ids.first} AND slice_id < #{ids.first + n}")
    db.execute("INSERT INTO lab_change(key_type,key_id,command_id,captured_at) SELECT 'SLICE', #{ids.first - 1} + g, 800000 + #{done_keys} + g, '#{NOW}' FROM generate_series(1, #{n}) g")
    done_keys += n
    db.execute("ANALYZE")
    worker = Sv03::Worker.new(db, "r1", D1, lease_secs: 600)
    rounds = []
    sql = []
    sub = ActiveSupport::Notifications.subscribe("sql.active_record") { |*, p| sql << p[:sql] unless p[:name] == "SCHEMA" || p[:sql] =~ /\A\s*(BEGIN|COMMIT|SAVEPOINT|RELEASE)/i }
    total = ms do
      while Sv03.pending_count(db).positive?
        claimed = nil
        t_claim = ms { claimed = worker.claim(NOW, limit: 100) }
        res = nil
        t_done = ms { res = worker.complete(claimed, NOW) }
        raise "round failed #{res.inspect}" unless res[:status] == :done && res[:findings].empty?
        rounds << t_claim + t_done
      end
    end
    ActiveSupport::Notifications.unsubscribe(sub)
    s = rounds.sort
    out << { backlog: n, rounds: rounds.size, drain_ms: total, keys_per_s: (n / (total / 1000.0)).round(0), round_ms_p50: s[s.size / 2], round_ms_p95: s[(s.size * 0.95).ceil - 1], round_ms_max: s.last,
             sql_per_round: (sql.size / rounds.size.to_f).round(1) }
    $stderr.puts "backlog #{n} done"
  end
  # one more full check after all the changes, plus the per-statement plan of the changed-set check on one batch of 100 keys
  full_after = ms { raise "full found errors" unless Sv03.cumulative_errors(db).zero? }
  out << { ledger_legs: legs, slices: SLICES, baseline_ms: base_ms, full_check_ms_before: full_ms, full_check_ms_after: full_after }
end
puts JSON.pretty_generate(out)
