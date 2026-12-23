module Wms
  # 기준정보 조회 (창고·화주, 상품, 위치). SELECT 만 하고 값은 모두 바인딩하며 필요한 열만 읽는다 (SQL-02).
  # 상품은 그 창고·화주의 재고 기준정보(stock_avail_ctrl)가 있는 것만 보여 준다. 다른 화주의 상품은 나오지 않는다.
  module MasterQuery
    DEFAULT_LIMIT = StockQuery::DEFAULT_LIMIT
    MAX_LIMIT = StockQuery::MAX_LIMIT

    module_function

    # 사용자가 재고 조회 권한을 가진 창고·화주. 번호순으로 최대 MAX_LIMIT 건.
    def pairs(user_id)
      ReadRefusal.ensure_no_outer_transaction!
      roles = Roles.roles_for("STOCK_READ")
      Sql.all(<<~SQL, user_id, *roles, MAX_LIMIT)
        SELECT DISTINCT g.warehouse_id, w.warehouse_code, g.owner_id, p.party_code AS owner_code, p.name AS owner_name
          FROM scope_grant g JOIN wms_user u ON u.user_id=g.user_id
          JOIN warehouse w ON w.warehouse_id=g.warehouse_id JOIN party p ON p.party_id=g.owner_id
         WHERE g.user_id=? AND g.revoked_at IS NULL AND u.status='ACTIVE' AND g.role_code IN (#{(['?'] * roles.size).join(',')})
         ORDER BY g.warehouse_id, g.owner_id LIMIT ?
      SQL
    end

    # { rows:, next_before_id: }. 번호 내림차순이며 before_id 다음부터 읽는다 (StockQuery.slices 와 같은 방식).
    def products(warehouse_id:, owner_id:, limit: DEFAULT_LIMIT, before_id: nil)
      page(<<~SQL, [warehouse_id, owner_id], "c.product_id", :product_id, limit, before_id)
        SELECT c.product_id, p.product_code, p.name, p.base_uom
          FROM stock_avail_ctrl c JOIN product p ON p.product_id=c.product_id
         WHERE c.warehouse_id=? AND c.owner_id=?
      SQL
    end

    # 위치는 창고의 것이라 화주와 무관하다. 화주는 권한 확인에만 쓴다.
    def locations(warehouse_id:, limit: DEFAULT_LIMIT, before_id: nil, **)
      result = page(<<~SQL, [warehouse_id], "location_id", :location_id, limit, before_id)
        SELECT location_id, location_type, allocatable FROM location WHERE warehouse_id=?
      SQL
      result[:rows].each do |row|
        row[:location_type] = MasterHints::LOCATION_NAMES.fetch(row[:location_type], row[:location_type])
        row[:allocatable] = { "Y" => "가능", "N" => "불가" }[row[:allocatable]]
      end
      result
    end

    def page(select, binds, column, key, limit, before_id)
      ReadRefusal.ensure_no_outer_transaction!
      cursor = before_id ? " AND #{column}<?" : ""
      rows = Sql.all("#{select.strip}#{cursor} ORDER BY #{column} DESC LIMIT ?", *binds, *before_id, limit + 1)
      shown = rows.first(limit)
      { rows: shown, next_before_id: rows.size > limit ? shown.last[key] : nil }
    end
  end
end
