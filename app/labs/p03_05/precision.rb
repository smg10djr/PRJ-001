# SQLite experiment only. Run from app/prj001: LANG=C.UTF-8 ruby ../labs/p03_05/precision.rb
# Replays EX-007 through the real Actions with every *_qty input transformed,
# then compares the existing SQL checks (exact) with 3-decimal rounded checks.
require_relative "../../prj001/test/full_setup"

class ScaledLab < FullLab
  def initialize(transform)
    super()
    @transform=transform
  end

  def scale(v)
    case v
    when Hash then v.to_h{|k,x| [k,k.to_s.end_with?("_qty") ? @transform.call(BigDecimal(x.to_s)).to_s("F") : scale(x)]}
    when Array then v.map{|x| scale(x)}
    else v
    end
  end

  def issue(code,input) = super(code,scale(input))
end

class PrecisionAudit
  include FullSetup
  include BusinessEngine
  EXACT_VIEWS=%w[v_invariant_errors v_ship_errors v_inbound_errors v_restriction_errors].freeze

  # Same rules as R1~R4, ISSUED and ARRIVED_QTY, compared after rounding to 3 decimals.
  ROUNDED=<<~SQL
    SELECT 'R1',s.slice_id FROM stock_slice s LEFT JOIN (SELECT slice_id,SUM(on_hand_delta) q FROM stock_ledger GROUP BY slice_id) x ON x.slice_id=s.slice_id WHERE ROUND(s.on_hand_qty-COALESCE(x.q,0),3)<>0
    UNION ALL SELECT 'R2',s.slice_id FROM stock_slice s LEFT JOIN (SELECT slice_id,SUM(open_qty) q FROM stock_commitment WHERE slice_id IS NOT NULL GROUP BY slice_id) x ON x.slice_id=s.slice_id WHERE ROUND(s.allocated_qty-COALESCE(x.q,0),3)<>0
    UNION ALL SELECT 'R3',c.commitment_id FROM stock_commitment c LEFT JOIN (SELECT commitment_id,SUM(commitment_delta) q FROM stock_ledger GROUP BY commitment_id) x ON x.commitment_id=c.commitment_id WHERE ROUND(c.open_qty-COALESCE(x.q,0),3)<>0
    UNION ALL SELECT 'R4',c.product_id FROM stock_avail_ctrl c LEFT JOIN (SELECT warehouse_id,owner_id,product_id,SUM(open_qty) q FROM stock_commitment WHERE commitment_stage='UNALLOCATED' GROUP BY 1,2,3) x USING(warehouse_id,owner_id,product_id) WHERE ROUND(c.unalloc_reserved_qty-COALESCE(x.q,0),3)<>0
    UNION ALL SELECT 'ISSUED',o.outbound_line_id FROM outbound_line o LEFT JOIN (SELECT outbound_line_id,SUM(ship_qty) q FROM shipment_line GROUP BY 1) s ON s.outbound_line_id=o.outbound_line_id WHERE ROUND(o.issued_qty-COALESCE(s.q,0),3)<>0
    UNION ALL SELECT 'ARRIVED',a.arrival_line_id FROM arrival_line a LEFT JOIN (SELECT arrival_line_id,SUM(qty) q FROM custody_movement WHERE move_type='ARRIVAL' GROUP BY 1) m ON m.arrival_line_id=a.arrival_line_id WHERE ROUND(COALESCE(m.q,0)-a.arrived_base_qty,3)<>0
  SQL

  def exact_errors
    EXACT_VIEWS.flat_map{|v| @db.select_rows("SELECT rule_code,entity_id FROM #{v}").map{|r,id| "#{r}:#{id.to_i}"}}
  end

  def rounded_errors = @db.select_rows(ROUNDED).map{|r,id| "#{r}:#{id.to_i}"}

  # EX-007 STEP 20 balances: S1..S3 on hand, hold-free total, issued.
  def balances
    hand=StockSlice.order(:slice_id).pluck(:on_hand_qty)
    raw=@db.select_values("SELECT on_hand_qty FROM stock_slice ORDER BY slice_id")
    [hand,raw,OutboundLine.sum(:issued_qty)]
  end

  def replay(name,transform)
    boot_lab
    lab=ScaledLab.new(transform)
    failed=nil
    flagged_exact=[]
    flagged_round=[]
    (1..20).each do |n|
      begin
        lab.results[n]=lab.execute_step(n)
      rescue => e
        failed="STEP #{n} #{e.message[0,60]}"
        break
      end
      ex=exact_errors
      ro=rounded_errors
      flagged_exact << "#{n}:#{ex.join(',')}" unless ex.empty?
      flagged_round << "#{n}:#{ro.join(',')}" unless ro.empty?
    end
    hand,raw,issued=balances
    want=[0,10,0].map{|v| transform.call(BigDecimal(v))}
    {name:name,failed:failed,exact:flagged_exact,rounded:flagged_round,
     hand:hand.map{|v| v.to_s("F")},raw:raw,want:want.map{|v| v.to_s("F")},
     issued:issued.to_s("F"),exact_final:hand==want && issued==transform.call(BigDecimal(80))}
  end

  def storage
    boot_lab
    %w[0.001 0.1 0.3 123456789.123 999999999999.999 1000000000000.001 9007199254740.991 9999999999999.999 99999999999999.999 999999999999999.999].map do |v|
      StockSlice.where(slice_id:1).update_all(on_hand_qty:BigDecimal(v))
      type,raw=@db.select_rows("SELECT typeof(on_hand_qty),printf('%.3f',on_hand_qty) FROM stock_slice WHERE slice_id=1").first
      read=StockSlice.find(1).on_hand_qty
      [v,type,raw,read.to_s("F"),read==BigDecimal(v)]
    end
  end

  # Integer milli-units: the same ledger sequences, exact in 64-bit integers.
  def integer_units
    boot_lab
    @db.execute("CREATE TABLE lab_milli(slice_id integer, delta integer NOT NULL)")
    @db.execute("INSERT INTO lab_milli VALUES (1,300),(1,-100),(1,-200),(2,100),(2,200),(3,999999999999999999),(3,-1)")
    sums=@db.select_rows("SELECT slice_id,SUM(delta),typeof(SUM(delta)) FROM lab_milli GROUP BY slice_id ORDER BY 1")
    overflow=begin
      @db.select_value("SELECT SUM(delta) FROM (SELECT 9223372036854775807 delta UNION ALL SELECT 1)")
      "no error"
    rescue ActiveRecord::StatementInvalid => e
      e.message[/integer overflow/] || e.message[0,40]
    end
    real=@db.select_rows("SELECT SUM(x),ROUND(SUM(x),3) FROM (SELECT 0.3 x UNION ALL SELECT -0.1 UNION ALL SELECT -0.2)").first
    [sums,overflow,real]
  end

  def run
    puts "SQLite #{(boot_lab; @db.select_value('select sqlite_version()'))}, Ruby #{RUBY_VERSION}, AR #{ActiveRecord::VERSION::STRING}"
    puts "\n# storage: input | typeof | stored | AR read | exact"
    storage.each{|r| puts r.join(" | ")}
    puts "\n# EX-007 replay"
    cases=[
      ["integer x1",->(q){q}],
      ["milli /1000",->(q){q/1000}],
      ["x0.037",->(q){q*BigDecimal("0.037")}],
      ["large x1e11 + q/1000",->(q){q*10**11+q/1000}]
    ]
    results=cases.map{|name,t| replay(name,t)}
    # Candidate R: read the availability view as a 3-decimal BigDecimal. Lab-only prepend.
    BusinessEngine::Executor.prepend(Module.new{ def available = BigDecimal(super.to_s).round(3) })
    results+=[
      ["R: milli /1000",->(q){q/1000}],
      ["R: x0.037",->(q){q*BigDecimal("0.037")}],
      ["R: x1e9 + q/1000 (12 integer digits)",->(q){q*10**9+q/1000}],
      ["R: large x1e11 + q/1000",->(q){q*10**11+q/1000}]
    ].map{|name,t| replay(name,t)}
    results.each do |r|
      puts "## #{r[:name]}"
      puts "failed: #{r[:failed]||'none'}"
      puts "exact checks flagged: #{r[:exact].empty? ? 'none' : r[:exact].join(' | ')}"
      puts "rounded checks flagged: #{r[:rounded].empty? ? 'none' : r[:rounded].join(' | ')}"
      puts "final S1..S3 #{r[:hand].inspect} raw #{r[:raw].inspect} want #{r[:want].inspect} issued #{r[:issued]} exact_final=#{r[:exact_final]}"
    end
    # After ADR-DEV-005 (engine applies R). Pre-fix outcomes (STEP 10 RIGHTS, STEP 4 LEGS)
    # reproduce on commit 0001f50, recorded in docs/50-results/PRJ-001-P03-05-result.md.
    expect=Hash.new(nil).merge("large x1e11 + q/1000"=>"STEP 1 PRECISION","R: large x1e11 + q/1000"=>"STEP 1 PRECISION")
    results.each do |r|
      want=expect[r[:name]]
      ok=want ? r[:failed]&.start_with?(want) : (r[:failed].nil? && r[:rounded].empty? && r[:exact_final])
      raise "unexpected #{r[:name]}: #{r[:failed].inspect}" unless ok
    end
    s=storage.to_h{|v,_,_,_,exact| [v,exact]}
    raise "storage bound" unless s["999999999999.999"] && s["1000000000000.001"] && !s["9007199254740.991"] && !s["9999999999999.999"]
    sums,overflow,real=integer_units
    raise "integer units" unless sums.map{|r| r[1]}==[0,300,999999999999999998] && overflow=="integer overflow" && real[0]!=0
    puts "\n# integer milli-units"
    puts "sums #{sums.inspect}; overflow: #{overflow}; REAL 0.3-0.1-0.2 = #{real.inspect}"
    puts "PASS all expectations"
  end
end

PrecisionAudit.new.run
