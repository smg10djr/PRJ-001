module Wms
  class QuantityReport
    attr_reader :rows, :monthly, :installed

    def self.read(first)
      db = Sql.conn
      return [new(first), []] unless BusinessEngine::QuantityClose.enabled?(db)

      db.transaction(isolation: :repeatable_read) do
        report = new(first)
        [report, report.balances(first)]
      end
    end

    def initialize(first)
      @installed = BusinessEngine::QuantityClose.enabled?(Sql.conn)
      BusinessEngine::QuantityClose.new(Sql.conn).verify_report!(first) if installed
      @rows = if installed
                Sql.all(<<~SQL, first, first.end_of_month)
                  SELECT business_day, day_verified_at, month_verified_at, day_rows
                  FROM be_period WHERE business_day BETWEEN ? AND ? ORDER BY business_day DESC
                SQL
              else
                Sql.all("SELECT business_day FROM be_period WHERE business_day BETWEEN ? AND ? ORDER BY business_day DESC", first, first.end_of_month)
              end
      @monthly = rows.first&.dig(:month_verified_at)
      # The preview is a net movement per base unit. Internal transfers cancel out.
      changes = Sql.all(<<~SQL, first, first.end_of_month).group_by { |r| r[:day].to_s }
        SELECT e.effective_date AS day,p.base_uom AS unit,ROUND(SUM(l.on_hand_delta),3) AS qty
        FROM work_event e JOIN stock_ledger l ON e.event_id=l.event_id
        JOIN stock_slice s ON s.slice_id=l.slice_id JOIN product p ON p.product_id=s.product_id
        WHERE e.effective_date BETWEEN ? AND ? GROUP BY e.effective_date,p.base_uom ORDER BY p.base_uom
      SQL
      rows.each do |row|
        day = row[:business_day].to_s
        row[:change] = changes.fetch(day, []).map { |r| "#{Qty.short(r[:qty])} #{r[:unit] || '단위 미등록'}" }.join(" · ").presence || "변동 없음"
        row[:state] = row[:day_verified_at] ? "확정 · #{row[:day_rows]}구획" : "미확정"
      end
    end

    def balances(first)
      return [] unless monthly

      Sql.all(<<~SQL, first)
        SELECT p.base_uom AS unit,SUM(m.opening_qty) AS opening,SUM(m.receipt_qty) AS received,
               SUM(m.shipment_qty) AS shipped,SUM(m.adjust_in_qty-m.adjust_out_qty) AS adjustment,
               SUM(m.closing_qty) AS closing
        FROM stock_monthly m JOIN stock_slice s USING(slice_id) JOIN product p USING(product_id)
        WHERE business_ym=? GROUP BY p.base_uom ORDER BY p.base_uom
      SQL
      .map { |row| row.transform_values { |value| value.is_a?(Numeric) ? Qty.short(value) : value } }
    end
  end
end
