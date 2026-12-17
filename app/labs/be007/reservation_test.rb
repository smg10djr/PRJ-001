require "tmpdir"
require "timeout"
require "minitest/autorun"
require_relative "../../prj001/test/lab_schema"
require_relative "../../prj001/lib/business_engine"

class ReservationTest < Minitest::Test
  include LabSchema
  include BusinessEngine
  CASES = YAML.safe_load_file(File.join(__dir__, "../../prj001/test/ex007.yml"))
  class InjectedFailure < StandardError; end

  def setup
    @dir = Dir.mktmpdir("be007")
    ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: File.join(@dir,"lab.db"), pool: 4, timeout: 0)
    @db = ActiveRecord::Base.connection
    @db.execute("PRAGMA journal_mode=WAL")
    %w[01_schema 02_lab 03_seed].each { |f| sql(f) }
    [4,7,8].each do |n|
      sql("04_bridge") if n==7
      row=CASES.fetch(n)
      invoke(row["code"],row["input"])
    end
    sql("06_order")
    @db.execute("INSERT INTO outbound_line(outbound_line_id,warehouse_id,owner_id,product_id,request_qty) VALUES(2,1,1,1,70)")
    @before = snapshot
    assert_equal 90, VAvailability.first.raw_available
  end

  def teardown
    raw=@db.raw_connection
    ActiveRecord::Base.connection_pool.disconnect!
    raw.close unless raw.closed? # Windows: disconnect! can leave the handle open after BusyException
    FileUtils.remove_entry(@dir)
  end

  def invoke(code,input)
    Executor.call(code,input,authorize: ->(_,scope){scope.values_at(:warehouse_id,:owner_id,:product_id)==[1,1,1]})
  end

  def reserve(id,qty)
    invoke("STOCK_RESERVE", CASES[10]["input"].merge("outbound_line_id"=>id,"reserve_qty"=>qty,
      "request_key"=>"BE007-R#{id}", "source_id"=>"BE007-S#{id}"))
  end

  def snapshot
    @db.tables.sort.to_h { |t| [t,@db.select_rows("SELECT * FROM #{@db.quote_table_name(t)} ORDER BY rowid")] }
  end

  def check_winner(id,qty)
    assert_equal [[id,qty]],StockCommitment.pluck(:outbound_line_id,:open_qty)
    assert_equal [90,qty,90-qty], [StockSlice.find(2).on_hand_qty,StockAvailCtrl.first.unalloc_reserved_qty,VAvailability.first.raw_available]
    assert_equal [4,4,6,qty], [CommandReceipt.count,WorkEvent.count,StockLedger.count,StockLedger.sum(:commitment_delta)]
    assert_empty @db.select_rows("SELECT * FROM v_invariant_errors")
  end

  def test_b_first
    reserve(2,70)
    prior=snapshot
    assert_equal "AVAILABLE",assert_raises(BusinessEngine::Error){ reserve(1,80) }.message
    assert_equal prior,snapshot
    check_winner(2,70)
  end

  def test_replay_and_conflict
    result=reserve(1,80)
    prior=snapshot
    assert_equal result,reserve(1,80)
    assert_equal "REQUEST_CONFLICT",assert_raises(BusinessEngine::Error){ reserve(1,79) }.message
    assert_equal prior,snapshot
    check_winner(1,80)
  end

  def test_delta_alone_cannot_detect_a_prior_balance_error
    # Project a one-unit error without modifying the engine's current stock.
    before = StockSlice.find(2).on_hand_qty
    history = StockLedger.where(slice_id:2).sum(:on_hand_delta)
    assert_equal 90,history
    assert_equal history,before
    wrong_opening = before+1
    delta = -30
    observed = 61
    assert_equal observed,wrong_opening+delta
    refute_equal observed,history+delta
    assert_equal 1,observed-(history+delta)
  end

  def test_reservation_and_allocation_do_not_deduct_twice
    reserve(1,80)
    invoke("STOCK_ALLOCATE", CASES[11]["input"])
    assert_equal [90,80,0,10],[StockSlice.find(2).on_hand_qty,StockSlice.find(2).allocated_qty,
      StockAvailCtrl.first.unalloc_reserved_qty,VAvailability.first.raw_available]
    assert_equal [-80,80],StockLedger.order(:event_id,:leg_no).pluck(:commitment_delta).last(2)
    assert_empty @db.select_rows("SELECT * FROM v_invariant_errors")
  end

  def test_closed_day
    @db.execute("UPDATE be_period SET status='CLOSED'")
    prior=snapshot
    assert_equal "CLOSED",assert_raises(BusinessEngine::Error){reserve(1,80)}.message
    assert_equal prior,snapshot
  end

  # Pause only connection A, after its actual ledger INSERT but before COMMIT.
  def race(rollback:)
    ready,release=Queue.new,Queue.new
    worker=Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do |db|
        owner=Thread.current
        seen=false
        hook=lambda do |*args|
          next unless Thread.current==owner && !seen && args.last[:sql].match?(/INSERT INTO "?stock_ledger"?/i)
          seen=true
          ready << db.raw_connection.object_id
          Timeout.timeout(10){ release.pop }
          raise InjectedFailure if rollback
        end
        ActiveSupport::Notifications.subscribed(hook,"sql.active_record"){reserve(1,80)}
        :committed
      end
    rescue InjectedFailure
      :rolled_back
    rescue StandardError => e
      ready << e
      raise
    end
    begin
      marker=Timeout.timeout(10){ready.pop}
      raise marker if marker.is_a?(Exception)
      refute_equal @db.raw_connection.object_id,marker
      assert_equal @before,snapshot
      busy=assert_raises(ActiveRecord::StatementInvalid){reserve(2,70)}
      assert_kind_of SQLite3::BusyException,busy.cause
      refute @db.transaction_open?
    ensure
      release << true
      Timeout.timeout(12){worker.join}
    end
    assert_equal(rollback ? :rolled_back : :committed, worker.value)
  end

  def test_a_commits_b_retries
    race(rollback:false)
    prior=snapshot
    assert_equal "AVAILABLE",assert_raises(BusinessEngine::Error){reserve(2,70)}.message
    assert_equal prior,snapshot
    check_winner(1,80)
  end

  def test_a_rolls_back_b_retries
    race(rollback:true)
    assert_equal @before,snapshot
    reserve(2,70)
    check_winner(2,70)
  end
end
