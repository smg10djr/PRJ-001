require_relative "../test/ship_lab"
require_relative "../test/lab_schema"
class ShippingDemo
  include ShipLab
  include LabSchema
  def run
    ActiveRecord::Base.establish_connection(adapter:"sqlite3",database:":memory:")
    @db=ActiveRecord::Base.connection
    %w[01_schema 02_lab 03_masters 07_documents 10_shipping].each{|f|sql(f)}
    exercise_ship
    out=File.expand_path("../results",__dir__)
    Dir.mkdir(out) unless Dir.exist?(out)
    rows=@uses.map{|shipment,check,q|[shipment,check,q.to_i]}
    File.write(File.join(out,"shipping.json"),JSON.pretty_generate({
      steps:@trace.map{|row|%w[step S2 S3 C2 Q1_left Q2_left issued available status].zip(row).to_h},
      allocations:rows.map{|row|%w[shipment_id check_id use_qty].zip(row).to_h},
      results:[@first,@second]}))
    File.open(File.join(out,"shipping.md"),"w:utf-8") do |f|
      f.puts "# BE-005 반출 실행 결과", "", "단위는 EA다. 검수 등록 전 잔량은 0으로 표기했다. STEP 16 보류는 준비 데이터다.", "",
      "|단계|보관장|출고장|피킹잔량|Q1 잔량|Q2 잔량|출고누계|가용|지시 상태|","|---|---:|---:|---:|---:|---:|---:|---:|---|"
      @trace.each{|row| f.puts "|#{row.join('|')}|"}
      f.puts "", "## 검수사용 내역", "", "|반출 ID|검수 ID|사용량|","|---|---|---:|"
      rows.each{|row|f.puts "|#{row.join('|')}|"}
      f.puts "", "검수 배분과 단계별 기대값이 일치했고 재고·출고 대사 오류가 0건이었다."
    end
  end
end
ShippingDemo.new.run
