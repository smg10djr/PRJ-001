# PG-01 (P07-B): EX-007 STEP 01~20 on PostgreSQL compared with the same run on SQLite.
# Expected: 28 tables / 78 rows matching the EX-007 V2.3 document (Reconcile#compare_tables), the per-step 19-value
# summary of the document (Reconcile#compare_step, which also requires the four error views and db/14 checks empty),
# final stock 10 / events 11 / ledger 14, the diagnostic SQL files run, and the normalized tables, step trace and
# engine answers equal to SQLite by business key (sequence numbers are not compared, ADR-DEV-002).
require "minitest"
require "sqlite3"
require_relative "pg_support"
require_relative "../test/full_lab"
require_relative "../test/lab_schema"

class Pg01Ex007Test < Minitest::Test
  include PgTestDatabase
  include BusinessEngine
  DIAGNOSTIC = %w[05_check 09_pick_check 11_ship_check 13_full_check 14_event_checks].freeze

  # The SQLite reference uses the same connection-swap as test/full_setup.rb, then returns to PostgreSQL.
  def sqlite_run
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
    db = ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_masters 07_documents 10_shipping 12_ex007].each do |f|
      db.raw_connection.execute_batch(File.read(File.join(PgBundle::ROOT, "db", "#{f}.sql"), encoding: "UTF-8"))
    end
    PgSupport.reset_models!
    FullLab.new.run
  ensure
    ActiveRecord::Base.establish_connection(PgSupport.url_for(@pg_db))
    PgSupport.reset_models!
  end

  def answers(lab)
    ids = lab.ids
    lab.results.sort.to_h do |n, data|
      [n, data.to_h { |k, v| [k, map_id(ids, k, v)] }]
    end
  end

  def map_id(ids, key, value)
    return value.map { |x| map_id(ids, key.sub(/s\z/, "_id"), x) } if value.is_a?(Array) && key == "line_ids"
    return value unless value.is_a?(Integer)
    field = ids.key?(key) ? key : nil
    field ? ids[field].fetch(value, "?#{key}") : value
  end

  def test_pg01_ex007_matches_document_and_sqlite
    pg = FullLab.new.run
    assert_equal [28, 78], [pg.tables.size, pg.tables.values.sum]
    assert_equal [11, 14], [WorkEvent.count, StockLedger.count]
    assert_equal BigDecimal("10"), BigDecimal(VAvailability.first.raw_available.to_s)
    assert_equal BigDecimal("10"), StockSlice.sum(:on_hand_qty)
    assert_clean_views(PgSupport::INVARIANT_VIEWS - ["v_auth_errors"])
    DIAGNOSTIC.each { |f| @db.raw_connection.exec(File.read(File.join(PgBundle::ROOT, "db", "#{f}.sql"), encoding: "UTF-8")) }
    checks = File.read(File.join(PgBundle::ROOT, "db", "14_event_checks.sql")).gsub(/--.*$/, "").split(";").map(&:strip).reject(&:empty?)
    checks.each_with_index { |sql, i| assert_empty @db.select_rows(sql), "14_event_checks query #{i + 1}" }
    pg_state = [pg.normalized, pg.trace, answers(pg)]
    sq = sqlite_run
    assert_equal [28, 78], [sq.tables.size, sq.tables.values.sum]
    assert_equal sq.normalized, pg_state[0], "normalized EX-007 tables differ between SQLite and PostgreSQL"
    assert_equal sq.trace, pg_state[1], "per-step summary differs"
    assert_equal answers(sq), pg_state[2], "engine answers differ by business key"
    puts "\nPG-01 PASS PostgreSQL EX-007: 28 tables, 78 rows, 20 steps, equal to SQLite by business key"
  end
end
