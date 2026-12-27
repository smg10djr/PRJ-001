module Wms
  # UI-DESIGN-06: 보류 화면의 목록(열린 보류)과 상세 패널. 창고·화주 한 쌍의 읽기 전용 조회이며 트랜잭션을 열지 않는다 (SQL-01).
  # 전표와 적용일은 그 보류의 HOLD 사건(ix_event_hold)에서 읽는다. 목록은 최신순 LIMIT 만큼이다 (SQL-02).
  # 해제된 보류는 목록에 없고, 방금 처리한 줄을 보이도록 상세만 열린다.
  module HoldBoardQuery
    LIMIT = 200
    HISTORY_LIMIT = 10

    SELECT = <<~SQL.freeze
      SELECT h.hold_id, h.slice_id, ROUND(h.hold_qty,3) AS hold_qty, h.hold_reason, h.released_at, s.product_id, s.location_id,
             ROUND(s.on_hand_qty,3) AS on_hand_qty, p.product_code, p.name AS product_name, e.source_key, e.effective_date
      FROM stock_hold h JOIN stock_slice s ON s.slice_id=h.slice_id JOIN product p ON p.product_id=s.product_id
      LEFT JOIN work_event e ON e.hold_id=h.hold_id AND e.event_type='HOLD'
      WHERE s.warehouse_id=? AND s.owner_id=?
    SQL

    ROWS_SQL = "#{SELECT} AND h.released_at IS NULL /*filter*/ ORDER BY h.hold_id DESC LIMIT ?".freeze

    HISTORY_SQL = <<~SQL.freeze
      SELECT event_type, hold_qty_delta, effective_date, source_key FROM work_event WHERE hold_id=? ORDER BY event_id DESC LIMIT ?
    SQL

    EVENT_NAMES = { "HOLD" => "보류", "RELEASE_HOLD" => "보류 해제" }.freeze
    FILTER_COLUMNS = { "doc" => %w[e.source_key], "location" => PlaceNames.sql("s.location_id"), "product" => %w[p.product_code p.name],
                       "q" => ["e.source_key", PlaceNames.sql("s.location_id"), "p.product_code", "p.name"], "reason" => "h.hold_reason" }.freeze

    module_function

    def rows(warehouse_id:, owner_id:, filters: {}, limit: LIMIT)
      where, binds = BoardFilter.where(filters, FILTER_COLUMNS)
      Sql.all(ROWS_SQL.sub("/*filter*/", where), warehouse_id, owner_id, *binds, limit).map { |r| line(r) }
    end

    # 한 보류의 상세. 이 창고·화주의 보류가 아니면 nil.
    def detail(warehouse_id:, owner_id:, line_id:)
      row = Sql.one("#{SELECT} AND h.hold_id=?", warehouse_id, owner_id, line_id)
      row && line(row)
    end

    def history(line_id:, limit: HISTORY_LIMIT)
      Sql.all(HISTORY_SQL, line_id, limit).map do |r|
        { verb: EVENT_NAMES.fetch(r[:event_type], r[:event_type]), qty: decimal(r[:hold_qty_delta]).abs, note: [r[:effective_date], doc(r[:source_key])].compact.join(", ") }
      end
    end

    def stock(warehouse_id:, owner_id:, product_id:) = InboundBoardQuery.stock(warehouse_id: warehouse_id, owner_id: owner_id, product_id: product_id)

    def line(r)
      released = !r[:released_at].nil?
      { line_id: r[:hold_id], slice_id: r[:slice_id], location_id: r[:location_id], product_id: r[:product_id], qty: decimal(r[:hold_qty]),
        on_hand: decimal(r[:on_hand_qty]), reason: r[:hold_reason], doc: doc(r[:source_key]) || "보류 #{r[:hold_id]}", date: r[:effective_date],
        product_code: r[:product_code] || r[:product_id].to_s, product_name: r[:product_name] || "상품 #{r[:product_id]}",
        open: released ? [] : ["release"], done: released, status: released ? { text: "해제됨", tone: "ok" } : { text: "보류 중", tone: "warn" } }
    end

    # 사건의 원천 키는 "WMS:전표" 꼴이다.
    def doc(source_key) = source_key && source_key.to_s.split(":", 2).last

    def decimal(value) = DashboardQuery.decimal(value)
  end
end
