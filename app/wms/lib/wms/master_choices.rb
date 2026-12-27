module Wms
  # U-02: 입력 폼에서 번호 대신 이름으로 고르는 상품·거래처·위치·LOT·담당자. 읽기 전용이다.
  # 한 창고·화주의 것만, 사용 중인 것만 보여 준다. 다른 화주의 이름은 나오지 않는다. 호출하는 화면이 STOCK_READ 를 먼저 확인한다.
  # 선택지는 [이름, 번호] 목록이다. LIMIT 보다 많으면 일부만 보여 주지 않고 nil 을 돌려준다. 화면은 그때 번호를 입력받는다.
  class MasterChoices
    LIMIT = 500

    SQL_OF = {
      products: "SELECT p.product_id AS id, p.product_code AS code, p.name FROM stock_avail_ctrl c JOIN product p ON p.product_id=c.product_id WHERE c.warehouse_id=? AND c.owner_id=?",
      parties: "SELECT p.party_id AS id, p.party_code AS code, p.name FROM party p WHERE ? IS NOT NULL AND p.owner_id=?",
      locations: "SELECT p.location_id AS id, p.location_code AS code, NULL AS name FROM location p WHERE p.warehouse_id=? AND ? IS NOT NULL"
    }.freeze
    ID = { products: "p.product_id", parties: "p.party_id", locations: "p.location_id" }.freeze
    NOUN = { products: "상품", parties: "거래처", locations: "위치", lots: "LOT", users: "사용자" }.freeze

    def initialize(warehouse_id:, owner_id:)
      @pair = [warehouse_id, owner_id]
      @read = {}
    end

    # detail: 위치는 종류(RECEIVING 등), LOT 는 상품 번호.
    def list(kind, detail = nil)
      @read.fetch([kind, detail]) do |key|
        rows = rows_of(kind, detail)
        @read[key] = rows.size > LIMIT ? nil : rows.map { |row| [label(kind, row), row[:id].to_s] }
      end
    end

    # 목록에 없는 번호의 이름. 거절된 폼의 값이나 그사이 중지된 것을 그대로 보여 줄 때 쓴다.
    def name_of(kind, id)
      row = ID.key?(kind) && id.to_s.match?(/\A\d{1,12}\z/) ? Sql.one("#{SQL_OF[kind]} AND #{ID[kind]}=?", *@pair, id.to_i) : nil
      row ? "#{label(kind, row)} · 고를 수 없음" : "#{NOUN.fetch(kind)} #{id}"
    end

    private

    def rows_of(kind, detail)
      case kind
      when :lots then Sql.all("SELECT lot_id AS id, lot_no AS code FROM lot WHERE product_id=? ORDER BY lot_id DESC LIMIT ?", detail, LIMIT + 1)
      when :users then ExceptionStatusQuery.assignees(warehouse_id: @pair[0], owner_id: @pair[1], limit: LIMIT + 1).map { |u| { id: u[:user_id], name: u[:subject] } }
      when :locations then Sql.all("#{SQL_OF[kind]} AND p.active=1 AND p.location_type=? ORDER BY p.location_code, p.location_id LIMIT ?", *@pair, detail, LIMIT + 1)
      else Sql.all("#{SQL_OF.fetch(kind)} AND p.active=1 ORDER BY p.name, #{ID.fetch(kind)} LIMIT ?", *@pair, LIMIT + 1)
      end
    end

    # 이름 (코드). 이름이 없으면 코드, 둘 다 없으면 번호.
    def label(kind, row)
      code = row[:code].presence
      return code ? "#{row[:name]} (#{code})" : row[:name].to_s if row[:name].present?

      code || "#{NOUN.fetch(kind)} #{row[:id]}"
    end
  end
end
