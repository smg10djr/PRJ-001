module Wms
  # UI-DESIGN-01: 상단 검색. 한 창고·화주의 출고 지시, 반입예정, 재고 구획을 문서 번호·상품·위치로 찾는다. 읽기 전용, 종류마다 최대 LIMIT 건.
  # 가운데 일치 검색이라 색인을 쓰지 못한다. 대량 데이터의 비용은 재지 않았다 (P08).
  module ScreenSearch
    LIMIT = 5
    NAME = DashboardQuery::PRODUCT_NAME
    match = ->(*columns) { "(#{columns.map { |c| "LOWER(#{c}) LIKE ? ESCAPE '!'" }.join(' OR ')})" }

    OUTBOUND = "SELECT o.ext_order_no AS title, #{NAME} AS text FROM outbound_line l JOIN outbound_order o ON o.outbound_id=l.outbound_id JOIN product p ON p.product_id=l.product_id " \
               "WHERE l.warehouse_id=? AND l.owner_id=? AND #{match.('o.ext_order_no', 'p.name', 'p.product_code')} ORDER BY l.outbound_line_id DESC LIMIT ?".freeze
    INBOUND = "SELECT o.doc_no AS title, #{NAME} AS text FROM inbound_line l JOIN inbound_order o ON o.inbound_id=l.inbound_id JOIN product p ON p.product_id=l.product_id " \
              "WHERE o.warehouse_id=? AND o.owner_id=? AND #{match.('o.doc_no', 'p.name', 'p.product_code')} ORDER BY l.inbound_line_id DESC LIMIT ?".freeze
    STOCK = "SELECT '위치 ' || s.location_id AS title, #{NAME} AS text, s.location_id, s.product_id, s.on_hand_qty FROM stock_slice s JOIN product p ON p.product_id=s.product_id " \
            "WHERE s.warehouse_id=? AND s.owner_id=? AND ROUND(s.on_hand_qty,3)>0 AND #{match.("'위치 ' || s.location_id", 'p.name', 'p.product_code')} ORDER BY s.slice_id LIMIT ?".freeze

    module_function

    def call(text, warehouse_id:, owner_id:)
      like = "%#{ActiveRecord::Base.sanitize_sql_like(text.downcase, '!')}%"
      { outbound: OUTBOUND, inbound: INBOUND, stock: STOCK }.transform_values { |sql| Sql.all(sql, warehouse_id, owner_id, like, like, like, LIMIT) }
    end
  end
end
