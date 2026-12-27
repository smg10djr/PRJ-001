module BusinessEngine
  # SV-07. Only installed on a fresh PG19 database with a verified zero starting balance.
  class QuantityClose
    def self.enabled?(db)
      db.adapter_name == "PostgreSQL" && BePeriod.column_names.include?("day_rev")
    end

    def self.install!(db)
      raise "PostgreSQL 19 required" unless db.adapter_name == "PostgreSQL" && db.database_version.to_i / 10_000 == 19
      db.transaction do
        db.execute("LOCK TABLE be_period, work_event, stock_slice IN ACCESS EXCLUSIVE MODE")
        raise "Zero opening balance required" if db.select_value(<<~SQL)
          SELECT 1 WHERE EXISTS (SELECT 1 FROM work_event)
            OR EXISTS (SELECT 1 FROM stock_slice WHERE on_hand_qty<>0 OR allocated_qty<>0)
            OR EXISTS (SELECT 1 FROM be_period WHERE status<>'OPEN')
            OR EXISTS (SELECT 1 FROM v_invariant_errors)
        SQL
        first = BePeriod.minimum(:business_day)&.to_date
        raise "No business day" unless first
        # Only an untouched zero-balance database reaches this point.
        (first.beginning_of_month...first).each { |day| BePeriod.create!(business_day: day, status: "OPEN") }
        db.raw_connection.exec(File.read(File.expand_path("../db_pg/20_quantities.sql", __dir__)))
        db.execute("UPDATE stock_slice SET first_business_day=(SELECT min(business_day) FROM be_period)")
        db.execute("ALTER TABLE stock_slice ALTER COLUMN first_business_day SET NOT NULL")
      end
      [BePeriod, StockSlice].each(&:reset_column_information)
    end

    def initialize(db)
      @db = db
    end

    def day!(day)
      check!(@db.transaction_open?)
      previous = day - 1
      if BePeriod.minimum(:business_day).to_date < day
        verify!(previous, day.day == 1 ? :month : :day)
      end
      d = @db.quote(day)
      # A single statement reads future deltas and current balances in the same snapshot.
      @db.execute(<<~SQL)
        INSERT INTO stock_daily
        WITH legs AS (
          SELECT l.slice_id, e.effective_date, e.event_type, l.on_hand_delta q, l.commitment_delta a,
                 0::numeric h, sum(l.on_hand_delta) OVER (PARTITION BY e.event_id,s.owner_id,s.product_id,s.warehouse_id) net
          FROM stock_ledger l JOIN work_event e USING(event_id) JOIN stock_slice s USING(slice_id)
          WHERE e.effective_date>=#{d}
          UNION ALL
          SELECT h.slice_id,e.effective_date,e.event_type,0,0,e.hold_qty_delta,0
          FROM work_event e JOIN stock_hold h USING(hold_id) WHERE e.effective_date>=#{d}
        ), changes AS (
          SELECT *, effective_date=#{d} AS today,
            event_type IN ('PUTAWAY','PICK','PICK_RETURN','CHECK_DISPOSE') AND net=0 AS moved
          FROM legs
        ), totals AS (
          SELECT slice_id,
            sum(CASE WHEN today AND event_type='RECEIPT' AND q>0 THEN q ELSE 0 END) receipt,
            sum(CASE WHEN today AND event_type='SHIP' AND q<0 THEN -q ELSE 0 END) shipment,
            sum(CASE WHEN today AND moved AND q>0 THEN q ELSE 0 END) mi,
            sum(CASE WHEN today AND moved AND q<0 THEN -q ELSE 0 END) mo,
            sum(CASE WHEN today AND q<0 AND NOT moved AND event_type IN ('ADJUST_OUT','SHORTAGE_COUNT','CHECK_DISPOSE') THEN -q ELSE 0 END) loss,
            sum(CASE WHEN today THEN q ELSE 0 END) dq,
            sum(CASE WHEN today THEN a ELSE 0 END) da,
            sum(CASE WHEN today THEN h ELSE 0 END) dh,
            sum(CASE WHEN NOT today THEN q ELSE 0 END) fq,
            sum(CASE WHEN NOT today THEN a ELSE 0 END) fa,
            sum(CASE WHEN NOT today THEN h ELSE 0 END) fh,
            bool_or(today AND q<>0 AND NOT (moved OR (event_type='RECEIPT' AND q>0)
              OR (event_type IN ('SHIP','ADJUST_OUT','SHORTAGE_COUNT','CHECK_DISPOSE') AND q<0))) AS invalid
          FROM changes GROUP BY slice_id HAVING bool_or(today)
        )
        SELECT #{d},t.slice_id,
          CASE WHEN NOT invalid AND s.first_business_day<=#{d}
            AND s.on_hand_qty-fq=coalesce(b.closing_qty,0)+dq
            AND s.allocated_qty-fa=coalesce(b.allocated_qty,0)+da
            AND coalesce(v.hold_qty,0)-fh=coalesce(b.hold_qty,0)+dh
            THEN coalesce(b.closing_qty,0) ELSE -1 END,
          receipt,shipment,mi,mo,0,loss,s.on_hand_qty-fq,s.allocated_qty-fa,coalesce(v.hold_qty,0)-fh,1
        FROM totals t JOIN stock_slice s USING(slice_id) LEFT JOIN v_hold_sum v USING(slice_id)
        LEFT JOIN LATERAL (
          SELECT closing_qty,allocated_qty,hold_qty FROM stock_daily
          WHERE slice_id=t.slice_id AND business_day<#{d} ORDER BY business_day DESC LIMIT 1
        ) b ON true
      SQL
      stamp!(day, :day)
    end

    def month!(last)
      check!(last == last.end_of_month && @db.transaction_open?)
      row = BePeriod.lock.find_by(business_day: last)
      check!(row&.status == "CLOSED")
      first = last.beginning_of_month
      verify!(first - 1, :month) if BePeriod.minimum(:business_day).to_date < first
      (first..last).each { |date| verify!(date, :day) }
      if row.month_verified_at
        verify!(last, :month)
        return :verified
      end

      @db.execute(<<~SQL)
        INSERT INTO stock_monthly
        WITH flow AS (
          SELECT slice_id,sum(receipt_qty) r,sum(shipment_qty) s,sum(move_in_qty) mi,sum(move_out_qty) mo,
                 sum(adjust_in_qty) ai,sum(adjust_out_qty) ao,max(business_day) latest
          FROM stock_daily WHERE business_day BETWEEN #{@db.quote(first)} AND #{@db.quote(last)} GROUP BY slice_id
        )
        SELECT #{@db.quote(first)},s.slice_id,
          CASE WHEN s.first_business_day<#{@db.quote(first)} THEN p.closing_qty ELSE 0 END,
          coalesce(f.r,0),coalesce(f.s,0),coalesce(mi,0),coalesce(mo,0),coalesce(ai,0),coalesce(ao,0),
          coalesce(d.closing_qty,p.closing_qty,0),coalesce(d.allocated_qty,p.allocated_qty,0),
          coalesce(d.hold_qty,p.hold_qty,0),1
        FROM stock_slice s LEFT JOIN flow f USING(slice_id)
        LEFT JOIN stock_daily d ON d.slice_id=s.slice_id AND d.business_day=f.latest
        LEFT JOIN stock_monthly p ON p.slice_id=s.slice_id AND p.business_ym=#{@db.quote(first.prev_month)}
        WHERE s.first_business_day<=#{@db.quote(last)}
      SQL
      stamp!(last, :month)
    end

    def verify_report!(first)
      BePeriod.where(business_day: first..first.end_of_month, status: "CLOSED").order(:business_day).each do |period|
        date = period.business_day.to_date
        verify!(date, :day)
        verify!(date, :month) if period.month_verified_at
      end
    end

    private

    def check!(ok)
      raise Error, "STOCK_MISMATCH" unless ok
    end

    def fingerprint(date, kind)
      table, key, value = kind == :day ? ["stock_daily", "business_day", date] : ["stock_monthly", "business_ym", date.beginning_of_month]
      # Fixed-size aggregate, including an unambiguous empty period.
      @db.select_one(<<~SQL)
        SELECT count(*) AS n, md5(coalesce(bit_xor(hash_record_extended(t,0)),0)::text || '/' ||
          coalesce(bit_xor(hash_record_extended(t,1)),0)::text) AS digest
        FROM #{table} t WHERE #{key}=#{@db.quote(value)}
      SQL
    end

    def verify!(date, kind)
      result = fingerprint(date, kind)
      check!(@db.select_value(<<~SQL))
        SELECT 1 FROM be_period WHERE business_day=#{@db.quote(date)} AND status='CLOSED'
          AND #{kind}_rows=#{result["n"]} AND #{kind}_rev=1 AND #{kind}_digest=decode('#{result["digest"]}','hex')
      SQL
    end

    def stamp!(date, kind)
      result = fingerprint(date, kind)
      check!(@db.update(<<~SQL) == 1)
        UPDATE be_period SET #{kind}_rows=#{result["n"]},#{kind}_verified_at=clock_timestamp(),
          #{kind}_digest=decode('#{result["digest"]}','hex')
        WHERE business_day=#{@db.quote(date)} AND #{kind}_verified_at IS NULL
      SQL
    end
  end
end
