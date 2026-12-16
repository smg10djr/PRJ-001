# frozen_string_literal: true
require_relative "../test/pick_lab"
require_relative "../test/lab_schema"
require "fileutils"

class Ex001
  include PickLab
  include LabSchema
  OUT = File.expand_path("../results",__dir__)

  def snapshot
    @db.tables.sort.to_h do |table|
      [table,@db.select_rows("SELECT * FROM #{@db.quote_table_name(table)} ORDER BY rowid")]
    end
  end

  def record(n,label)
    values=check_step(n)
    status=WarehouseTaskLine.find(@tl).status
    raise "task state" unless status==({12=>"READY",17=>"DONE"}[n] || "IN_PROGRESS")
    @rows << [n,label,*values,status]
  end

  def rollback(label, condition, n)
    before=snapshot
    @db.execute("CREATE TRIGGER fail_ex001 #{condition} BEGIN SELECT RAISE(ABORT,'EX001_TEST'); END")
    begin
      pick(n)
      raise "Expected test failure"
    rescue ActiveRecord::StatementInvalid => e
      raise unless e.message.include?("EX001_TEST")
    ensure
      @db.execute("DROP TRIGGER fail_ex001")
    end
    raise "Rollback mismatch" unless before==snapshot
    puts "ROLLBACK PASS #{label}"
    @checks << "STEP #{n} · #{label} 실패 후 전체 테이블 행 일치"
  end

  def run
    ActiveRecord::Base.establish_connection(adapter:"sqlite3",database:":memory:")
    @db=ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_masters 07_documents].each{|f|sql(f)}
    @rows=[]
    @checks=[]
    through_allocation
    new_pick
    record(12,"피킹지시 80")
    rollback("목적지 재고 갱신","BEFORE UPDATE ON stock_slice WHEN OLD.slice_id=3",13)
    rollback("두 번째 확보이력 저장","BEFORE INSERT ON stock_ledger WHEN NEW.leg_no=2 AND NEW.commitment_delta<>0",13)
    rollback("명령 완료","BEFORE UPDATE ON command_receipt WHEN NEW.result_data IS NOT NULL",13)
    a=pick
    record(13,"1차 피킹 50")
    original=snapshot
    raise "replay" unless pick==a && original==snapshot
    @checks << "동일한 첫 요청 재전송 후 결과 ID와 모든 행 일치"
    begin
      pick(17,pick_qty:31)
      raise "overpick accepted"
    rescue BusinessEngine::Error => e
      raise unless e.message=="TASK_LIMIT" && original==snapshot
      @checks << "잔량 30개에 31개 요청 시 TASK_LIMIT으로 거절, 모든 행 일치"
    end
    ship_fixture(a.fetch("commitment_id"))
    record(15,"반출 30 준비값")
    hold_fixture
    record(16,"보류 5 준비값")
    rollback("작업상세 갱신","BEFORE UPDATE ON warehouse_task_line",17)
    b=pick(17)
    record(17,"2차 피킹 30")
    raise "C2 changed" unless a["commitment_id"]==b["commitment_id"]
    @checks << "2차 피킹에서 기존 목적지 확보 ID #{b["commitment_id"]} 재사용"
    @journal=[a,b].flat_map do |res|
      e=WorkEvent.find(res["event_id"])
      stock=StockLedger.where(event_id:e.id).order(:leg_no).pluck(:leg_no,:slice_id,:commitment_id,:on_hand_delta)
      txn=VStockCommitmentTxn.where(event_id:e.id).order(:leg_no).pluck(:leg_no,:commitment_id,:qty_delta)
      raise "journal" unless stock.length==2 && stock.map{|l|l.values_at(0,2,3)}==txn
      stock.map{|seq,s,c,q|[e.source_key,e.id,seq,s,c,q.to_i,q.to_i]}
    end
    FileUtils.mkdir_p(OUT)
    File.write(File.join(OUT,"trace.json"),JSON.pretty_generate({
      steps:@rows.map{|row|%w[step label S2 S3 C1 C2 completed shipped hold available status].zip(row).to_h},
      journal:@journal.map{|row|%w[source_key event_id seq slice_id commitment_id stock_delta commitment_delta].zip(row).to_h},
      checks:@checks, results:[a,b]}))
    File.open(File.join(OUT,"PRJ-001-BE-004-EX-001-result.md"),"w:utf-8") do |f|
      f.puts "# BE-004-EX-001 복합 피킹 실행 결과", "", "메모리 SQLite 실습에서 전 단계 검산을 통과했다. 수량 단위는 EA다.", "",
        "## 1. 단계별 재고와 작업 실적", "",
        "|단계|업무|보관장|출고대기장|할당 잔량|피킹 잔량|완료 누계|출고 누계|보류|가용|상태|",
        "|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---|"
      @rows.each{|r| f.puts "|#{r.join('|')}|"}
      f.puts "", "두 번에 걸쳐 80개를 피킹했다. 중간에 30개가 출고되어 출고대기장에는 50개가 남았다. 보관장에 남은 10개 중 5개가 보류 상태다.", "",
        "## 2. 피킹 사건별 수불원장과 확보이력", "",
        "|원천키|사건 ID|순번|구획 ID|확보 ID|원장 증감|확보 증감|","|---|---:|---:|---:|---:|---:|---:|"
      @journal.each{|r| f.puts "|#{r.join('|')}|"}
      f.puts "", "두 사건 모두 출발과 도착 수량의 합계가 0이다. ID는 이번 실행에서 발급된 값이다.", "", "## 3. 장애 복구와 중복 방지", ""
      @checks.each{|c|f.puts "- PASS · #{c}"}
      f.puts "", "## 4. 검증 범위", "", "STEP 05와 09는 준비 데이터이며 14는 합격을 가정했다. 15와 16은 반출과 보류의 재고 효과를 실습 데이터로 반영했다. Oracle 19c의 실제 행 잠금과 동시 실행은 검증하지 않았다."
    end
    puts "PASS results/trace.json, results/PRJ-001-BE-004-EX-001-result.md"
  end
end
Ex001.new.run
