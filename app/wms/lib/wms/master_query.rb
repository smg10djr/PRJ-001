module Wms
  # 기준정보 조회 (창고·화주, 상품, 거래처, 위치). SELECT 만 하고 값은 모두 바인딩하며 필요한 열만 읽는다 (SQL-02).
  # 상품은 그 창고·화주의 재고 기준정보(stock_avail_ctrl)가 있는 것만, 거래처는 그 화주의 것만 보여 준다. 다른 화주의 것은 나오지 않는다.
  # 위치는 창고의 것이라 화주와 무관하다. 화주는 권한 확인에만 쓴다.
  module MasterQuery
    DEFAULT_LIMIT = StockQuery::DEFAULT_LIMIT
    MAX_LIMIT = StockQuery::MAX_LIMIT
    HISTORY_LIMIT = 20
    LOT_LIMIT = 100

    LOCATION_NAMES = { "RECEIVING" => "입고장", "STORAGE" => "보관", "STAGING" => "출고 준비" }.freeze

    # 종류마다 번호 열, 코드 열, 이름표(변경 이력의 대상), 목록 SQL과 그 SQL의 바인딩.
    KINDS = {
      products: { id: "p.product_id", code: "p.product_code", name: "p.name", label: "상품", scope: %i[warehouse_id owner_id],
                  sql: "SELECT p.product_id AS id, p.product_code AS code, p.name, p.base_uom, p.active FROM stock_avail_ctrl c " \
                       "JOIN product p ON p.product_id=c.product_id WHERE c.warehouse_id=? AND c.owner_id=?" },
      parties: { id: "party_id", code: "party_code", name: "name", label: "거래처", scope: %i[owner_id],
                 sql: "SELECT party_id AS id, party_code AS code, name, active FROM party WHERE owner_id=?" },
      locations: { id: "location_id", code: "location_code", name: "location_code", label: "위치", scope: %i[warehouse_id],
                   sql: "SELECT location_id AS id, location_code AS code, location_type, active FROM location WHERE warehouse_id=?" }
    }.freeze

    # 조회 팝업(UI-LOOKUP-01)이 찾는 것. elsewhere 는 같은 화주의 상품 가운데 이 창고에서 아직 쓰지 않는 것이다.
    LOOKUP_LIMIT = 100
    LOOKUPS = KINDS.slice(:products, :parties).merge(
      elsewhere: KINDS[:products].merge(scope: %i[owner_id warehouse_id owner_id],
                                        sql: "SELECT p.product_id AS id, p.product_code AS code, p.name, p.active FROM product p WHERE p.owner_id=? AND NOT EXISTS " \
                                             "(SELECT 1 FROM stock_avail_ctrl c WHERE c.warehouse_id=? AND c.owner_id=? AND c.product_id=p.product_id)")
    ).freeze

    # 업무 자료가 이 번호를 가리키는지. 하나라도 있으면 코드·기준단위·위치 종류를 바꿀 수 없다 (R3).
    USES = {
      products: ["inbound_line WHERE product_id", "arrival_line WHERE actual_product_id", "outbound_line WHERE product_id", "stock_slice WHERE product_id", "lot WHERE product_id"],
      parties: ["inbound_order WHERE source_party_id", "outbound_order WHERE ship_to_party_id"],
      locations: ["arrival WHERE dock_location_id", "stock_slice WHERE location_id", "warehouse_task_line WHERE to_location_id"]
    }.freeze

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

    # { rows:, next_before_id: }. 번호 내림차순이며 before_id 다음부터 읽는다 (StockQuery.slices 와 같은 방식). q 는 코드나 이름의 일부.
    def list(kind, warehouse_id:, owner_id:, q: nil, limit: DEFAULT_LIMIT, before_id: nil, **)
      ReadRefusal.ensure_no_outer_transaction!
      definition = KINDS.fetch(kind)
      sql, binds = scoped(definition, warehouse_id: warehouse_id, owner_id: owner_id)
      sql, binds = matching(definition, sql, binds, q) if q
      if before_id
        sql += " AND #{definition[:id]}<?"
        binds << before_id
      end
      rows = Sql.all("#{sql} ORDER BY #{definition[:id]} DESC LIMIT ?", *binds, limit + 1)
      shown = rows.first(limit)
      { rows: shown, next_before_id: rows.size > limit ? shown.last[:id] : nil }
    end

    # 한 줄. 그 창고·화주의 것이 아니면 nil.
    def find(kind, id, warehouse_id:, owner_id:)
      definition = KINDS.fetch(kind)
      sql, binds = scoped(definition, warehouse_id: warehouse_id, owner_id: owner_id)
      Sql.one("#{sql} AND #{definition[:id]}=?", *binds, id)
    end

    # 코드나 이름의 일부로 찾은 [줄, 더 있는가]. 코드순이며 stopped 가 아니면 사용 중인 것만 준다.
    def lookup(kind, warehouse_id:, owner_id:, q: nil, stopped: false, limit: LOOKUP_LIMIT)
      definition = LOOKUPS.fetch(kind)
      sql, binds = scoped(definition, warehouse_id: warehouse_id, owner_id: owner_id)
      sql, binds = matching(definition, sql, binds, q) if q
      sql += " AND active=1" unless stopped
      rows = Sql.all("#{sql} ORDER BY #{definition[:code]}, #{definition[:id]} LIMIT ?", *binds, limit + 1)
      [rows.first(limit), rows.size > limit]
    end

    # 고른 번호를 입력 칸에 보일 이름. 그 창고·화주의 것이 아니면 번호만 보인다.
    def lookup_name(kind, id, **pair)
      definition = LOOKUPS.fetch(kind)
      sql, binds = scoped(definition, **pair)
      row = id.to_s.match?(/\A\d{1,12}\z/) ? Sql.one("#{sql} AND #{definition[:id]}=?", *binds, id.to_i) : nil
      row ? "#{named(row)}#{" · 사용중지" unless row[:active] == 1}" : "#{definition[:label]} #{id}"
    end

    # 이름 (코드). 이름이 없으면 코드, 둘 다 없으면 번호.
    def named(row)
      name, code = row.values_at(:name, :code).map(&:presence)
      name && code ? "#{name} (#{code})" : name || code || "번호 #{row[:id]}"
    end

    def matching(definition, sql, binds, text)
      like = "%#{ActiveRecord::Base.sanitize_sql_like(text.downcase, '!')}%"
      ["#{sql} AND (LOWER(#{definition[:code]}) LIKE ? ESCAPE '!' OR LOWER(#{definition[:name]}) LIKE ? ESCAPE '!')", binds + [like, like]]
    end

    def scoped(definition, **pair) = [definition[:sql], pair.values_at(*definition[:scope])]

    def used?(kind, id) = USES.fetch(kind).any? { |source| Sql.value("SELECT 1 FROM #{source}=? LIMIT 1", id) }

    def lots(product_id) = Sql.all("SELECT lot_id, lot_no FROM lot WHERE product_id=? ORDER BY lot_id DESC LIMIT ?", product_id, LOT_LIMIT)

    # 변경 이력(sys_event)의 대상은 "상품 #12 …"로 시작한다.
    def target(kind, id) = "#{KINDS.fetch(kind)[:label]} ##{id}"

    def history(kind, id)
      Sql.all(<<~SQL, "#{target(kind, id)} %", HISTORY_LIMIT)
        SELECT e.occurred_at, u.subject, e.operation, e.target FROM sys_event e JOIN wms_user u ON u.user_id=e.actor_id
         WHERE e.operation LIKE 'master#_%' ESCAPE '#' AND e.target LIKE ? ORDER BY e.id DESC LIMIT ?
      SQL
    end

    # 기준단위 목록. 공통코드 UOM 이 있으면 그것을, 없으면 기본 목록을 쓴다.
    DEFAULT_UOMS = { "EA" => "낱개", "BOX" => "박스", "PLT" => "팔레트", "KG" => "킬로그램" }.freeze
    def uoms
      codes = Sql.all("SELECT code, label FROM sys_code WHERE category='UOM' AND code<>'' AND enabled=1 ORDER BY position, code")
      codes.empty? ? DEFAULT_UOMS : codes.to_h { |row| [row[:code], row[:label]] }
    end
  end
end
