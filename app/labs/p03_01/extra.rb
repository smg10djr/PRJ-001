require_relative "../../prj001/test/full_setup"
require_relative "install"

class Extra
  include FullSetup
  include BusinessEngine
  def snap
    @db.tables.sort.to_h{|t| [t,@db.select_rows("select * from #{@db.quote_table_name(t)} order by rowid")]}
  end
  def unchanged(reason)
    before=snap
    begin
      yield
      raise "failure required"
    rescue RuntimeError,ActiveRecord::RecordNotFound,ActiveRecord::StatementInvalid => error
      raise unless error.message.match?(reason)
    end
    raise "partial changes" unless snap==before
  end
  def run
    boot_lab
    Integrity.check!(@db)
    @lab.run(3)
    @db.execute("delete from stock_slice")
    @db.execute("delete from stock_avail_ctrl")
    unchanged(/StockAvailCtrl/){@lab.execute_step(4)}
    puts 'PASS missing K: failed closed and rolled back'
    @db.execute("insert into stock_avail_ctrl values(1,1,1,0)")
    hook=lambda do |*args|
      raise "INJECT_AFTER_LEG" if args.last[:sql].match?(/insert into "?stock_ledger"?/i)
    end
    unchanged(/INJECT_AFTER_LEG/) do
      ActiveSupport::Notifications.subscribed(hook,"sql.active_record") { @lab.execute_step(4) }
    end
    @lab.execute_step(4)
    raise "retry" unless [StockLedger.count,WorkEvent.count,StockSlice.sum(:on_hand_qty)]==[1,1,90]
    puts "PASS rollback after ledger insert, retry once with same request key"
    boot_lab
    Integrity.baseline!(@db)
    @lab.run(11)
    @db.execute("insert into stock_commitment select 91001,outbound_line_id,warehouse_id,owner_id,product_id,null,'UNALLOCATED',0 from stock_commitment where slice_id is null")
    begin
      Integrity.install(@db)
      raise "expected reject"
    rescue RuntimeError => error
      raise unless error.message.include?("DUP_POOL")
    end
    puts 'PASS existing duplicate reserve pool rejected'
    boot_lab
    Integrity.baseline!(@db)
    @db.execute("create index p03_active_hold on stock_hold(hold_id)")
    begin
      Integrity.install(@db)
      raise "expected error"
    rescue SQLite3::SQLException => e
      raise unless e.message.include?("already exists")
    end
    raise "partial DDL" unless @db.select_values("select name from sqlite_master where name like 'p03_%'")==['p03_active_hold']
    puts 'PASS injected DDL conflict, previously created indexes rolled back'
    boot_lab
    Integrity.check!(@db)
    @lab.run
    prior=snap
    @db.transaction do
      @db.raw_connection.execute_batch(File.read(File.join(__dir__,'down.sql')))
    end
    raise 'objects remain' unless @db.select_value("select count(*) from sqlite_master where name like 'p03_%'")==0
    raise 'data changed' unless snap==prior
    puts 'PASS down migration keeps EX-007 data'
  end
end
Extra.new.run
