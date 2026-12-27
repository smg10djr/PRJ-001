require_relative "quantity_close"

module BusinessEngine
  # 업무일 열기·마감 (ADR-DEV-026). 현재 업무일은 열린 날 중 가장 이른 날이다. be_period 의 상태만 바꾸고 재고는 건드리지 않는다.
  # DAY_CLOSE: 현재 업무일을 닫는다. 다음 날이 없으면 연다. DAY_OPEN: 마지막 날 다음부터 지정한 날까지 차례로 연다.
  # 열린 날이 하나도 없을 때도 DAY_OPEN 으로 다시 시작할 수 있다.
  # 두 명령 모두 현재 업무일(없으면 마지막 날) 행을 먼저 잠그므로 진행 중인 재고 명령이 끝난 뒤에 상태를 다시 읽는다.
  class BusinessDays < Executor
    INPUTS={"DAY_CLOSE"=>%w[confirm_open_work expected_day request_key],"DAY_OPEN"=>%w[open_until request_key]}.freeze
    VERSION=1
    MAX_AHEAD=31

    # 끝나지 않은 작업의 줄 수. 아직 예약하지 않은 출고 지시와 도착 전 예정은 시작하지 않은 일이라 세지 않는다.
    OPEN_WORK={
      "inbound"=>"SELECT count(*) FROM (SELECT arrival_line_id FROM custody_movement GROUP BY arrival_line_id " \
                 "HAVING ROUND(SUM(CASE WHEN move_type='ARRIVAL' THEN qty ELSE -qty END),3)>0) x",
      "dock"=>"SELECT count(*) FROM stock_slice s JOIN location l ON l.location_id=s.location_id " \
              "WHERE l.location_type='RECEIVING' AND s.on_hand_qty>0",
      "outbound"=>"SELECT count(DISTINCT outbound_line_id) FROM stock_commitment WHERE open_qty>0"
    }.freeze

    SCOPES="SELECT warehouse_id, owner_id FROM stock_avail_ctrl UNION SELECT warehouse_id, owner_id FROM inbound_order " \
           "UNION SELECT a.warehouse_id, l.owner_id FROM arrival a JOIN arrival_line l ON l.arrival_id=a.arrival_id ORDER BY 1, 2".freeze

    # Both day and month close serialize on the same period row.
    def self.lock_period(day)
      BePeriod.lock.find_by(business_day: day)
    end

    def self.current_day
      ActiveRecord::Base.uncached { BePeriod.where(status:"OPEN").minimum(:business_day)&.to_s }
    end

    def self.open_work
      ActiveRecord::Base.uncached { OPEN_WORK.transform_values{|sql| ActiveRecord::Base.connection.select_value(sql).to_i} }
    end

    # 업무일은 모든 창고·화주에 공통이라, 재고 기준정보나 입고 문서가 있는 모든 쌍에서 권한이 있어야 한다.
    # 출고 지시는 재고 기준정보가 있어야 등록되므로 따로 보지 않는다.
    def self.scopes
      ActiveRecord::Base.uncached { ActiveRecord::Base.connection.select_rows(SCOPES) }
        .map{|warehouse,owner| {warehouse_id:warehouse.to_i,owner_id:owner.to_i}}
    end

    def run(code,input,authorize,*)
      @policy=ExecutionPolicy.wrap(authorize)
      @code=code
      guard(input.is_a?(Hash) && input.size==INPUTS.fetch(code).size && input.stringify_keys.keys.sort==INPUTS.fetch(code),"FIELDS")
      @i=input.stringify_keys
      guard(@i["request_key"].is_a?(String) && /\A[A-Za-z0-9_-]{1,100}\z/.match?(@i["request_key"]),"KEY")
      @day=parse_day(@i[code=="DAY_CLOSE" ? "expected_day" : "open_until"])
      # 사용자가 확인한 남은 작업 건수. 확인한 뒤 늘었으면 다시 확인받는다.
      guard(@i["confirm_open_work"].is_a?(Integer) && @i["confirm_open_work"]>=0,"FIELDS") if code=="DAY_CLOSE"
      @key={source_system:"WMS",request_key:@i["request_key"]}
      @hash=digest([code,VERSION,@i.except("request_key").sort])
      @db=ActiveRecord::Base.connection
      guard(!@db.transaction_open?,"OUTER_TRANSACTION")
      guard(BusinessEngine.lab_database?(@db),"UNSUPPORTED_LAB_DATABASE")
      ActiveRecord::Base.uncached do
        scopes=self.class.scopes
        guard(scopes.any? && scopes.all?{|scope| @policy.call(code,scope)==true},"DENIED")
        transact(scopes)
      end
    end

    private

    def transact(scopes)
      # 성공 감사 행에는 첫 쌍이 남는다. 그 쌍을 결과에도 남겨, 나중에 쌍이 늘어도 재전송을 같은 쌍으로 대조한다.
      # 모든 쌍의 권한은 begin_attempt! 가 다시 본다.
      first=scopes.first(1)
      ActiveRecord::Base.transaction do
        @policy.begin_attempt!(@code,:command,scopes)
        if (existing=CommandReceipt.find_by(@key))
          @policy.authorize_replay!(:command,existing,recorded_scope(existing) || first)
          result=replay(existing)
          @policy.record_replay!(:command,existing)
          next result
        end
        receipt=CommandReceipt.create!(**@key,command_id:uid,payload_hash:@hash)
        today=lock_day
        result=(@code=="DAY_CLOSE" ? close(today) : open(today)).merge("scenario"=>@code,"version"=>VERSION,"audit_scope"=>first.first.transform_keys(&:to_s))
        receipt.update!(result_data:JSON.generate(result))
        @policy.record_success!(:command,receipt.reload,scopes)
        result
      end
    rescue ActiveRecord::RecordNotUnique
      replayed=replay_after_conflict(CommandReceipt,:command,first)
      raise unless replayed
      replayed
    end

    def recorded_scope(receipt)
      scope=JSON.parse(receipt.result_data || "{}")["audit_scope"]
      [scope.transform_keys(&:to_sym)] if scope
    end

    # 기다리는 동안 다른 사람이 마감했으면 잠근 뒤 읽은 상태가 OPEN 이 아니다.
    # 열린 날이 없으면 nil 이다. DAY_OPEN 은 이때 마지막 날을 잠그고 다시 확인한다.
    def lock_day
      day=self.class.current_day
      guard(day || @code=="DAY_OPEN","PERIOD_MISSING")
      row=self.class.lock_period(day || BePeriod.maximum(:business_day))
      guard(day ? row.status=="OPEN" : self.class.current_day.nil?,"DAY_CHANGED")
      row.business_day.to_date if day
    end

    def close(today)
      guard(@day==today,"DAY_CHANGED")
      # 다시 열 수 없으므로 아직 오지 않은 날은 닫지 않는다.
      guard(today<=Date.current,"DAY_FUTURE")
      guard(@db.select_value("SELECT 1 FROM v_invariant_errors LIMIT 1").nil?,"STOCK_MISMATCH")
      work=self.class.open_work
      guard(work.values.sum<=@i["confirm_open_work"],"OPEN_WORK")
      guard(BePeriod.where(business_day:today,status:"OPEN").update_all(status:"CLOSED")==1,"DAY_CHANGED")
      QuantityClose.new(@db).day!(today) if QuantityClose.enabled?(@db)
      tomorrow=today+1
      # 다음 날이 이미 닫혀 있고 열린 날도 없으면 마지막 날의 다음 날을 연다. 열린 날이 0이 되지 않게 한다.
      tomorrow=BePeriod.maximum(:business_day).to_date+1 if BePeriod.exists?(business_day:tomorrow) && self.class.current_day.nil?
      BePeriod.create!(business_day:tomorrow,status:"OPEN") unless BePeriod.exists?(business_day:tomorrow)
      {"closed_day"=>today.iso8601,"current_day"=>self.class.current_day,"open_work"=>work}
    end

    def open(today)
      last=BePeriod.maximum(:business_day)&.to_date
      guard(last.nil? || @day>last,"DAY_ORDER")
      guard(@day<=[today,Date.current].compact.max+MAX_AHEAD,"DAY_RANGE")
      guard(last || @day>=Date.current-MAX_AHEAD,"DAY_RANGE")
      days=((last ? last+1 : @day)..@day).to_a
      guard(days.size<=MAX_AHEAD*2,"DAY_RANGE")
      days.each{|day| BePeriod.create!(business_day:day,status:"OPEN")}
      {"opened_from"=>days.first.iso8601,"opened_until"=>@day.iso8601,"current_day"=>self.class.current_day}
    rescue ActiveRecord::RecordNotUnique
      raise Error,"DAY_CHANGED" # 날이 하나도 없을 때 두 사람이 동시에 같은 날을 열었다
    end
  end
end
