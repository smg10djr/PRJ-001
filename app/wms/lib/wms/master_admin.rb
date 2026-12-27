module Wms
  # MST-01 (ADR-DEV-034): 상품·거래처·위치·LOT 의 등록, 수정, 사용중지. 삭제는 없다.
  # 메서드마다 한 트랜잭션이며 그 안에서 역할을 다시 확인한다. 저장과 변경 이력(sys_event)은 함께 남거나 함께 취소된다.
  # 재고 수량과 엔진 명령은 건드리지 않는다. 새 상품의 가용재고 제어행만 BusinessEngine::StockControl 이 0으로 연다.
  # 거절은 ServiceError(고정 코드)이고, 권한 거절은 DENIED 감사 행도 남긴다.
  class MasterAdmin
    ACTION = "MASTER_WRITE".freeze
    CODE = /\A[A-Z0-9][A-Z0-9._-]{0,39}\z/
    NAME_MAX = 100
    TABLES = { products: %w[product product_id], parties: %w[party party_id], locations: %w[location location_id] }.freeze
    # 폼 항목 => 열. 첫 사용 뒤에는 LOCKED 항목을 바꿀 수 없다.
    FIELDS = { products: { code: :product_code, name: :name, base_uom: :base_uom }, parties: { code: :party_code, name: :name },
               locations: { code: :location_code, location_type: :location_type } }.freeze
    LOCKED = %i[code base_uom location_type].freeze
    LABELS = { code: "코드", name: "이름", base_uom: "단위", location_type: "종류" }.freeze

    # 화면이 처음 읽은 값의 표시. 저장할 때 다르면 그사이 다른 사람이 고친 것이다 (R6).
    def self.version(row) = Digest::SHA256.hexdigest(JSON.generate(row.except(:id).sort))[0, 16]

    def initialize(principal, warehouse_id:, owner_id:)
      @principal = principal
      @pair = { warehouse_id: warehouse_id, owner_id: owner_id }
    end

    # values: 폼 항목 이름 => 문자열. 새 번호를 돌려준다.
    def create(kind, values)
      write do
        row = FIELDS.fetch(kind).keys.to_h { |field| [field, clean(field, values[field])] }
        table, key = TABLES.fetch(kind)
        id = BusinessEngine.next_id(Sql.conn)
        columns = row.transform_keys { |field| FIELDS[kind][field] }
        Sql.insert(table, { key => id }.merge(columns, kind == :locations ? @pair.slice(:warehouse_id) : @pair.slice(:owner_id)))
        BusinessEngine::StockControl.open!(**@pair, product_id: id) if kind == :products
        record("master_create", kind, id, row.map { |field, value| "#{LABELS[field]} #{shown(field, value)}" }.join(", "))
        id
      end
    end

    # 보내지 않은 항목은 그대로 둔다. 바뀐 것이 있으면 true.
    def edit(kind, id, version, values)
      write do
        row = current!(kind, id, version)
        changes = FIELDS.fetch(kind).keys.select { |field| values.key?(field) }.to_h { |field| [field, clean(field, values[field])] }
                        .reject { |field, value| value == row[field] }
        next false if changes.empty?

        # 비어 있던 값은 쓰기 시작한 뒤에도 채울 수 있다.
        fixed = changes.keys.any? { |field| LOCKED.include?(field) && row[field].present? }
        raise ServiceError, "IN_USE" if fixed && MasterQuery.used?(kind, id)

        update!(kind, id, changes.transform_keys { |field| FIELDS[kind][field] })
        record("master_edit", kind, id, changes.map { |field, value| "#{LABELS[field]} #{shown(field, row[field])} → #{shown(field, value)}" }.join(", "))
        true
      end
    end

    # 사용중지와 다시 사용. 진행 중인 업무는 막지 않으므로 위치만 비어 있는지 본다 (R4, R5).
    def switch(kind, id, version, active)
      write do
        row = current!(kind, id, version)
        next false if (row[:active] == 1) == active

        raise ServiceError, "LOCATION_BUSY" if kind == :locations && !active && busy?(id)
        update!(kind, id, active: active ? 1 : 0)
        record(active ? "master_resume" : "master_stop", kind, id, active ? "다시 사용" : "사용중지")
        true
      end
    end

    def add_lot(product_id, lot_no)
      write do
        row = owned!(:products, product_id)
        raise ServiceError, "INACTIVE" unless row[:active] == 1

        number = clean(:code, lot_no)
        id = BusinessEngine.next_id(Sql.conn)
        Sql.insert("lot", lot_id: id, product_id: product_id, lot_no: number)
        record("master_lot", :products, product_id, "LOT #{number} 등록")
        id
      end
    end

    # 같은 화주의 상품을 이 창고에서도 쓴다. 상품을 다시 만들지 않는다.
    def use_here(product_id)
      write do
        raise ServiceError, "NOT_FOUND" unless Sql.value("SELECT 1 FROM product WHERE product_id=? AND owner_id=? AND active=1", product_id, @pair[:owner_id])

        opened = BusinessEngine::StockControl.open!(**@pair, product_id: product_id)
        record("master_open", :products, product_id, "창고 #{@pair[:warehouse_id]}에서 사용 시작") if opened
        opened
      end
    end

    private

    def write(&block)
      result = ActiveRecord::Base.uncached do
        ActiveRecord::Base.transaction do
          raise ServiceError, "DENIED" unless Grants.open_for(@principal.user_id, *@pair.values, ACTION).any?
          # 새 창고·화주 쌍을 만들면 업무일 담당자가 마감하지 못하게 된다 (설계 5절).
          raise ServiceError, "PAIR" unless BusinessEngine::BusinessDays.scopes.include?(@pair)

          block.call
        end
      end
      result
    rescue ServiceError => e
      ReadRefusal.record!(@principal, *@pair.values, action: ACTION) if e.message == "DENIED"
      raise
    rescue ActiveRecord::RecordNotUnique
      raise ServiceError, "DUPLICATE_CODE"
    end

    def owned!(kind, id)
      if Sql.conn.adapter_name == "PostgreSQL"
        table, key = TABLES.fetch(kind)
        Sql.value("SELECT #{key} FROM #{table} WHERE #{key}=? FOR UPDATE", id)
      end
      row = MasterQuery.find(kind, id, **@pair)
      # 화주가 정해지지 않은 옛 상품은 여러 화주가 함께 쓰는 것이라 한 화주가 고칠 수 없다.
      row = nil if kind == :products && row && Sql.value("SELECT owner_id FROM product WHERE product_id=?", id) != @pair[:owner_id]
      row || raise(ServiceError, "NOT_FOUND")
    end

    def current!(kind, id, version)
      row = owned!(kind, id)
      raise ServiceError, "STALE_ROW" unless self.class.version(row) == version

      row
    end

    def update!(kind, id, columns)
      table, key = TABLES.fetch(kind)
      count = Sql.run("UPDATE #{table} SET #{columns.keys.map { |name| "#{name}=?" }.join(',')} WHERE #{key}=?", *columns.values, id)
      raise ServiceError, "STALE_ROW" unless count == 1
    end

    # 재고, 끝나지 않은 작업지시, 아직 인수하지 않은 도착 물량이 있는 위치.
    def busy?(id)
      Sql.value(<<~SQL, id, id, id, id)
        SELECT 1 WHERE EXISTS (SELECT 1 FROM stock_slice WHERE location_id=? AND ROUND(on_hand_qty,3)>0)
          OR EXISTS (SELECT 1 FROM warehouse_task_line t JOIN stock_slice s ON s.slice_id=t.from_slice_id
                      WHERE t.status NOT IN ('DONE','CANCELLED') AND (t.to_location_id=? OR s.location_id=?))
          OR EXISTS (SELECT 1 FROM arrival a JOIN arrival_line l ON l.arrival_id=a.arrival_id JOIN custody_movement m ON m.arrival_line_id=l.arrival_line_id
                      WHERE a.dock_location_id=? GROUP BY l.arrival_line_id HAVING ROUND(SUM(CASE WHEN m.move_type='ARRIVAL' THEN m.qty ELSE -m.qty END),3)>0)
      SQL
    end

    def clean(field, value)
      raise ServiceError, "FIELDS" unless value.is_a?(String) && value.valid_encoding?

      text = value.strip
      ok = case field
           when :code then CODE.match?(text = text.upcase)
           when :name then text.length.between?(1, NAME_MAX) && !text.match?(/[[:cntrl:]]/)
           when :base_uom then MasterQuery.uoms.key?(text)
           when :location_type then MasterQuery::LOCATION_NAMES.key?(text)
           end
      raise ServiceError, field == :code ? "CODE" : "FIELDS" unless ok

      text
    end

    def shown(field, value) = field == :location_type ? MasterQuery::LOCATION_NAMES.fetch(value, value) : value.presence || "없음"

    def record(operation, kind, id, text)
      Sql.insert("sys_event", actor_id: @principal.user_id, operation: operation, target: "#{MasterQuery.target(kind, id)} #{text}", occurred_at: Clock.now_ms)
    end
  end
end
