module Wms
  # U-02: 입력 폼에서 번호 대신 고르는 위치·LOT·담당자. 읽기 전용이다. 상품과 거래처는 조회 팝업(MasterQuery.lookup)에서 고른다.
  # 한 창고·화주의 것만, 사용 중인 것만 보여 준다. 호출하는 화면이 STOCK_READ 를 먼저 확인한다.
  # 선택지는 [이름, 번호] 목록이다. LIMIT 보다 많으면 일부만 보여 주지 않고 nil 을 돌려준다. 화면은 그때 번호를 입력받는다.
  class MasterChoices
    LIMIT = 500
    LOCATIONS = "SELECT location_id AS id, location_code AS code FROM location WHERE warehouse_id=?".freeze
    NOUN = { locations: "위치", lots: "LOT", users: "사용자" }.freeze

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
      row = kind == :locations && id.to_s.match?(/\A\d{1,12}\z/) ? Sql.one("#{LOCATIONS} AND location_id=?", @pair[0], id.to_i) : nil
      row ? "#{label(kind, row)} · 고를 수 없음" : "#{NOUN.fetch(kind)} #{id}"
    end

    private

    def rows_of(kind, detail)
      case kind
      when :lots then Sql.all("SELECT lot_id AS id, lot_no AS code FROM lot WHERE product_id=? ORDER BY lot_id DESC LIMIT ?", detail, LIMIT + 1)
      when :users then ExceptionStatusQuery.assignees(warehouse_id: @pair[0], owner_id: @pair[1], limit: LIMIT + 1).map { |u| { id: u[:user_id], code: u[:subject] } }
      when :locations then Sql.all("#{LOCATIONS} AND active=1 AND location_type=? ORDER BY location_code, location_id LIMIT ?", @pair[0], detail, LIMIT + 1)
      end
    end

    def label(kind, row) = row[:code].presence || "#{NOUN.fetch(kind)} #{row[:id]}"
  end
end
