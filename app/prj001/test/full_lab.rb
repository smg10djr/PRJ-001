require_relative "pick_lab"
require_relative "reconcile"

class FullLab
  include PickLab
  include Reconcile
  attr_reader :trace,:results,:tables
  def initialize
    @f=YAML.safe_load_file(File.join(__dir__,"requests.yml"))
    @trace=[]
    @results={}
    @source=File.read(File.join(__dir__,"../docs/50-results/PRJ-001-EX-007-Full-Data-Simulation-v2.3.md"))
    @summary=@source.split("## 2.").first.lines.grep(/^\| \d+ \|/).map{|l| cells(l)}
    raise "Expected 21 rows per section" unless @summary.size==42
  end
  def execute_step(n)
    case n
    when 1
      issue("INBOUND_REGISTER",@f["plan"].merge("source_party_id"=>3))
    when 2
      @f["arrival"]["lines"].first["inbound_line_id"]=@results[1]["line_ids"].first
      issue("ARRIVAL_REGISTER",@f["arrival"])
    when 3
      @aid=@results[2]["line_ids"].first
      @f["inspection"]["lines"].first["arrival_line_id"]=@aid
      issue("INSPECTION_REGISTER",@f["inspection"])
    when 4
      step(4,arrival_line_id:@aid,inspection_id:@results[3]["line_ids"].first)
    when 5
      issue("CUSTODY_RETURN",{request_key:"EX007-05",warehouse_id:1,owner_id:1,
        lines:[{arrival_line_id:@aid,return_qty:10}]})
    when 6
      task("PUTAWAY",@results[4]["receipt_line_id"],[90],"TP1",1,2)
    when 7,8
      step(n,task_line_id:@results[6]["line_ids"].first)
    when 9
      issue("OUTBOUND_REGISTER",{request_key:"EX007-09",warehouse_id:1,owner_id:1,
        ship_to_party_id:2,ext_order_no:"SO1",split_no:1,lines:[{product_id:1,request_qty:80}]})
    when 10,11
      step(n,outbound_line_id:@results[9]["line_ids"].first)
    when 12
      task("PICK",@results[11]["commitment_id"],[80],"TK1",2,3)
    when 13,17
      step(n,task_line_id:@results[12]["line_ids"].first)
    when 14,18
      issue("OUTBOUND_CHECK",{request_key:"EX007-#{n}",warehouse_id:1,owner_id:1,
        lines:[{commitment_id:@results[13]["commitment_id"],pass_qty:n==14 ? 50 : 30,fail_qty:0}]})
    when 15,19
      step(n==15 ? "15_ship" : 19,outbound_line_id:@results[9]["line_ids"].first,commitment_id:@results[13]["commitment_id"])
    when 16
      issue("STOCK_HOLD",{request_key:"EX007-16",source_id:"E10",effective_date:"2026-12-15",
        slice_id:2,hold_qty:5,hold_reason:"RECALL_REVIEW"})
    when 20
      issue("RELEASE_HOLD",{request_key:"EX007-20",source_id:"E11",effective_date:"2026-12-15",hold_id:@results[16]["hold_id"]})
    end
  end
  def run(last=20)
    ((@trace.length)..last).each do |n|
      @results[n]=execute_step(n) if n>0
      compare_step(n)
    end
    @tables=compare_tables if last==20
    self
  end
end
