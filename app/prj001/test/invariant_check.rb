# Harness invariant check (Development Guide 7.3, DP-09/DP-12).
# Runs EX-007 step by step on a SQLite memory DB and, after every step, recomputes the
# ledger/balance invariants directly from the base tables (not from the v_* views),
# then also requires the existing diagnostic views to be empty.
# Writes no file: results/ and committed DBs are untouched.
# Run: cd app/prj001 && ruby bin/check.rb --only invariants
require "bigdecimal"
require_relative "full_setup"

class InvariantCheck
  include FullSetup
  VIEWS = %w[v_invariant_errors v_restriction_errors v_inbound_errors v_ship_errors].freeze

  def initialize
    @errors = []
  end

  def run
    boot_lab
    raise "foreign_keys disabled" unless @db.select_value("PRAGMA foreign_keys").to_i == 1
    (0..20).each do |n|
      begin
        @lab.run(n)
      rescue RuntimeError => e
        fail!(n, "EX007_STEP", e.message.lines.first.strip)
      end
      check_step(n)
      break unless @errors.empty? # report the first broken step, not its consequences
    end
    check_final if @errors.empty?
    if @errors.empty?
      puts "PASS invariants: EX-007 STEP 00~20, ledger=balance, commitment history, allocation, " \
           "unallocated control, hold <= free, error views empty"
    else
      @errors.first(30).each { |e| warn "FAIL #{e}" }
      warn "... #{@errors.size - 30} more" if @errors.size > 30
      exit 1
    end
  end

  private

  def q(v) = BigDecimal(v.to_s).round(3)
  def rows(sql) = @db.select_rows(sql)
  def fail!(step, rule, detail) = @errors << format("STEP %02d %s %s", step, rule, detail)

  def sums(sql)
    rows(sql).to_h { |k, v| [k, q(v || 0)] }
  end

  def check_step(n)
    ledger_hand = sums("SELECT slice_id, SUM(on_hand_delta) FROM stock_ledger WHERE slice_id IS NOT NULL GROUP BY slice_id")
    ledger_claim = sums("SELECT commitment_id, SUM(commitment_delta) FROM stock_ledger WHERE commitment_id IS NOT NULL GROUP BY commitment_id")
    alloc = sums("SELECT slice_id, SUM(open_qty) FROM stock_commitment WHERE slice_id IS NOT NULL GROUP BY slice_id")
    holds = sums("SELECT slice_id, SUM(hold_qty) FROM stock_hold WHERE released_at IS NULL GROUP BY slice_id")

    rows("SELECT slice_id, on_hand_qty, allocated_qty FROM stock_slice").each do |id, hand, allocated|
      hand, allocated = q(hand), q(allocated)
      fail!(n, "I1_LEDGER", "slice #{id}: on_hand #{hand.to_s('F')} != ledger #{ledger_hand.fetch(id, 0).to_s('F')}") if hand != ledger_hand.fetch(id, 0)
      fail!(n, "I2_ALLOCATED", "slice #{id}: allocated #{allocated.to_s('F')} != commitments #{alloc.fetch(id, 0).to_s('F')}") if allocated != alloc.fetch(id, 0)
      fail!(n, "I3_NEGATIVE", "slice #{id}: on_hand #{hand.to_s('F')} allocated #{allocated.to_s('F')}") if hand.negative? || allocated.negative?
      if allocated + holds.fetch(id, 0) > hand
        fail!(n, "I4_HOLD", "slice #{id}: allocated + hold #{(allocated + holds.fetch(id, 0)).to_s('F')} > on_hand #{hand.to_s('F')}")
      end
    end
    orphan = ledger_hand.keys - rows("SELECT slice_id FROM stock_slice").flatten
    fail!(n, "I1_LEDGER", "ledger legs for missing slices #{orphan}") unless orphan.empty?

    rows("SELECT commitment_id, open_qty FROM stock_commitment").each do |id, open|
      open = q(open)
      fail!(n, "I5_HISTORY", "commitment #{id}: open #{open.to_s('F')} != ledger #{ledger_claim.fetch(id, 0).to_s('F')}") if open != ledger_claim.fetch(id, 0)
      fail!(n, "I3_NEGATIVE", "commitment #{id}: open #{open.to_s('F')}") if open.negative?
    end

    unalloc = rows(<<~SQL).to_h { |w, o, p, v| [[w, o, p], q(v || 0)] }
      SELECT warehouse_id, owner_id, product_id, SUM(open_qty) FROM stock_commitment
      WHERE commitment_stage = 'UNALLOCATED' GROUP BY warehouse_id, owner_id, product_id
    SQL
    rows("SELECT warehouse_id, owner_id, product_id, unalloc_reserved_qty FROM stock_avail_ctrl").each do |w, o, p, v|
      fail!(n, "I6_UNALLOC", "K=#{[w, o, p]}: control #{q(v).to_s('F')} != commitments #{unalloc.fetch([w, o, p], 0).to_s('F')}") if q(v) != unalloc.fetch([w, o, p], 0)
    end

    gaps = rows(<<~SQL)
      SELECT event_id FROM stock_ledger GROUP BY event_id
      HAVING MIN(leg_no) <> 1 OR MAX(leg_no) <> COUNT(*) OR COUNT(DISTINCT leg_no) <> COUNT(*)
    SQL
    fail!(n, "I7_LEG_NO", "events with non-contiguous leg_no #{gaps.flatten}") unless gaps.empty?
    lost = rows("SELECT l.event_id FROM stock_ledger l LEFT JOIN work_event e ON e.event_id = l.event_id WHERE e.event_id IS NULL")
    fail!(n, "I8_EVENT", "ledger legs without work_event #{lost.flatten.uniq}") unless lost.empty?

    VIEWS.each do |view|
      bad = rows("SELECT * FROM #{view}")
      fail!(n, "VIEW", "#{view} #{bad.first(5)}") unless bad.empty?
    end
    fail!(n, "FK", "PRAGMA foreign_key_check not empty") unless rows("PRAGMA foreign_key_check").empty?
  end

  # Development Guide 7.1 anchors. A changed count is reported, never auto-accepted.
  def check_final
    expected = { "work_event" => 11, "stock_ledger" => 14 }
    expected.each do |table, count|
      actual = @db.select_value("SELECT COUNT(*) FROM #{table}").to_i
      fail!(20, "EX007_COUNT", "#{table} #{actual} != #{count}") if actual != count
    end
    hand = q(@db.select_value("SELECT SUM(on_hand_qty) FROM stock_slice"))
    fail!(20, "EX007_ON_HAND", "final on_hand #{hand.to_s('F')} != 10") if hand != 10
    fail!(20, "INTEGRITY", "PRAGMA integrity_check") unless @db.select_value("PRAGMA integrity_check") == "ok"
  end
end

InvariantCheck.new.run if $PROGRAM_NAME == __FILE__
