module Wms
  # UI-DESIGN-07: 재고·가용량 화면의 상품별 목록, 구역·위치 목록과 상세 패널. 창고·화주 한 쌍의 읽기 전용 조회이며 트랜잭션을 열지 않는다 (SQL-01).
  # 구획별 목록은 JSON API 와 같은 StockQuery.slices 가 읽고, 여기서는 그 쪽의 구획에 이름과 상태만 붙인다.
  module StockBoardQuery
    PANEL_SLICES = 50
    TREE_LOCATIONS = 100
    STATES = { "DAMAGED" => "파손", "QUARANTINE" => "격리" }.freeze

    NAMES = "COALESCE(p.product_code, CAST(p.product_id AS TEXT)) AS product_code, COALESCE(p.name, '상품 ' || p.product_id) AS product_name".freeze

    TREE_FROM = "FROM stock_slice JOIN location l ON l.location_id=stock_slice.location_id " \
                "WHERE stock_slice.warehouse_id=? AND stock_slice.owner_id=? AND #{StockQuery::NOT_EMPTY}".freeze

    module_function

    # StockQuery.slices 의 구획에 상품 이름, 구역, 로트, 빈 수량, 상태를 붙인다. 쪽마다 한 문장이다 (SQL-08).
    def describe(slices)
      return [] if slices.empty?

      names = Sql.all("SELECT s.slice_id, l.location_type, l.location_code, t.lot_no, #{NAMES}, " \
                      "CASE WHEN EXISTS (SELECT 1 FROM v_count_block b WHERE b.slice_id=s.slice_id) THEN 1 ELSE 0 END AS counting " \
                      "FROM stock_slice s JOIN product p ON p.product_id=s.product_id JOIN location l ON l.location_id=s.location_id " \
                      "LEFT JOIN lot t ON t.lot_id=s.lot_id WHERE s.slice_id IN (#{marks(slices)})", *slices.map { |s| s[:slice_id] }).index_by { |r| r[:slice_id] }
      slices.map { |s| slice(s, names.fetch(s[:slice_id])) }
    end

    # free 는 바로 할당할 수 있는 수량, wait 는 가용에 들어가지 않는 구획의 남은 수량이다 (v_availability 와 같은 조건).
    def slice(s, r)
      on, allocated, held = %i[on_hand_qty allocated_qty hold_qty].map { |key| decimal(s[key]) }
      counting = r[:counting].to_i == 1
      zone = DashboardQuery::ZONES.fetch(r[:location_type], r[:location_type])
      state = counting ? "실사 중" : STATES[s[:stock_status]]
      usable = r[:location_type] == "STORAGE" && s[:stock_status] == "AVAILABLE" && !counting
      left = on - allocated - held
      free, wait = usable ? [left, BigDecimal(0)] : [BigDecimal(0), left]
      location = r[:location_code] || s[:location_id].to_s
      { line_id: s[:slice_id], slice_id: s[:slice_id], product_id: s[:product_id], product_code: r[:product_code], product_name: r[:product_name],
        location_id: s[:location_id], location: location, zone: zone, lot: r[:lot_no] || s[:lot_id]&.to_s, on_hand: on, allocated: allocated, held: held, free: free, wait: wait,
        place: [zone, location, (state && "(#{state})")].compact.join(" "), status: { text: state, tone: counting ? "warn" : "bad" },
        holdable: usable && free.positive? }
    end

    # 한 구획. 이 창고·화주의 구획이 아니면 nil.
    def find_slice(warehouse_id:, owner_id:, slice_id:)
      page = StockQuery.slices(warehouse_id: warehouse_id, owner_id: owner_id, before_id: slice_id + 1, limit: 1)
      describe(page[:slices].select { |s| s[:slice_id] == slice_id }).first
    end

    # 패널의 구획별 재고. { rows:, truncated: }
    def slices_of(warehouse_id:, owner_id:, product_id:)
      page = StockQuery.slices(warehouse_id: warehouse_id, owner_id: owner_id, product_id: product_id, include_empty: false, limit: PANEL_SLICES)
      { rows: describe(page[:slices]).sort_by { |s| [s[:location_id], s[:slice_id]] }, truncated: !page[:next_before_id].nil? }
    end

    # 상품별 재고와 가용. 쪽의 상품을 먼저 정하고 그 상품만 집계한다 (세 문장). { rows:, next_before_id: }
    def products(warehouse_id:, owner_id:, product_id: nil, product_text: nil, limit: StockQuery::MAX_LIMIT, before_id: nil)
      ReadRefusal.ensure_no_outer_transaction!
      where, binds = BoardFilter.where({ "text" => product_text, "id" => product_id }.compact, { "text" => %w[p.product_code p.name], "id" => "c.product_id" })
      where += " AND c.product_id<?" if before_id
      binds << before_id if before_id
      found = Sql.all("SELECT c.product_id, c.unalloc_reserved_qty AS pool, #{NAMES} FROM stock_avail_ctrl c JOIN product p ON p.product_id=c.product_id " \
                      "WHERE c.warehouse_id=? AND c.owner_id=?#{where} ORDER BY c.product_id DESC LIMIT ?", warehouse_id, owner_id, *binds, limit + 1)
      page = found.first(limit)
      { rows: totals(warehouse_id, owner_id, page), next_before_id: found.size > limit ? page.last[:product_id] : nil }
    end

    def totals(warehouse_id, owner_id, page)
      return [] if page.empty?

      keys = [warehouse_id, owner_id, *page.map { |r| r[:product_id] }]
      available = Sql.all("SELECT product_id, raw_available FROM v_availability WHERE warehouse_id=? AND owner_id=? AND product_id IN (#{marks(page)})", *keys)
                     .to_h { |r| [r[:product_id], r[:raw_available]] }
      sums = Sql.all("SELECT s.product_id, ROUND(SUM(s.on_hand_qty),3) AS on_hand, ROUND(SUM(s.allocated_qty),3) AS allocated, " \
                     "ROUND(SUM(COALESCE((SELECT SUM(h.hold_qty) FROM stock_hold h WHERE h.slice_id=s.slice_id AND h.released_at IS NULL),0)),3) AS held " \
                     "FROM stock_slice s WHERE s.warehouse_id=? AND s.owner_id=? AND s.product_id IN (#{marks(page)}) GROUP BY s.product_id", *keys).index_by { |r| r[:product_id] }
      page.map { |r| product(r, sums[r[:product_id]] || {}, available[r[:product_id]]) }
    end

    # wait 는 가용에 들어가지 않는 구획(입고장, 출고 준비, 실사 중, 파손·격리)의 빈 수량이다.
    def product(r, sum, available)
      on, allocated, held = %i[on_hand allocated held].map { |key| decimal(sum[key]) }
      pool = decimal(r[:pool])
      wait = on - allocated - held - pool - decimal(available)
      { line_id: r[:product_id], product_id: r[:product_id], product_code: r[:product_code], product_name: r[:product_name], on_hand: on, allocated: allocated,
        held: held, free: on - allocated - held - wait, pool: pool, available: decimal(available), wait: wait, status: { text: nil, tone: "ok" } }
    end

    # 구역별 구획 수와 위치별 구획 수(위치는 번호순 TREE_LOCATIONS 개까지). 빈 구획은 세지 않는다.
    def tree(warehouse_id:, owner_id:)
      zones = Sql.all("SELECT l.location_type, COUNT(*) AS n #{TREE_FROM} GROUP BY l.location_type", warehouse_id, owner_id).to_h { |r| [r[:location_type], r[:n].to_i] }
      places = Sql.all("SELECT l.location_type, l.location_id, l.location_code, COUNT(*) AS n #{TREE_FROM} GROUP BY l.location_type, l.location_id, l.location_code ORDER BY l.location_id LIMIT ?",
                       warehouse_id, owner_id, TREE_LOCATIONS).group_by { |r| r[:location_type] }
      DashboardQuery::ZONES.map { |type, name| { type: type, name: name, count: zones.fetch(type, 0), locations: places.fetch(type, []).map { |r| { id: r[:location_id], code: r[:location_code] || r[:location_id].to_s, count: r[:n].to_i } } } }
    end

    def marks(list) = (["?"] * list.size).join(",")
    def decimal(value) = DashboardQuery.decimal(value)
  end
end
